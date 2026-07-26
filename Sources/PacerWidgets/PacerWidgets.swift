import WidgetKit
import SwiftUI

// Snapshot the main app writes to the shared app-group container.
// Mirror of Store.WidgetSnapshot — keep the two in sync.
struct Snapshot: Codable {
    var weekMiles: Double
    var goalMiles: Double
    var runCount: Int
    var weekSeconds: Int
    var lastRunName: String
    var lastRunMiles: Double
    var lastRunPaceSecPerMile: Double
    var lastRunDate: Date
    var fitness: Double
    var fatigue: Double
    var updated: Date
    var weekStreak: Int?
    var elevationFeet: Int?
    var restingHR: Double?
    var hrvMs: Double?
    var sleepHours: Double?
    var recoveryLabel: String?
    var recoveryGood: Bool?
    var form: Double?
    var acwr: Double?
    var sleepWeek: [Double]?

    static let placeholder = Snapshot(weekMiles: 12.4, goalMiles: 20, runCount: 3, weekSeconds: 6100,
                                      lastRunName: "Morning Run", lastRunMiles: 5.0,
                                      lastRunPaceSecPerMile: 8 * 60 + 15,
                                      lastRunDate: Date(), fitness: 41, fatigue: 50, updated: Date(),
                                      weekStreak: 4, elevationFeet: 900, restingHR: 54, hrvMs: 78,
                                      sleepHours: 7.6, recoveryLabel: "Recovered", recoveryGood: true,
                                      form: -9, acwr: 1.1,
                                      sleepWeek: [6.8, 7.4, 8.1, 6.2, 7.9, 8.4, 7.6])

    /// Reads the snapshot. Primary: Pacer's own data folder in the REAL user
    /// home, reachable from the sandbox via a read-only path exception in the
    /// entitlements (group containers are TCC-protected on macOS 15+ and
    /// unreliable for ad-hoc-signed apps). Fallback: the group container.
    static func load() -> Snapshot? {
        // In a sandboxed appex, homeDirectoryForCurrentUser is the appex's
        // container — resolve the real home through the passwd entry instead.
        let realHome = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
        var candidates = [realHome.appendingPathComponent("Library/Application Support/Pacer/widget.json")]
        if let sys = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: PacerShared.groupID) {
            candidates.append(sys.appendingPathComponent("Library/Application Support/widget.json"))
        }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        for url in candidates {
            guard let data = try? Data(contentsOf: url) else {
                NSLog("PacerWidgets: no snapshot at %@", url.path)
                continue
            }
            if let snap = try? dec.decode(Snapshot.self, from: data) {
                NSLog("PacerWidgets: loaded snapshot from %@", url.path)
                return snap
            }
            NSLog("PacerWidgets: snapshot at %@ failed to decode", url.path)
        }
        return nil
    }
}

enum PacerShared {
    static let groupID = "22SKPDH8A3.com.noahmurphy.pacer"
}

// Carbide palette, duplicated here because the appex is its own binary —
// keep in sync with Theme.swift in the main app.
enum P {
    static let asphalt  = Color(red: 0.039, green: 0.039, blue: 0.043)  // carbon bg
    static let track    = Color(red: 0.949, green: 0.949, blue: 0.957)  // white accent
    static let deep     = Color(red: 0.545, green: 0.545, blue: 0.573)  // steel
    static let chalk    = Color(red: 0.878, green: 0.878, blue: 0.890)  // text
    static let dim      = Color(red: 0.463, green: 0.463, blue: 0.494)  // secondary
    static let gold     = Color(red: 1.000, green: 1.000, blue: 1.000)  // peaks
    static let good     = Color(red: 0.729, green: 0.729, blue: 0.749)  // positive
}

func fmtPace(_ sp: Double) -> String {
    guard sp.isFinite, sp > 0 else { return "—" }
    return String(format: "%d:%02d", Int(sp) / 60, Int(sp) % 60)
}

// MARK: - Shared bits

struct Label9: View {
    var text: String
    var color: Color = P.dim
    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
            .kerning(1.4)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

struct Readout: View {
    var value: String
    var label: String
    var color: Color = P.chalk
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Label9(text: label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The "no snapshot yet" face all widgets share.
struct NoData: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label9(text: "PACER", color: P.dim)
            Spacer()
            Text("Open Pacer once\nto feed the widget.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(P.dim)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Timeline

struct Entry: TimelineEntry {
    var date: Date
    var snap: Snapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snap: .placeholder) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date(), snap: Snapshot.load() ?? .placeholder))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: Date(), snap: Snapshot.load())
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date())!
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

// MARK: - Oval drawing (small copy of the app's stadium shape)

struct MiniStadium: Shape {
    func path(in rect: CGRect) -> Path {
        let r = rect.height / 2
        let leftC = CGPoint(x: rect.minX + r, y: rect.midY)
        let rightC = CGPoint(x: rect.maxX - r, y: rect.midY)
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: leftC.x, y: rect.maxY))
        p.addArc(center: leftC, radius: r, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: rightC.x, y: rect.minY))
        p.addArc(center: rightC, radius: r, startAngle: .degrees(270), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }
}

struct OvalMini: View {
    var progress: Double
    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size).insetBy(dx: 6, dy: 6)
            ZStack {
                MiniStadium().path(in: rect)
                    .strokedPath(StrokeStyle(lineWidth: 1))
                    .fill(P.chalk.opacity(0.15))
                if progress >= 1 {
                    MiniStadium().path(in: rect)
                        .strokedPath(StrokeStyle(lineWidth: 4, lineCap: .round))
                        .fill(P.deep.opacity(0.8))
                }
                MiniStadium().path(in: rect)
                    .trimmedPath(from: 0, to: progress > 0 && progress.truncatingRemainder(dividingBy: 1) == 0
                                 ? 1 : progress.truncatingRemainder(dividingBy: 1))
                    .strokedPath(StrokeStyle(lineWidth: 4, lineCap: .round))
                    .fill(P.track)
            }
        }
        .aspectRatio(1.9, contentMode: .fit)
    }
}

// MARK: - 1. This Week (the loop + weekly stats)

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PacerWeek", provider: Provider()) { entry in
            WeekView(snap: entry.snap)
                .containerBackground(P.asphalt, for: .widget)
        }
        .configurationDisplayName("This Week")
        .description("The oval with your weekly mileage, runs, time, and climb.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct WeekView: View {
    var snap: Snapshot?
    @Environment(\.widgetFamily) var family

    var body: some View {
        if let snap {
            if family == .systemMedium {
                HStack(spacing: 14) {
                    VStack(spacing: 2) {
                        OvalMini(progress: snap.goalMiles > 0 ? snap.weekMiles / snap.goalMiles : 0)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(String(format: "%.1f", snap.weekMiles))
                                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                                .foregroundStyle(P.chalk)
                            Text("/ \(Int(snap.goalMiles)) MI")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .kerning(1)
                                .foregroundStyle(P.dim)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label9(text: "THIS WEEK")
                            Spacer()
                            if snap.weekMiles >= snap.goalMiles {
                                Label9(text: "GOAL MET", color: P.gold)
                            }
                        }
                        HStack(spacing: 0) {
                            Readout(value: "\(snap.runCount)", label: "RUNS")
                            Readout(value: "\(snap.weekSeconds / 3600)H \((snap.weekSeconds % 3600) / 60)M", label: "TIME")
                        }
                        HStack(spacing: 0) {
                            Readout(value: "\(snap.elevationFeet ?? 0)", label: "CLIMB FT")
                            Readout(value: "\(snap.weekStreak ?? 0)", label: "WK STREAK", color: P.gold)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 4) {
                    OvalMini(progress: snap.goalMiles > 0 ? snap.weekMiles / snap.goalMiles : 0)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "%.1f", snap.weekMiles))
                            .font(.system(size: 22, weight: .semibold, design: .monospaced))
                            .foregroundStyle(P.chalk)
                        Text("/ \(Int(snap.goalMiles)) MI")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(P.dim)
                    }
                }
            }
        } else {
            NoData()
        }
    }
}

// MARK: - 2. Health

struct HealthWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PacerHealth", provider: Provider()) { entry in
            HealthView(snap: entry.snap)
                .containerBackground(P.asphalt, for: .widget)
        }
        .configurationDisplayName("Health")
        .description("Resting HR, HRV, sleep, and today's recovery verdict.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct HealthView: View {
    var snap: Snapshot?
    @Environment(\.widgetFamily) var family

    var body: some View {
        if let snap, snap.restingHR != nil || snap.hrvMs != nil || snap.sleepHours != nil {
            VStack(alignment: .leading, spacing: family == .systemMedium ? 10 : 6) {
                HStack(spacing: 6) {
                    Label9(text: "HEALTH")
                    Spacer()
                    if let label = snap.recoveryLabel {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(snap.recoveryGood == true ? P.good : P.track)
                                .frame(width: 5, height: 5)
                            Label9(text: label.uppercased(),
                                   color: snap.recoveryGood == true ? P.good : P.track)
                        }
                    }
                }
                Spacer(minLength: 0)
                if family == .systemMedium {
                    HStack(alignment: .bottom, spacing: 14) {
                        HStack(spacing: 0) {
                            Readout(value: snap.restingHR.map { String(format: "%.0f", $0) } ?? "—", label: "RESTING HR")
                            Readout(value: snap.hrvMs.map { String(format: "%.0f", $0) } ?? "—", label: "HRV MS")
                            Readout(value: snap.sleepHours.map { String(format: "%.1fH", $0) } ?? "—", label: "SLEEP")
                        }
                        if let week = snap.sleepWeek, !week.isEmpty {
                            SleepStrip(nights: week)
                                .frame(width: 96)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 0) {
                            Readout(value: snap.restingHR.map { String(format: "%.0f", $0) } ?? "—", label: "RHR")
                            Readout(value: snap.hrvMs.map { String(format: "%.0f", $0) } ?? "—", label: "HRV")
                        }
                        Readout(value: snap.sleepHours.map { String(format: "%.1fH", $0) } ?? "—", label: "SLEEP")
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if snap != nil {
            VStack(alignment: .leading, spacing: 4) {
                Label9(text: "HEALTH")
                Spacer()
                Text("Drop a Health export\nin Pacer to fill this in.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(P.dim)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            NoData()
        }
    }
}

/// Seven nights of sleep as bars against the 8-hour line — nights at or
/// above 7h render bright, short nights render steel.
struct SleepStrip: View {
    var nights: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                let maxH = max(9, nights.max() ?? 9)
                let w = (geo.size.width - CGFloat(nights.count - 1) * 3) / CGFloat(nights.count)
                ZStack(alignment: .bottom) {
                    // 8-hour target line
                    Rectangle()
                        .fill(P.dim.opacity(0.5))
                        .frame(height: 1)
                        .offset(y: -geo.size.height * 8 / maxH)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(nights.enumerated()), id: \.offset) { _, h in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(h >= 7 ? P.chalk : P.deep.opacity(0.7))
                                .frame(width: w, height: max(2, geo.size.height * h / maxH))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 30)
            Label9(text: "SLEEP · 7 NIGHTS")
        }
    }
}

// MARK: - 3. Training Status (form, load ramp, last run)

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PacerStatus", provider: Provider()) { entry in
            StatusView(snap: entry.snap)
                .containerBackground(P.asphalt, for: .widget)
        }
        .configurationDisplayName("Training Status")
        .description("Form, fitness vs fatigue, load ramp, and your last run.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct StatusView: View {
    var snap: Snapshot?
    @Environment(\.widgetFamily) var family

    private func rampLabel(_ r: Double) -> (String, Color) {
        switch r {
        case ..<0.8: ("RAMP LOW", P.dim)
        case ..<1.3: ("RAMP SAFE", P.good)
        case ..<1.5: ("RAMP FAST", P.chalk)
        default: ("RAMP SPIKING", P.track)
        }
    }

    var body: some View {
        if let snap {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label9(text: "TRAINING STATUS")
                    Spacer()
                    if let acwr = snap.acwr {
                        let (label, color) = rampLabel(acwr)
                        Label9(text: label, color: color)
                    }
                }
                Spacer(minLength: 0)
                if family == .systemMedium {
                    HStack(spacing: 0) {
                        Readout(value: snap.form.map { String(format: "%+.0f", $0) } ?? "—",
                                label: "FORM",
                                color: (snap.form ?? 0) >= -20 ? P.good : P.track)
                        Readout(value: String(format: "%.0f/%.0f", snap.fitness, snap.fatigue),
                                label: "FIT / FATIGUE")
                        Readout(value: snap.acwr.map { String(format: "%.2f×", $0) } ?? "—",
                                label: "LOAD RAMP")
                    }
                    Divider().overlay(P.chalk.opacity(0.12))
                    HStack(spacing: 6) {
                        Label9(text: "LAST RUN")
                        Text("\(snap.lastRunName) · \(String(format: "%.1f", snap.lastRunMiles)) mi · \(fmtPace(snap.lastRunPaceSecPerMile))/mi")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(P.chalk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                } else {
                    Readout(value: snap.form.map { String(format: "%+.0f", $0) } ?? "—",
                            label: "FORM",
                            color: (snap.form ?? 0) >= -20 ? P.good : P.track)
                    HStack(spacing: 0) {
                        Readout(value: String(format: "%.0f", snap.fitness), label: "FIT")
                        Readout(value: String(format: "%.0f", snap.fatigue), label: "FATIGUE")
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            NoData()
        }
    }
}

// MARK: - Agenda + Tasks (EventKit feed published by the app as agenda.json)

// Mirror of AgendaFeed's types in the main app — keep in sync.
struct WAgendaEvent: Codable, Identifiable {
    var id: String
    var title: String
    var cal: String
    var start: Date
    var end: Date
    var allDay: Bool
}

struct WAgendaReminder: Codable, Identifiable {
    var id: String
    var title: String
    var list: String
    var due: Date?
    var overdue: Bool
}

struct WAgenda: Codable {
    var events: [WAgendaEvent]
    var reminders: [WAgendaReminder]
    var openCount: Int
    var updated: Date
    var calAccess: Bool
    var remAccess: Bool

    static var pacerDir: URL {
        let realHome = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
        return realHome.appendingPathComponent("Library/Application Support/Pacer")
    }

    static func load() -> WAgenda? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: pacerDir.appendingPathComponent("agenda.json")),
              let agenda = try? dec.decode(WAgenda.self, from: data) else { return nil }
        return agenda
    }

    /// Reminder IDs the widget has checked off that the app hasn't yet
    /// committed to the real Reminders database.
    static func loadPending() -> Set<String> {
        guard let data = try? Data(contentsOf: pacerDir.appendingPathComponent("pending.json")),
              let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(ids)
    }

    static let placeholder = WAgenda(
        events: [
            WAgendaEvent(id: "1", title: "Track intervals", cal: "Personal",
                         start: Date().addingTimeInterval(3600), end: Date().addingTimeInterval(7200), allDay: false),
            WAgendaEvent(id: "2", title: "Team standup", cal: "Work",
                         start: Date().addingTimeInterval(10800), end: Date().addingTimeInterval(12600), allDay: false),
        ],
        reminders: [
            WAgendaReminder(id: "a", title: "New running shoes", list: "Errands", due: Date(), overdue: false),
            WAgendaReminder(id: "b", title: "Register for 10K", list: "Running", due: nil, overdue: false),
        ],
        openCount: 2, updated: Date(), calAccess: true, remAccess: true)
}

import AppIntents

/// Tapping a task row toggles its ID in pending.json; the Pacer app (or its
/// LaunchAgent sweep, triggered by launchd watching that file) completes the
/// reminder for real moments later.
struct CompleteReminderIntent: AppIntent {
    static var title: LocalizedStringResource = "Complete Reminder"
    static var description = IntentDescription("Checks a reminder off from the Pacer Tasks widget.")

    @Parameter(title: "Reminder ID")
    var id: String

    init() {}
    init(id: String) { self.id = id }

    func perform() async throws -> some IntentResult {
        let url = WAgenda.pacerDir.appendingPathComponent("pending.json")
        var ids = (try? JSONDecoder().decode([String].self, from: (try? Data(contentsOf: url)) ?? Data())) ?? []
        if let at = ids.firstIndex(of: id) { ids.remove(at: at) } else { ids.append(id) }
        if let data = try? JSONEncoder().encode(ids) {
            try? data.write(to: url, options: .atomic)
        }
        return .result()
    }
}

struct AgendaEntry: TimelineEntry {
    var date: Date
    var agenda: WAgenda?
    var pending: Set<String>
}

struct AgendaProvider: TimelineProvider {
    func placeholder(in context: Context) -> AgendaEntry {
        AgendaEntry(date: Date(), agenda: .placeholder, pending: [])
    }
    func getSnapshot(in context: Context, completion: @escaping (AgendaEntry) -> Void) {
        completion(AgendaEntry(date: Date(), agenda: WAgenda.load() ?? .placeholder, pending: WAgenda.loadPending()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<AgendaEntry>) -> Void) {
        let entry = AgendaEntry(date: Date(), agenda: WAgenda.load(), pending: WAgenda.loadPending())
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date())!
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

private let agendaTimeFmt: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "h:mm"
    return f
}()

private let agendaAmPmFmt: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "a"
    f.amSymbol = "A"; f.pmSymbol = "P"
    return f
}()

private let agendaDayFmt: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "EEE"
    return f
}()

// MARK: - 4. Agenda (medium) — the Carbide calendar

struct AgendaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PacerAgenda", provider: AgendaProvider()) { entry in
            AgendaView(entry: entry)
                .containerBackground(P.asphalt, for: .widget)
        }
        .configurationDisplayName("Agenda")
        .description("Today and what's next, from your calendars.")
        .supportedFamilies([.systemMedium])
    }
}

struct AgendaView: View {
    var entry: AgendaEntry

    private var upcoming: [WAgendaEvent] {
        guard let a = entry.agenda else { return [] }
        return Array(a.events.filter { $0.end > entry.date || $0.allDay }.prefix(3))
    }

    var body: some View {
        if let agenda = entry.agenda, agenda.calAccess {
            HStack(alignment: .top, spacing: 12) {
                // Left: the date block.
                VStack(alignment: .leading, spacing: 1) {
                    Label9(text: "AGENDA")
                    Text(agendaDayFmt.string(from: entry.date).uppercased())
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .kerning(1.5)
                        .foregroundStyle(P.track)
                        .lineLimit(1)
                        .padding(.top, 3)
                    Text("\(Calendar.current.component(.day, from: entry.date))")
                        .font(.system(size: 32, weight: .semibold, design: .monospaced))
                        .foregroundStyle(P.chalk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    let today = agenda.events.filter { Calendar.current.isDateInToday($0.start) }.count
                    Label9(text: today == 0 ? "CLEAR" : "\(today) TODAY",
                           color: today == 0 ? P.dim : P.good)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(width: 62, alignment: .leading)

                Rectangle().fill(P.chalk.opacity(0.10)).frame(width: 1)

                // Right: what's next.
                VStack(alignment: .leading, spacing: 0) {
                    if upcoming.isEmpty {
                        Spacer(minLength: 0)
                        Text("Nothing scheduled\nfor the next 7 days.")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(P.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    } else {
                        ForEach(Array(upcoming.enumerated()), id: \.element.id) { i, ev in
                            if i > 0 {
                                Spacer(minLength: 0).frame(height: 6)
                            }
                            eventRow(ev)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .widgetURL(URL(string: "pacer://calendar"))
        } else if entry.agenda != nil {
            VStack(alignment: .leading, spacing: 4) {
                Label9(text: "AGENDA")
                Spacer()
                Text("Open Pacer and allow\ncalendar access.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(P.dim)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            NoData()
        }
    }

    private func eventRow(_ ev: WAgendaEvent) -> some View {
        let now = ev.start <= entry.date && ev.end > entry.date && !ev.allDay
        let today = Calendar.current.isDateInToday(ev.start)
        return HStack(alignment: .top, spacing: 7) {
            Rectangle()
                .fill(now ? P.gold : (today ? P.track : P.deep.opacity(0.5)))
                .frame(width: 2, height: 17)
            VStack(alignment: .leading, spacing: 1) {
                Text(ev.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(P.chalk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    if now {
                        Label9(text: "NOW", color: P.gold)
                    } else if ev.allDay {
                        Label9(text: today ? "ALL DAY" : "\(agendaDayFmt.string(from: ev.start).uppercased()) · ALL DAY")
                    } else {
                        let time = agendaTimeFmt.string(from: ev.start) + agendaAmPmFmt.string(from: ev.start)
                        Label9(text: today ? time : "\(agendaDayFmt.string(from: ev.start).uppercased()) · \(time)")
                    }
                    if !ev.cal.isEmpty {
                        Label9(text: ev.cal.uppercased(), color: P.dim.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 5. Tasks (small) — the Carbide reminders, with working check-offs

struct TasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PacerTasks", provider: AgendaProvider()) { entry in
            TasksView(entry: entry)
                .containerBackground(P.asphalt, for: .widget)
        }
        .configurationDisplayName("Tasks")
        .description("Your reminders — tap the square to check one off.")
        .supportedFamilies([.systemSmall])
    }
}

struct TasksView: View {
    var entry: AgendaEntry

    var body: some View {
        if let agenda = entry.agenda, agenda.remAccess {
            let open = agenda.reminders.filter { !entry.pending.contains($0.id) }
            let rows = Array(agenda.reminders.prefix(4))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label9(text: "TASKS")
                    Spacer()
                    Label9(text: open.isEmpty ? "CLEAR" : "\(max(agenda.openCount - entry.pending.count, open.count)) OPEN",
                           color: open.isEmpty ? P.good : P.track)
                }
                if rows.isEmpty {
                    Spacer()
                    Text("All clear —\nnothing due.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(P.dim)
                    Spacer()
                } else {
                    Spacer(minLength: 0)
                    ForEach(rows) { r in
                        taskRow(r, done: entry.pending.contains(r.id))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetURL(URL(string: "pacer://reminders"))
        } else if entry.agenda != nil {
            VStack(alignment: .leading, spacing: 4) {
                Label9(text: "TASKS")
                Spacer()
                Text("Open Pacer and allow\nreminders access.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(P.dim)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            NoData()
        }
    }

    private func taskRow(_ r: WAgendaReminder, done: Bool) -> some View {
        Button(intent: CompleteReminderIntent(id: r.id)) {
            HStack(spacing: 7) {
                ZStack {
                    Rectangle()
                        .strokeBorder(done ? P.good : P.deep, lineWidth: 1)
                        .frame(width: 11, height: 11)
                    if done {
                        Image(systemName: "checkmark")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(P.good)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(r.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(done ? P.dim : P.chalk)
                        .strikethrough(done, color: P.dim)
                        .lineLimit(1)
                    if r.overdue && !done {
                        Label9(text: "OVERDUE", color: P.track)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bundle entry

@main
struct PacerWidgetBundle: WidgetBundle {
    var body: some Widget {
        WeekWidget()
        HealthWidget()
        StatusWidget()
        AgendaWidget()
        TasksWidget()
    }
}
