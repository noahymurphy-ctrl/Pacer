import Foundation

/// Training analytics computed from the activity history.
/// Load model: rTSS-style — 100 points ≈ one hour at threshold pace.
struct Analytics {
    let activities: [Activity]        // newest first
    // Weeks start Monday regardless of the device's region setting — Sunday
    // starts read as "the weekend before" to a runner, not day one.
    let calendar: Calendar = Theme.mondayCalendar

    // Computed once per instance instead of on every `load(for:)` call — these
    // used to be computed properties re-scanning `runs`/`rides` from scratch,
    // and `dailyLoads` calls `load(for:)` once per activity, which made
    // building a fitness series an O(n²) scan over the whole history on every
    // render. Precomputing them here makes that an O(n) pass again.
    let thresholdPaceSecPerMile: Double
    let thresholdSpeedMph: Double

    init(activities: [Activity]) {
        let sorted = activities.sorted { $0.startLocal > $1.startLocal }
        self.activities = sorted
        let cutoff = Date().addingTimeInterval(-90 * 86400)

        let runsLocal = sorted.filter(\.isRun)
        let paceCandidates = runsLocal.filter {
            $0.startLocal > cutoff && $0.movingTimeSeconds >= 20 * 60 && $0.paceSecondsPerMile != nil
        }
        if let best = paceCandidates.min(by: { $0.paceSecondsPerMile! < $1.paceSecondsPerMile! }),
           let pace = best.paceSecondsPerMile {
            let t1 = Double(best.movingTimeSeconds)
            thresholdPaceSecPerMile = pace * pow(3600 / t1, 0.06) // pace slows ~6% per doubling
        } else {
            thresholdPaceSecPerMile = 9 * 60 // sensible default
        }

        let ridesLocal = sorted.filter(\.isRide)
        let speedCandidates = ridesLocal.filter {
            $0.startLocal > cutoff && $0.movingTimeSeconds >= 20 * 60 && $0.averageSpeedMph != nil
        }
        if let best = speedCandidates.max(by: { $0.averageSpeedMph! < $1.averageSpeedMph! }),
           let speed = best.averageSpeedMph {
            let t1 = Double(best.movingTimeSeconds)
            thresholdSpeedMph = speed * pow(t1 / 3600, 0.06) // effort eases off ~6% per doubling of duration
        } else {
            thresholdSpeedMph = 15 // sensible default
        }
    }

    var runs: [Activity] { activities.filter(\.isRun) }
    var rides: [Activity] { activities.filter(\.isRide) }

    // MARK: - Per-activity training load

    /// rTSS-like score: (seconds × IF²) / 36. IF is discipline-specific — pace-based
    /// for runs, speed-based for rides — since a run threshold pace means nothing
    /// applied to cycling speed and vice versa.
    func load(for a: Activity) -> Double {
        if a.isRun, let pace = a.paceSecondsPerMile {
            let intensity = min(1.15, thresholdPaceSecPerMile / pace)
            return Double(a.movingTimeSeconds) * intensity * intensity / 36
        }
        if a.isRide, let speed = a.averageSpeedMph, speed > 0 {
            let intensity = min(1.15, speed / thresholdSpeedMph)
            return Double(a.movingTimeSeconds) * intensity * intensity / 36
        }
        // Other activity types: rough duration-based aerobic credit at IF 0.65.
        return Double(a.movingTimeSeconds) * 0.65 * 0.65 / 36
    }

    // MARK: - Daily load series & fitness model

    /// Daily total load for the last `days` days, oldest first, ending on `endingOn`.
    func dailyLoads(days: Int, endingOn: Date = Date()) -> [(date: Date, load: Double)] {
        let endDay = calendar.startOfDay(for: endingOn)
        var byDay: [Date: Double] = [:]
        for a in activities {
            let d = calendar.startOfDay(for: a.startLocal)
            byDay[d, default: 0] += load(for: a)
        }
        return (0..<days).reversed().map { offset in
            let d = calendar.date(byAdding: .day, value: -offset, to: endDay)!
            return (d, byDay[d] ?? 0)
        }
    }

    struct FitnessPoint: Identifiable, Equatable {
        var id: Date { date }
        var date: Date
        var fitness: Double   // CTL — 42-day EWMA
        var fatigue: Double   // ATL — 7-day EWMA
        var form: Double { fitness - fatigue } // TSB
    }

    /// Banister impulse-response model over the last `days` days ending on
    /// `endingOn` (seeded with everything older so the start isn't artificially zero).
    func fitnessSeries(days: Int = 90, endingOn: Date = Date()) -> [FitnessPoint] {
        let horizon = 300
        let series = dailyLoads(days: horizon, endingOn: endingOn)
        var ctl = 0.0, atl = 0.0
        let kC = 1 - exp(-1.0 / 42.0), kA = 1 - exp(-1.0 / 7.0)
        var out: [FitnessPoint] = []
        for (i, day) in series.enumerated() {
            ctl += (day.load - ctl) * kC
            atl += (day.load - atl) * kA
            if i >= horizon - days {
                out.append(FitnessPoint(date: day.date, fitness: ctl, fatigue: atl))
            }
        }
        return out
    }

    /// Acute:chronic workload ratio as of `endingOn` — 7-day load vs 28-day average weekly load.
    func acuteChronicRatio(endingOn: Date = Date()) -> Double? {
        let series = dailyLoads(days: 28, endingOn: endingOn)
        let chronicWeekly = series.map(\.load).reduce(0, +) / 4
        let acute = series.suffix(7).map(\.load).reduce(0, +)
        guard chronicWeekly > 1 else { return nil }
        return acute / chronicWeekly
    }

    // MARK: - Weekly aggregates

    struct WeekSummary: Identifiable, Equatable {
        var id: Date { weekStart }
        var weekStart: Date
        var miles: Double
        var runMiles: Double
        var seconds: Int
        var runCount: Int
        var elevationFeet: Int
    }

    /// Last `count` calendar weeks (oldest first), current week last.
    func weeklySummaries(count: Int) -> [WeekSummary] {
        let thisWeek = startOfWeek(Date())
        var byWeek: [Date: WeekSummary] = [:]
        for a in activities {
            let w = startOfWeek(a.startLocal)
            var s = byWeek[w] ?? WeekSummary(weekStart: w, miles: 0, runMiles: 0, seconds: 0, runCount: 0, elevationFeet: 0)
            s.miles += a.distanceMiles
            if a.isRun { s.runMiles += a.distanceMiles; s.runCount += 1 }
            s.seconds += a.movingTimeSeconds
            s.elevationFeet += a.elevationGainFeet
            byWeek[w] = s
        }
        return (0..<count).reversed().compactMap { offset in
            guard let w = calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeek) else { return nil }
            return byWeek[w] ?? WeekSummary(weekStart: w, miles: 0, runMiles: 0, seconds: 0, runCount: 0, elevationFeet: 0)
        }
    }

    var thisWeek: WeekSummary { weeklySummaries(count: 1).last! }

    func startOfWeek(_ date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// Consecutive weeks (ending this week or last week) with at least one run.
    var weekStreak: Int {
        let weeks = weeklySummaries(count: 104)
        var streak = 0
        for (i, w) in weeks.reversed().enumerated() {
            if w.runCount > 0 { streak += 1 }
            else if i == 0 { continue } // current week may just not have a run yet
            else { break }
        }
        return streak
    }

    // MARK: - Career totals & monthly history

    struct CareerStats {
        var runMiles = 0.0, runSeconds = 0, runCount = 0
        var rideMiles = 0.0, rideSeconds = 0, rideCount = 0
        var elevationFeet = 0, calories = 0
        var firstActivity: Date?
    }

    /// Lifetime totals across the whole synced history.
    var career: CareerStats {
        var s = CareerStats()
        for a in activities {
            if a.isRun { s.runMiles += a.distanceMiles; s.runSeconds += a.movingTimeSeconds; s.runCount += 1 }
            if a.isRide { s.rideMiles += a.distanceMiles; s.rideSeconds += a.movingTimeSeconds; s.rideCount += 1 }
            s.elevationFeet += a.elevationGainFeet
            s.calories += a.calories
        }
        s.firstActivity = activities.last?.startLocal
        return s
    }

    /// Run miles for a calendar year, optionally only through a given
    /// day-of-year — so "this year vs last year" compares like with like.
    func runMiles(inYear year: Int, throughDayOfYear day: Int? = nil) -> Double {
        activities.filter { a in
            guard a.isRun, calendar.component(.year, from: a.startLocal) == year else { return false }
            if let day { return calendar.ordinality(of: .day, in: .year, for: a.startLocal) ?? 0 <= day }
            return true
        }.reduce(0) { $0 + $1.distanceMiles }
    }

    /// Number of runs for a calendar year, optionally only through a given
    /// day-of-year — so "this year vs last year" compares like with like.
    func runCount(inYear year: Int, throughDayOfYear day: Int? = nil) -> Int {
        activities.filter { a in
            guard a.isRun, calendar.component(.year, from: a.startLocal) == year else { return false }
            if let day { return calendar.ordinality(of: .day, in: .year, for: a.startLocal) ?? 0 <= day }
            return true
        }.count
    }

    struct MonthSummary: Identifiable, Equatable {
        var id: Date { monthStart }
        var monthStart: Date
        var runMiles: Double
        var runCount: Int
    }

    /// Last `count` calendar months of running (oldest first, current last).
    func monthlySummaries(count: Int) -> [MonthSummary] {
        let thisMonth = calendar.dateInterval(of: .month, for: Date())?.start ?? Date()
        var byMonth: [Date: MonthSummary] = [:]
        for a in runs {
            guard let m = calendar.dateInterval(of: .month, for: a.startLocal)?.start else { continue }
            var s = byMonth[m] ?? MonthSummary(monthStart: m, runMiles: 0, runCount: 0)
            s.runMiles += a.distanceMiles
            s.runCount += 1
            byMonth[m] = s
        }
        return (0..<count).reversed().compactMap { offset in
            guard let m = calendar.date(byAdding: .month, value: -offset, to: thisMonth) else { return nil }
            return byMonth[m] ?? MonthSummary(monthStart: m, runMiles: 0, runCount: 0)
        }
    }

    /// Biggest single running day ever.
    var biggestDay: (date: Date, miles: Double)? {
        let byDay = Dictionary(grouping: runs) { calendar.startOfDay(for: $0.startLocal) }
        return byDay.map { ($0.key, $0.value.reduce(0) { $0 + $1.distanceMiles }) }
            .max { $0.1 < $1.1 }
    }

    // MARK: - Personal records

    var personalRecords: [PersonalRecord] {
        var prs: [PersonalRecord] = []
        func add(_ label: String, _ a: Activity?, _ value: String) {
            guard let a else { return }
            prs.append(PersonalRecord(label: label, value: value, activityID: a.id,
                                      activityName: a.name, date: a.startLocal))
        }
        let longest = runs.max { $0.distanceMiles < $1.distanceMiles }
        add("Longest Run", longest, longest.map { Fmt.miles($0.distanceMiles) + " mi" } ?? "")

        let fastestPace = runs.filter { $0.distanceMiles >= 1 }
            .min { ($0.paceSecondsPerMile ?? .infinity) < ($1.paceSecondsPerMile ?? .infinity) }
        add("Fastest Avg Pace", fastestPace, Fmt.pace(fastestPace?.paceSecondsPerMile) + " /mi")

        let fastestSplit: (Activity, Activity.Split)? = runs
            .flatMap { a in a.splits.map { (a, $0) } }
            .filter { $0.1.seconds > 240 } // ignore partial-mile artifacts
            .min { $0.1.seconds < $1.1.seconds }
        if let (a, split) = fastestSplit {
            add("Fastest Mile Split", a, Fmt.duration(Int(split.seconds)))
        }
        let biggestWeek = weeklySummaries(count: 104).max { $0.runMiles < $1.runMiles }
        if let w = biggestWeek, w.runMiles > 0, let anchor = runs.first(where: { startOfWeek($0.startLocal) == w.weekStart }) {
            add("Biggest Week", anchor, Fmt.miles(w.runMiles) + " mi")
        }
        let mostClimb = runs.max { $0.elevationGainFeet < $1.elevationGainFeet }
        if let c = mostClimb, c.elevationGainFeet > 50 {
            add("Most Climbing", c, "\(c.elevationGainFeet) ft")
        }
        return prs
    }

    // MARK: - Distance PRs (the PR Wall)

    struct DistancePR: Identifiable {
        var label: String
        var targetMiles: Double
        var seconds: Double
        var activityID: String
        var activityName: String
        var date: Date
        var id: String { label }
        var paceSecPerMile: Double { seconds / targetMiles }
    }

    static let wallDistances: [(label: String, miles: Double)] = [
        ("1 Mile", 1.0),
        ("5K", 3.107),
        ("10K", 6.214),
        ("15K", 9.321),
        ("10 Mile", 10.0),
        ("Half Marathon", 13.109),
        ("Marathon", 26.219),
    ]

    /// One best-ever time per standard distance, engraved-plate material.
    ///
    /// Splits are normalized to ~1 mile each at parse time (StravaSync), so a
    /// sliding window over cumulative split time finds the best *embedded*
    /// effort at a distance from any run long enough to contain it — a 5K PR
    /// can come from mile 2-5 of a 10-miler, same as a dedicated race would
    /// show on a GPS watch. Runs without splits (Health imports) only
    /// qualify when their total distance is a close match to the target,
    /// using pace extrapolation as a fallback rather than a real interval.
    var distancePRs: [DistancePR] {
        var best: [String: (Activity, Double)] = [:]

        for (label, target) in Analytics.wallDistances {
            for a in runs where a.distanceMiles >= target * 0.98 {
                var time: Double?

                if a.splits.count >= Int(target.rounded(.up)) {
                    let sorted = a.splits.sorted { $0.mile < $1.mile }
                    var cumTime: [Double] = [0]
                    for s in sorted { cumTime.append(cumTime.last! + s.seconds) }
                    let n = cumTime.count
                    for start in 0..<(n - 1) {
                        for end in (start + 1)..<n {
                            let dist = Double(end - start)
                            guard dist >= target else { continue }
                            let prevDist = Double(end - 1 - start)
                            let remaining = target - prevDist
                            let splitTime = cumTime[end] - cumTime[end - 1]
                            let prevTime = cumTime[end - 1] - cumTime[start]
                            let candidate = prevTime + splitTime * remaining
                            if time == nil || candidate < time! { time = candidate }
                            break
                        }
                    }
                } else if let pace = a.paceSecondsPerMile, a.distanceMiles <= target * 1.15 {
                    time = pace * target
                }

                if let time, time > 0, best[label].map({ time < $0.1 }) ?? true {
                    best[label] = (a, time)
                }
            }
        }

        return Analytics.wallDistances.compactMap { label, miles in
            guard let (a, time) = best[label] else { return nil }
            return DistancePR(label: label, targetMiles: miles, seconds: time,
                              activityID: a.id, activityName: a.name, date: a.startLocal)
        }
    }

    // MARK: - Race prediction (Riegel)

    /// Best recent race-effort baseline: fastest run ≥ 15 min in the last 90 days.
    var predictionBaseline: Activity? {
        let cutoff = Date().addingTimeInterval(-90 * 86400)
        return runs.filter { $0.startLocal > cutoff && $0.movingTimeSeconds >= 15 * 60 && $0.paceSecondsPerMile != nil }
            .min { $0.paceSecondsPerMile! < $1.paceSecondsPerMile! }
    }

    /// Riegel's exponent, standard 1.06 through half-marathon distance but
    /// ramped up to 1.16 by the marathon — past 13.1 miles, aerobic/glycogen
    /// fade costs a lot more than a flat exponent admits, so a 1.06
    /// extrapolation from a short effort predicts marathon times nobody
    /// without serious long-run mileage can actually hold (e.g. barely
    /// slower per-mile than the same runner's half).
    private func riegelExponent(distanceMiles: Double) -> Double {
        let halfMiles = RaceDistance.half.miles
        guard distanceMiles > halfMiles else { return 1.06 }
        let marathonMiles = RaceDistance.marathon.miles
        let t = min(1, (distanceMiles - halfMiles) / (marathonMiles - halfMiles))
        return 1.06 + t * 0.10
    }

    /// Predicted finish time in seconds for a race distance, via Riegel.
    func predictedTime(for race: RaceDistance) -> Int? {
        guard let base = predictionBaseline else { return nil }
        let t1 = Double(base.movingTimeSeconds)
        let d1 = base.distanceMiles
        guard d1 > 0.5 else { return nil }
        let exponent = riegelExponent(distanceMiles: race.miles)
        return Int(t1 * pow(race.miles / d1, exponent))
    }

    // MARK: - Pace trend

    struct PacePoint: Identifiable, Equatable {
        var id: String
        var date: Date
        var paceSecPerMile: Double
        var miles: Double
    }

    func paceTrend(days: Int = 120) -> [PacePoint] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        return runs.filter { $0.startLocal > cutoff }
            .compactMap { a in
                guard let p = a.paceSecondsPerMile, a.distanceMiles >= 1 else { return nil }
                return PacePoint(id: a.id, date: a.startLocal, paceSecPerMile: p, miles: a.distanceMiles)
            }
            .sorted { $0.date < $1.date }
    }
}
