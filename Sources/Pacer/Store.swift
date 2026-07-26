import SwiftUI
import WidgetKit
import UserNotifications

/// Central app state: activity history, health metrics, sync, persistence.
@MainActor
final class Store: ObservableObject {
    @Published var activities: [Activity] = [] { didSet { _analyticsCache = nil } }
    @Published var health = HealthData() { didSet { _analyticsCache = nil } }
    @Published var syncStatus: String = ""
    @Published var syncing = false
    @Published var lastSync: Date?
    @Published var importMessage: String?
    /// A transient in-app confirmation ("Synced 3 workouts…") shown right
    /// after new data lands, and cleared automatically a few seconds later.
    @Published var confirmationBanner: String?
    private var confirmationTask: Task<Void, Never>?

    @AppStorage("weeklyGoalMiles") var weeklyGoalMiles: Double = 20
    @AppStorage("goalRace") var goalRaceRaw: String = RaceDistance.half.rawValue
    @AppStorage("goalRaceDate") var goalRaceDateTimestamp: Double = Date().addingTimeInterval(12 * 7 * 86400).timeIntervalSince1970

    var goalRace: RaceDistance {
        get { RaceDistance(rawValue: goalRaceRaw) ?? .half }
        set { goalRaceRaw = newValue.rawValue }
    }
    var goalRaceDate: Date {
        get { Date(timeIntervalSince1970: goalRaceDateTimestamp) }
        set { goalRaceDateTimestamp = newValue.timeIntervalSince1970 }
    }

    /// `Analytics` sorts and re-derives everything from `activities` on init,
    /// so it's cached here rather than rebuilt on every access — without this,
    /// switching tabs re-ran that work (and every downstream O(n) pass built
    /// on top of it) on each render. Invalidated whenever the underlying data
    /// changes (see the `didSet`s on `activities`/`health` above).
    private var _analyticsCache: Analytics?
    var analytics: Analytics {
        if let cached = _analyticsCache { return cached }
        let a = Analytics(activities: activities)
        _analyticsCache = a
        return a
    }

    private let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Pacer")
    private var activitiesURL: URL { dir.appendingPathComponent("activities.json") }
    private var healthURL: URL { dir.appendingPathComponent("health.json") }
    /// BeamBoard's hourly LaunchAgent keeps this fresh — used for first launch
    /// before Pacer has done its own deeper sync.
    private let lifeDashURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/LifeDash/strava.json")

    // MARK: - Load & persist

    func load() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: activitiesURL),
           let saved = try? decoder.decode([Activity].self, from: data) {
            activities = saved.sorted { $0.startLocal > $1.startLocal }
        } else {
            loadLifeDashSeed()
        }
        if let data = try? Data(contentsOf: healthURL),
           let saved = try? decoder.decode(HealthData.self, from: data) {
            health = saved
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: activitiesURL.path),
           let m = attrs[.modificationDate] as? Date {
            lastSync = m
        }
        // Kick off a background refresh if the data is stale (> 3 h) and Strava is connected.
        if StravaSync.isConnected, Date().timeIntervalSince(lastSync ?? .distantPast) > 3 * 3600 {
            Task { await sync() }
        } else {
            refreshWeeklyBrief()
        }
        publishWidgetSnapshot()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        Task { await refreshWeather() }
    }

    // MARK: - Weather (for coaching context)

    /// Backfills temperature for this week's runs that have a route but no
    /// weather yet — a handful of free, keyless calls, never blocking sync.
    func refreshWeather() async {
        let weekStart = analytics.startOfWeek(Date())
        let candidates = activities.filter {
            $0.isRun && $0.temperatureF == nil && !$0.polyline.isEmpty && $0.startLocal >= weekStart
        }.prefix(7)
        guard !candidates.isEmpty else { return }
        for act in candidates {
            guard let coord = WeatherService.startCoordinate(polyline: act.polyline) else { continue }
            guard let temp = await WeatherService.fetchTemperatureF(at: coord, date: act.startLocal) else { continue }
            if let i = activities.firstIndex(where: { $0.id == act.id }) {
                activities[i].temperatureF = temp
            }
        }
        save()
        refreshWeeklyBrief(force: true)
    }

    /// Confirms new data arrived — an in-app banner (always visible) plus a
    /// system notification (visible even if Pacer isn't frontmost).
    func confirm(_ message: String) {
        confirmationTask?.cancel()
        withAnimation(.easeOut(duration: 0.25)) { confirmationBanner = message }
        confirmationTask = Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) { confirmationBanner = nil }
        }
        let content = UNMutableNotificationContent()
        content.title = "Pacer"
        content.body = message
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? encoder.encode(activities) { try? data.write(to: activitiesURL) }
        if let data = try? encoder.encode(health) { try? data.write(to: healthURL) }
        publishWidgetSnapshot()
    }

    // MARK: - Desktop widgets

    /// Mirror of the appex's Snapshot struct; keep the two in sync.
    private struct WidgetSnapshot: Codable {
        var weekMiles: Double; var goalMiles: Double
        var runCount: Int; var weekSeconds: Int
        var lastRunName: String; var lastRunMiles: Double
        var lastRunPaceSecPerMile: Double; var lastRunDate: Date
        var fitness: Double; var fatigue: Double; var updated: Date
        // Health & training status (all optional so older JSON still decodes)
        var weekStreak: Int?
        var elevationFeet: Int?
        var restingHR: Double?
        var hrvMs: Double?
        var sleepHours: Double?
        var recoveryLabel: String?
        var recoveryGood: Bool?
        var form: Double?
        var acwr: Double?
        /// Last 7 nights of sleep (oldest first) for the widget's bar strip.
        var sleepWeek: [Double]?
    }

    static let appGroupID = "22SKPDH8A3.com.noahmurphy.pacer"

    private func publishWidgetSnapshot() {
        let a = analytics
        let week = a.thisWeek
        let lastRun = a.runs.first
        let fit = a.fitnessSeries(days: 1).last
        let verdict = health.recoveryVerdict
        let snap = WidgetSnapshot(
            weekMiles: week.runMiles, goalMiles: weeklyGoalMiles,
            runCount: week.runCount, weekSeconds: week.seconds,
            lastRunName: lastRun?.name ?? "No runs yet",
            lastRunMiles: lastRun?.distanceMiles ?? 0,
            lastRunPaceSecPerMile: lastRun?.paceSecondsPerMile ?? 0,
            lastRunDate: lastRun?.startLocal ?? Date(),
            fitness: fit?.fitness ?? 0, fatigue: fit?.fatigue ?? 0, updated: Date(),
            weekStreak: a.weekStreak,
            elevationFeet: week.elevationFeet,
            restingHR: health.latestRestingHR?.value,
            hrvMs: health.latestHRV?.value,
            sleepHours: health.latestSleep?.value,
            recoveryLabel: verdict?.label,
            recoveryGood: verdict?.good,
            form: fit?.form,
            acwr: a.acuteChronicRatio(),
            sleepWeek: health.nights.sorted { $0.date < $1.date }.suffix(7).map(\.value))
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(snap) else { return }

        // Primary home: Pacer's own data folder. macOS 15+ TCC-protects group
        // containers and can silently refuse an ad-hoc-signed app, so the
        // widget reads this path via a sandbox read-only exception instead.
        var targets = [dir]
        // Secondary: the group container, kept for compatibility.
        targets.append(FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/\(Self.appGroupID)/Library/Application Support"))
        for container in targets {
            do {
                try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
                try data.write(to: container.appendingPathComponent("widget.json"))
                NSLog("Pacer widget snapshot written to %@", container.path)
            } catch {
                NSLog("Pacer widget snapshot FAILED for %@: %@", container.path, String(describing: error))
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Seed from BeamBoard/LifeDash's synced strava.json so the app has data
    /// on first launch, before its own full sync completes.
    private func loadLifeDashSeed() {
        guard let data = try? Data(contentsOf: lifeDashURL),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        activities = raw.compactMap { a in
            guard let id = a["id"] as? String,
                  let start = (a["start_local"] as? String).flatMap(StravaSync.parseISO) else { return nil }
            return Activity(
                id: id,
                name: a["name"] as? String ?? "Workout",
                sportType: a["sport_type"] as? String ?? "Workout",
                startLocal: start,
                distanceMiles: a["distance_miles"] as? Double ?? 0,
                movingTimeSeconds: a["moving_time_seconds"] as? Int ?? 0,
                elevationGainFeet: a["elevation_gain_feet"] as? Int ?? 0,
                calories: a["calories"] as? Int ?? 0,
                averageHeartRate: nil, maxHeartRate: nil,
                prCount: a["prs"] as? Int ?? 0,
                description: a["description"] as? String ?? "",
                polyline: a["polyline"] as? String ?? "",
                splits: [], source: .strava
            )
        }.sorted { $0.startLocal > $1.startLocal }
    }

    // MARK: - Strava sync

    func sync() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        syncStatus = "Connecting to Strava…"
        do {
            let known = Dictionary(uniqueKeysWithValues: activities.filter { $0.source == .strava }.map { ($0.id, $0) })
            let syncer = StravaSync()
            let fresh = try await syncer.fetchActivities(known: known) { [weak self] msg in
                Task { @MainActor in self?.syncStatus = msg }
            }
            // Carry over Health-derived HR data and cached AI analyses.
            let old = Dictionary(uniqueKeysWithValues: activities.map { ($0.id, $0) })
            var merged = fresh
            for i in merged.indices {
                if let prev = old[merged[i].id] {
                    merged[i].hrSeries = merged[i].hrSeries ?? prev.hrSeries
                    merged[i].averageHeartRate = merged[i].averageHeartRate ?? prev.averageHeartRate
                    merged[i].maxHeartRate = merged[i].maxHeartRate ?? prev.maxHeartRate
                }
            }
            let healthOnly = activities.filter { $0.source == .health }
            let newCount = fresh.count - known.count
            activities = HealthImport.mergeWorkouts(strava: merged, healthWorkouts: healthOnly)
            lastSync = Date()
            save()
            syncStatus = "Up to date · \(activities.count) activities"
            if newCount > 0 {
                confirm("Got it — \(newCount) new Strava activit\(newCount == 1 ? "y" : "ies") synced.")
            }
            refreshWeeklyBrief(force: true)
            Task { await refreshWeather() }
        } catch {
            syncStatus = error.localizedDescription
        }
    }

    // MARK: - Health import (drag-and-drop a markdown export each morning)

    /// Parses and merges a dropped Health export — pure on-device string
    /// parsing (see HealthImport.swift), no network call and no AI model, so
    /// it costs nothing and finishes instantly regardless of file size.
    func importHealthMarkdown(from url: URL) {
        importMessage = "Reading…"
        do {
            let result = try HealthImport.importFile(at: url)
            let added = HealthImport.merge(result, into: &health)
            var strava = activities.filter { $0.source == .strava }
            // Watch workouts that duplicate a Strava activity donate their
            // heart rate to it; the rest come in as new activities.
            let hrMatched = HealthImport.attachHeartRate(to: &strava, from: result.workouts)
            let priorHealth = activities.filter { $0.source == .health }
            let before = strava.count + priorHealth.count
            activities = HealthImport.mergeWorkouts(strava: strava, healthWorkouts: priorHealth + result.workouts)
            let newWorkouts = activities.count - before
            health.lastImport = Date()
            save()
            refreshWeeklyBrief(force: true)

            var parts = ["\(added) health sample\(added == 1 ? "" : "s")"]
            if hrMatched > 0 { parts.append("heart rate onto \(hrMatched) activit\(hrMatched == 1 ? "y" : "ies")") }
            if newWorkouts > 0 { parts.append("\(newWorkouts) new workout\(newWorkouts == 1 ? "" : "s")") }
            let summary = parts.joined(separator: ", ")
            if added == 0 && hrMatched == 0 && newWorkouts == 0 {
                importMessage = "Read the file, but everything in it was already imported."
            } else {
                importMessage = "Imported \(summary)."
                confirm("Got it — \(summary).")
            }
        } catch {
            importMessage = error.localizedDescription
        }
    }

    // MARK: - On-device AI

    @Published var weeklyBrief: String?

    /// Dashboard weekly readout — regenerated at most every 6 hours.
    @AppStorage("weeklyBriefStamp") private var weeklyBriefStamp: Double = 0
    @AppStorage("weeklyBriefCache") private var weeklyBriefCache: String = ""

    func refreshWeeklyBrief(force: Bool = false) {
        if !force, !weeklyBriefCache.isEmpty, Date().timeIntervalSince1970 - weeklyBriefStamp < 6 * 3600 {
            weeklyBrief = weeklyBriefCache
            return
        }
        guard !activities.isEmpty else { return }
        weeklyBrief = nil
        let a = analytics, goal = weeklyGoalMiles, race = goalRace, raceDate = goalRaceDate, h = health
        Task {
            let text = await CoachAI.weeklySummary(analytics: a, goalMiles: goal, race: race, raceDate: raceDate, health: h)
            self.weeklyBrief = text
            self.weeklyBriefCache = text
            self.weeklyBriefStamp = Date().timeIntervalSince1970
        }
    }

}
