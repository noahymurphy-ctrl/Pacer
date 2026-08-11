import Foundation
import EventKit
import WidgetKit

// What the Agenda/Tasks widgets read. Mirrored in PacerWidgets.swift —
// keep the two in sync.
struct AgendaEvent: Codable {
    var id: String
    var title: String
    var cal: String
    var start: Date
    var end: Date
    var allDay: Bool
}

struct AgendaReminder: Codable {
    var id: String
    var title: String
    var list: String
    var due: Date?
    var overdue: Bool
}

struct Agenda: Codable {
    var events: [AgendaEvent]
    var reminders: [AgendaReminder]
    var openCount: Int
    var updated: Date
    var calAccess: Bool
    var remAccess: Bool
}

/// Feeds the desktop Agenda and Tasks widgets. The sandboxed widget process
/// can't touch EventKit, so the app (and its LaunchAgent headless mode) does
/// the reading here and hands the widgets a JSON snapshot; check-offs flow
/// the other way through pending.json.
enum AgendaFeed {
    static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Pacer", isDirectory: true)
    static var agendaURL: URL { dir.appendingPathComponent("agenda.json") }
    static var pendingURL: URL { dir.appendingPathComponent("pending.json") }
    private static let ek = EKEventStore()
    private static var timer: Timer?

    /// App-side entry: ask for access the first time, publish, and keep
    /// publishing every 5 minutes while the app is open.
    static func startFromApp() {
        Task {
            // Ask whenever we don't already hold full access, not just when the
            // status is .notDetermined. A prior "Add Only" grant leaves the
            // status at .writeOnly, which is neither notDetermined nor
            // fullAccess — gating on notDetermined meant we never asked again
            // and the Agenda widget stayed permanently empty. Re-requesting
            // when the user has actually denied us is a silent no-op.
            if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
                _ = try? await ek.requestFullAccessToEvents()
            }
            if EKEventStore.authorizationStatus(for: .reminder) != .fullAccess {
                _ = try? await ek.requestFullAccessToReminders()
            }
            await publish()
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { await publish() }
        }
    }

    /// LaunchAgent entry (`Pacer --publish-agenda`): no prompts, no window —
    /// publish with whatever access is already granted, then exit.
    static func runHeadlessAndExit() -> Never {
        Task {
            await publish()
            // Give the WidgetCenter XPC message a beat to leave the process.
            try? await Task.sleep(nanoseconds: 700_000_000)
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }

    static func publish() async {
        let calOK = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        let remOK = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        if remOK { await applyPendingCompletions() }

        var events: [AgendaEvent] = []
        if calOK {
            let cal = Calendar.current
            let start = cal.startOfDay(for: Date())
            let end = cal.date(byAdding: .day, value: 7, to: start)!
            let pred = ek.predicateForEvents(withStart: start, end: end, calendars: nil)
            events = ek.events(matching: pred)
                .filter { $0.endDate > Date() }
                .sorted { $0.startDate < $1.startDate }
                .prefix(12)
                .map { AgendaEvent(id: $0.eventIdentifier ?? UUID().uuidString,
                                   title: $0.title ?? "Untitled",
                                   cal: $0.calendar?.title ?? "",
                                   start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay) }
        }

        var reminders: [AgendaReminder] = []
        var open = 0
        if remOK {
            let all = await fetchIncomplete()
            open = all.count
            reminders = all
                .sorted { ($0.dueDateComponents?.date ?? .distantFuture) < ($1.dueDateComponents?.date ?? .distantFuture) }
                .prefix(12)
                .map { r in
                    let due = r.dueDateComponents?.date
                    return AgendaReminder(id: r.calendarItemIdentifier,
                                          title: r.title ?? "Untitled",
                                          list: r.calendar?.title ?? "",
                                          due: due,
                                          overdue: due.map { $0 < Date() } ?? false)
                }
        }

        let agenda = Agenda(events: events, reminders: reminders, openCount: open,
                            updated: Date(), calAccess: calOK, remAccess: remOK)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(agenda) {
            try? data.write(to: agendaURL, options: .atomic)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "PacerAgenda")
        WidgetCenter.shared.reloadTimelines(ofKind: "PacerTasks")
    }

    private static func fetchIncomplete() async -> [EKReminder] {
        await withCheckedContinuation { cont in
            let pred = ek.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            ek.fetchReminders(matching: pred) { cont.resume(returning: $0 ?? []) }
        }
    }

    /// The widget's check-off intent drops reminder IDs into pending.json;
    /// this marks them completed in the real Reminders database.
    private static func applyPendingCompletions() async {
        guard let data = try? Data(contentsOf: pendingURL),
              let ids = try? JSONDecoder().decode([String].self, from: data),
              !ids.isEmpty else { return }
        var remaining: [String] = []
        for id in ids {
            guard let rem = ek.calendarItem(withIdentifier: id) as? EKReminder else { continue }
            rem.isCompleted = true
            do { try ek.save(rem, commit: false) } catch { remaining.append(id) }
        }
        try? ek.commit()
        // Only rewrite when something changed, so the launchd WatchPaths
        // trigger on this file settles instead of re-firing forever.
        if remaining != ids, let out = try? JSONEncoder().encode(remaining) {
            try? out.write(to: pendingURL, options: .atomic)
        }
    }
}
