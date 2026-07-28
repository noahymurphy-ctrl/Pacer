import SwiftUI
import CoreText

/// "Carbide" — a machined, monochrome instrument panel.
///
/// Palette: carbon blacks stacked by elevation, a single pure-white accent
/// (the cutting edge), everything else graded steel greys. No hue anywhere;
/// hierarchy is carried entirely by luminance and hairline rules. Type:
/// Barlow Condensed (signage), IBM Plex Mono for anything timed or spoken
/// by the machine, SF Pro for body copy.
///
/// The palette keeps the original role names (track, gold, infield…) so
/// every view retints without being touched — the names now mean
/// accent / peak / positive rather than literal colors.
enum Theme {
    // Named palette — roles, not hues
    static let asphalt   = Color(red: 0.039, green: 0.039, blue: 0.043)  // #0A0A0B window bg
    static let sublayer  = Color(red: 0.071, green: 0.071, blue: 0.078)  // #121214 cards
    static let lane      = Color(red: 0.106, green: 0.106, blue: 0.114)  // #1B1B1D raised card / hover
    static let track     = Color(red: 0.949, green: 0.949, blue: 0.957)  // #F2F2F4 the one accent: white
    static let trackDeep = Color(red: 0.545, green: 0.545, blue: 0.573)  // #8B8B92 accent shadow / steel
    static let chalk     = Color(red: 0.878, green: 0.878, blue: 0.890)  // #E0E0E3 primary text
    static let chalkDim  = Color(red: 0.463, green: 0.463, blue: 0.494)  // #76767E secondary text
    static let gold      = Color(red: 1.000, green: 1.000, blue: 1.000)  // #FFFFFF PRs & peaks — the only pure white
    static let infield   = Color(red: 0.729, green: 0.729, blue: 0.749)  // #BABABF positive deltas

    static let hairline = chalk.opacity(0.10)   // machined rules

    /// The one gap size between major cards/sections on every page — use
    /// this instead of a literal number so the whole app can't drift back
    /// out of sync one page at a time. Sized so the dashboard fits a 14"
    /// MacBook Pro window with the menu bar and Dock visible.
    static let gap: CGFloat = 12

    /// Matches `Analytics.calendar` — weeks start Monday everywhere,
    /// including chart bar/rule alignment, regardless of device region.
    static let mondayCalendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }()

    // MARK: - Bundled fonts

    /// Registers the bundled Barlow Condensed / IBM Plex Mono files.
    /// Safe to call more than once.
    static func registerFonts() {
        let dirs = [
            Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts"),
        ]
        for dir in dirs.compactMap({ $0 }) {
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for f in files where f.pathExtension == "ttf" {
                CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
            }
            if !files.isEmpty { break }
        }
    }

    // Type roles
    static func display(_ size: CGFloat) -> Font {
        .custom("BarlowCondensed-Bold", size: size)
    }
    static func condensed(_ size: CGFloat) -> Font {
        .custom("BarlowCondensed-SemiBold", size: size)
    }
    static func condensedMedium(_ size: CGFloat) -> Font {
        .custom("BarlowCondensed-Medium", size: size)
    }
    static func stat(_ size: CGFloat) -> Font {
        .custom("IBMPlexMono-SemiBold", size: size)
    }
    static func mono(_ size: CGFloat) -> Font {
        .custom("IBMPlexMono-Medium", size: size)
    }
    static func body(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

// MARK: - Motion

/// Staggered page-load reveal: cards rise and fade in, one after another.
struct Reveal: ViewModifier {
    var order: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                guard !shown else { return }
                if reduceMotion {
                    shown = true
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.9)
                        .delay(Double(order) * 0.035)) { shown = true }
                }
            }
    }
}

/// Hover lift for cards: hairline brightens, card rises a touch.
/// Soft shadow on hover. Deliberately no scaleEffect: scaling a card forces
/// the charts inside to re-rasterize every frame, which reads as lag.
struct HoverLift: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(hovering ? 0.3 : 0), radius: 12, y: 5)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// Press feedback for tappable cards — a quick, cheap scale-down so a click
/// reads as a physical push rather than an inert label.
struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    func reveal(_ order: Int) -> some View { modifier(Reveal(order: order)) }
    func hoverLift() -> some View { modifier(HoverLift()) }
}

// MARK: - Carbide scroll indicator

/// Replaces the system scrollbar with a thin steel capsule that matches the
/// rest of the UI and fades out after scrolling stops, instead of sitting on
/// screen as a permanent light-grey system control.
private struct ScrollMetrics: Equatable {
    var frac: CGFloat
    var thumbFraction: CGFloat

    init(_ geo: ScrollGeometry, axis: Axis.Set) {
        let visible = axis == .vertical ? geo.containerSize.height : geo.containerSize.width
        let total = max(axis == .vertical ? geo.contentSize.height : geo.contentSize.width, visible)
        thumbFraction = total > 0 ? min(1, visible / total) : 1
        let maxOffset = max(0, total - visible)
        let offset = axis == .vertical ? geo.contentOffset.y : geo.contentOffset.x
        frac = maxOffset > 0 ? min(1, max(0, offset / maxOffset)) : 0
    }
}

/// Belt-and-suspenders alongside `.scrollIndicators(.hidden)`: on this OS,
/// SwiftUI's ScrollView already reports `hasVerticalScroller == false`, so
/// the persistent bar some users see isn't a native NSScroller at all — it's
/// macOS's system-wide "Show scroll bars: Always" behavior (the default
/// whenever a physical mouse is connected), which is an accessibility
/// preference apps can't override. This still zeroes the AppKit properties
/// in case a future OS version routes through them.
private struct HideNativeScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { configure(v) }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { configure(nsView) }
    }
    private func configure(_ view: NSView) {
        guard let scrollView = view.enclosingScrollView else { return }
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
    }
}

/// Drop-in replacement for `ScrollView` — same role, but with the native
/// NSScroller actually disabled (not just hinted away) and a thin Carbide
/// capsule drawn in its place. `HideNativeScroller` has to live *inside*
/// the scrolled content for `enclosingScrollView` to find the real
/// NSScrollView; attaching it to the outside of a plain `ScrollView` as a
/// background/overlay makes it a sibling instead of a descendant, so the
/// lookup silently finds nothing — which was the original bug.
struct CarbideScrollView<Content: View>: View {
    var axis: Axis.Set = .vertical
    @ViewBuilder var content: Content

    @State private var metrics = ScrollMetrics.zero
    @State private var visible = false
    @State private var hideTask: DispatchWorkItem?

    var body: some View {
        ScrollView(axis) {
            content.background(HideNativeScroller())
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: ScrollMetricsBox.self) { ScrollMetricsBox(ScrollMetrics($0, axis: axis)) } action: { _, new in
            metrics = new.value
            visible = true
            hideTask?.cancel()
            let task = DispatchWorkItem { withAnimation(.easeOut(duration: 0.3)) { visible = false } }
            hideTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: task)
        }
        .overlay(alignment: axis == .vertical ? .trailing : .bottom) {
            GeometryReader { g in
                let trackLength = axis == .vertical ? g.size.height : g.size.width
                let thumbLength = max(28, trackLength * metrics.thumbFraction)
                let offset = (trackLength - thumbLength) * metrics.frac
                Capsule()
                    .fill(Theme.chalk.opacity(0.4))
                    .frame(width: axis == .vertical ? 3 : thumbLength,
                           height: axis == .vertical ? thumbLength : 3)
                    .offset(x: axis == .vertical ? 0 : offset,
                            y: axis == .vertical ? offset : 0)
            }
            .frame(width: axis == .vertical ? 3 : nil, height: axis == .horizontal ? 3 : nil)
            .padding(axis == .vertical ? .trailing : .bottom, 2)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(false)
        }
    }
}

private extension ScrollMetrics {
    static let zero = ScrollMetrics(frac: 0, thumbFraction: 1)
    init(frac: CGFloat, thumbFraction: CGFloat) {
        self.frac = frac
        self.thumbFraction = thumbFraction
    }
}

/// `ScrollGeometry` isn't Equatable, so `onScrollGeometryChange` needs the
/// already-Equatable metrics boxed for its `for:` type parameter.
private struct ScrollMetricsBox: Equatable {
    var value: ScrollMetrics
    init(_ value: ScrollMetrics) { self.value = value }
}

// MARK: - Carbide slider

/// A flat steel fader in place of the stock rounded-knob NSSlider — a thin
/// track, a white fill, and a small rectangular thumb that grows slightly
/// on drag, matching the instrument-panel look everywhere else.
struct CarbideSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 1

    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - 4)
            let frac = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let thumbX = 2 + w * frac

            ZStack(alignment: .leading) {
                Capsule().fill(Theme.chalk.opacity(0.14)).frame(height: 3)
                Capsule().fill(Theme.track).frame(width: max(3, thumbX), height: 3)
                Rectangle()
                    .fill(Theme.chalk)
                    .frame(width: 4, height: dragging ? 20 : 15)
                    .shadow(color: .black.opacity(dragging ? 0.35 : 0), radius: 3)
                    .offset(x: thumbX - 2)
                    .animation(.easeOut(duration: 0.12), value: dragging)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let t = min(1, max(0, (g.location.x - 2) / w))
                        let raw = range.lowerBound + Double(t) * (range.upperBound - range.lowerBound)
                        value = min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
                    }
                    .onEnded { _ in dragging = false }
            )
        }
        .frame(height: 20)
    }
}

/// Animated counting number for hero stats.
struct CountUpText: View, Animatable {
    var value: Double
    var decimals: Int = 1
    var font: Font
    var color: Color

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(String(format: "%.\(decimals)f", value))
            .font(font)
            .foregroundStyle(color)
    }
}

// MARK: - Shared components

/// Card with the track's lane-line top rule.
struct TrackCard<Content: View, Trailing: View>: View {
    var title: String? = nil
    var accessory: String? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing

    init(title: String? = nil, accessory: String? = nil,
         @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.accessory = accessory
        self.content = content()
        self.trailing = trailing()
    }

    init(title: String? = nil, accessory: String? = nil,
         @ViewBuilder content: () -> Content) where Trailing == EmptyView {
        self.title = title
        self.accessory = accessory
        self.content = content()
        self.trailing = EmptyView()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title.uppercased())
                        .font(Theme.condensed(15))
                        .tracking(2.4)
                        .foregroundStyle(Theme.chalkDim)
                    Spacer()
                    if let accessory {
                        Text(accessory)
                            .font(Theme.mono(10.5))
                            .foregroundStyle(Theme.chalkDim)
                    }
                    trailing
                }
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            content
        }
        .padding(16)
        .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .strokeBorder(Theme.chalk.opacity(0.11), lineWidth: 1)
        )
        .overlay(CornerBrackets())
    }
}

/// Mil-spec corner ticks — four short L brackets that read as machined
/// registration marks. The single detail that carries the rugged look, so
/// every card gets it via TrackCard rather than per-view decoration.
struct CornerBrackets: View {
    var length: CGFloat = 9
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height, l = length
            Path { p in
                p.move(to: .init(x: 0, y: l)); p.addLine(to: .init(x: 0, y: 0)); p.addLine(to: .init(x: l, y: 0))
                p.move(to: .init(x: w - l, y: 0)); p.addLine(to: .init(x: w, y: 0)); p.addLine(to: .init(x: w, y: l))
                p.move(to: .init(x: w, y: h - l)); p.addLine(to: .init(x: w, y: h)); p.addLine(to: .init(x: w - l, y: h))
                p.move(to: .init(x: l, y: h)); p.addLine(to: .init(x: 0, y: h)); p.addLine(to: .init(x: 0, y: h - l))
            }
            .stroke(Theme.chalk.opacity(0.35), lineWidth: 1.5)
        }
        .allowsHitTesting(false)
    }
}

/// Big number + small label, the scoreboard idiom.
struct StatBlock: View {
    var value: String
    var label: String
    var sub: String? = nil
    var color: Color = Theme.chalk
    var subColor: Color? = nil
    var size: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(Theme.stat(size))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label.uppercased())
                .font(Theme.condensed(12))
                .tracking(1.8)
                .foregroundStyle(Theme.chalkDim)
            if let sub {
                Text(sub)
                    .font(Theme.body(11))
                    .foregroundStyle(subColor?.opacity(0.9) ?? Theme.chalkDim.opacity(0.8))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Sport chip: RUN in track red, everything else neutral.
struct SportChip: View {
    var sport: String
    var body: some View {
        Text(sport.uppercased())
            .font(Theme.condensed(12))
            .tracking(1.5)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(isRun ? Theme.track.opacity(0.14) : Theme.lane,
                        in: RoundedRectangle(cornerRadius: 2))
            .foregroundStyle(isRun ? Theme.track : Theme.chalkDim)
    }
    private var isRun: Bool { sport.localizedCaseInsensitiveContains("run") }
}

extension View {
    /// Standard page scaffold: title row styled like a stamped panel label.
    /// Compact on purpose — the whole page has to fit a 14" MacBook Pro
    /// window with the menu bar showing.
    func pacerPage(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title.uppercased())
                    .font(Theme.display(28))
                    .foregroundStyle(Theme.chalk)
                    .tracking(2)
                Text("/ " + subtitle.uppercased())
                    .font(Theme.mono(10))
                    .tracking(1.5)
                    .foregroundStyle(Theme.chalkDim)
                    .lineLimit(1)
            }
            .reveal(0)
            self
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(20)
    }
}
