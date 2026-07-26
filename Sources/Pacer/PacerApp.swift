import SwiftUI
import AppKit

/// Sizes the window to the screen's visible area (everything except the menu
/// bar and Dock) right at launch — a windowed maximize rather than true
/// fullscreen, so the menu bar and Dock stay reachable and every page's
/// GeometryReader-based layout gets the full space it was designed to fill.
final class PacerAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A widget tap that opens Calendar/Reminders shouldn't also produce
        // a second Pacer window merged in as a tab alongside it.
        NSWindow.allowsAutomaticWindowTabbing = false
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first else { return }
            let screen = window.screen ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                window.setFrame(visible, display: true)
            }
        }
    }
}

@main
enum PacerMain {
    static func main() {
        // LaunchAgent mode: publish the widget agenda snapshot and exit
        // without ever standing up the SwiftUI app.
        if CommandLine.arguments.contains("--publish-agenda") {
            AgendaFeed.runHeadlessAndExit()
        }
        PacerApp.main()
    }
}

struct PacerApp: App {
    @NSApplicationDelegateAdaptor(PacerAppDelegate.self) private var appDelegate
    @StateObject private var store = Store()

    init() {
        Theme.registerFonts()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .frame(minWidth: 1060, minHeight: 720)
                .background(Theme.asphalt)
                .preferredColorScheme(.dark)
                .onAppear { store.load() }
        }
        .windowStyle(.hiddenTitleBar)
    }
}

// MARK: - Root layout: lane-numbered rail + page

enum Page: Int, CaseIterable, Identifiable {
    case dashboard = 1, activities, trends, records, prWall, health, deepDive, settings
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .activities: "Activities"
        case .trends: "Trends"
        case .records: "Records"
        case .prWall: "PR Wall"
        case .health: "Health"
        case .deepDive: "Deep Dive"
        case .settings: "Settings"
        }
    }
    var icon: String {
        switch self {
        case .dashboard: "gauge.with.needle"
        case .activities: "figure.run"
        case .trends: "chart.xyaxis.line"
        case .records: "trophy"
        case .prWall: "medal"
        case .health: "heart"
        case .deepDive: "magnifyingglass"
        case .settings: "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var page: Page = .dashboard
    @StateObject private var coach = Coach()

    var body: some View {
        GeometryReader { geo in
            let railWidth = min(194, max(176, geo.size.width * 0.128))
            ZStack(alignment: .top) {
                HStack(spacing: 0) {
                    rail(width: railWidth)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    Group {
                        switch page {
                        case .dashboard: DashboardView()
                        case .activities: ActivitiesView()
                        case .trends: TrendsView()
                        case .records: RecordsView()
                        case .prWall: PRWallView()
                        case .health: HealthView()
                        case .deepDive: DeepDiveView()
                        case .settings: SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(Theme.asphalt)

                if let message = store.confirmationBanner {
                    confirmationBanner(message)
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(1)
                }

            }
        }
        .environmentObject(coach)
        .onAppear {
            coach.start(store: store)
            AgendaFeed.startFromApp()
        }
        // Widget taps arrive as pacer:// URLs — hand off to the real app.
        // macOS has to launch/activate Pacer to deliver the URL at all, so
        // immediately hiding it right after is the only way a tap ends up
        // showing just Calendar/Reminders instead of a stray Pacer window.
        .onOpenURL { url in
            let target = url.host == "reminders"
                ? "/System/Applications/Reminders.app"
                : "/System/Applications/Calendar.app"
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: target),
                                               configuration: NSWorkspace.OpenConfiguration())
            NSApp.hide(nil)
        }
    }

    private func confirmationBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.infield)
            Text(message)
                .font(Theme.body(12.5, weight: .medium))
                .foregroundStyle(Theme.chalk)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.lane, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.infield.opacity(0.35)))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .frame(maxWidth: .infinity)
    }

    /// Navigation rail styled as numbered track lanes.
    private func rail(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // Wordmark
            VStack(alignment: .leading, spacing: 0) {
                Text("PACER")
                    .font(Theme.display(22))
                    .foregroundStyle(Theme.chalk)
                    .tracking(3)
                Rectangle().fill(Theme.track).frame(width: 30, height: 3)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .padding(.bottom, 14)

            ForEach(Page.allCases) { p in
                laneButton(p)
            }

            Spacer(minLength: 0)

            // Manual Strava sync, always within reach.
            Button {
                Task { await store.sync() }
            } label: {
                HStack(spacing: 7) {
                    if store.syncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(store.syncing ? "Syncing…" : "Sync Strava")
                        .font(Theme.body(12, weight: .medium))
                }
                .foregroundStyle(store.syncing ? Theme.chalkDim : Theme.chalk)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(Theme.lane, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.chalk.opacity(0.08)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.syncing || !StravaSync.isConnected)
            .padding(.horizontal, 10)
            .padding(.bottom, 5)
            .help(StravaSync.isConnected ? "Fetch the latest activities from Strava now" : "Strava is not connected")

            if let last = store.lastSync {
                Text("synced \(last.formatted(.relative(presentation: .named)))")
                    .font(Theme.mono(9.5))
                    .foregroundStyle(Theme.chalkDim.opacity(0.8))
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 10)
            }
        }
        .frame(width: width)
    }

    private func laneButton(_ p: Page) -> some View {
        let active = page == p
        return Button {
            page = p
        } label: {
            HStack(spacing: 11) {
                // Lane number, like the painted digits at the start line.
                Text("\(p.rawValue)")
                    .font(Theme.condensed(13))
                    .foregroundStyle(active ? Theme.track : Theme.chalkDim.opacity(0.55))
                    .frame(width: 14)
                Image(systemName: p.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(active ? Theme.chalk : Theme.chalkDim)
                    .frame(width: 18)
                Text(p.title)
                    .font(Theme.body(13, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Theme.chalk : Theme.chalkDim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 12)
            .background(active ? Theme.lane : .clear, in: RoundedRectangle(cornerRadius: 4))
            .overlay(alignment: .leading) {
                if active {
                    Rectangle().fill(Theme.track).frame(width: 3, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        CarbideScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                TrackCard(title: "Weekly Goal") {
                    HStack(spacing: 14) {
                        CarbideSlider(value: $store.weeklyGoalMiles, range: 5...80, step: 1)
                            .frame(maxWidth: 340)
                        Text("\(Int(store.weeklyGoalMiles)) mi / week")
                            .font(Theme.mono(14)).foregroundStyle(Theme.chalk)
                    }
                    Text("The oval on the dashboard fills as your run miles reach this.")
                        .font(Theme.body(11)).foregroundStyle(Theme.chalkDim)
                }

                TrackCard(title: "Strava") {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(StravaSync.isConnected ? "Connected — shares BeamBoard's link" : "Not connected")
                                .font(Theme.body(13, weight: .medium))
                                .foregroundStyle(StravaSync.isConnected ? Theme.infield : Theme.track)
                            Text(store.syncStatus.isEmpty
                                 ? "Pacer refreshes automatically when data is more than 3 hours old."
                                 : store.syncStatus)
                                .font(Theme.body(11)).foregroundStyle(Theme.chalkDim)
                        }
                        Spacer()
                        Button(store.syncing ? "Syncing…" : "Sync Now") {
                            Task { await store.sync() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.track)
                        .disabled(store.syncing || !StravaSync.isConnected)
                    }
                }

                TrackCard(title: "About") {
                    Text("Pacer — your training buddy. Runs entirely on this Mac: Strava data and Health imports are stored in ~/Library/Application Support/Pacer and never leave the machine.")
                        .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                }
            }
            .padding(.bottom, 24)
        }
        .pacerPage(title: "Settings", subtitle: "Goals and connections")
    }
}
