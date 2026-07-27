import SwiftUI

/// The signature element: the weekly mileage goal drawn as a 400m stadium
/// oval — two straights, two bends, four chalk lane lines. Each completed
/// lap lights up one lane in gold (outer → inner, like a real track filling
/// in), and the runner dot traces the current — possibly partial — lap on
/// whichever lane comes next.
struct OvalGauge: View {
    var miles: Double
    var goal: Double
    /// Miles you had at this same point last week — drawn as a faint ghost
    /// dot on the track, so the gauge doubles as a race against yourself.
    var ghostMiles: Double? = nil
    @State private var animated: Double = 0
    private static var hasIntroed = false

    private var progress: Double { goal > 0 ? miles / goal : 0 }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let rect = CGRect(origin: .zero, size: geo.size).insetBy(dx: 14, dy: 14)
                ZStack {
                    // Infield tint
                    StadiumShape().path(in: rect.insetBy(dx: 34, dy: 34))
                        .fill(Theme.infield.opacity(0.05))
                    // Lanes (outer → inner)
                    ForEach(0..<4) { lane in
                        StadiumShape()
                            .path(in: rect.insetBy(dx: CGFloat(lane) * 11, dy: CGFloat(lane) * 11))
                            .strokedPath(StrokeStyle(lineWidth: 1))
                            .fill(Theme.hairline)
                    }
                    // Start/finish line on the home straight
                    startLine(in: rect)
                    // One gold ring per completed lap, outer lane first —
                    // makes "how many times around" legible at a glance.
                    ForEach(0..<completedLanes, id: \.self) { lane in
                        StadiumShape()
                            .path(in: rect.insetBy(dx: CGFloat(lane) * 11, dy: CGFloat(lane) * 11))
                            .strokedPath(StrokeStyle(lineWidth: 5, lineCap: .round))
                            .fill(Theme.gold.opacity(0.85 - Double(lane) * 0.12))
                    }
                    // Current (possibly partial) lap, on the next lane in.
                    StadiumShape()
                        .path(in: currentLaneRect(in: rect))
                        .trimmedPath(from: 0, to: currentLapFraction)
                        .strokedPath(StrokeStyle(lineWidth: 5, lineCap: .round))
                        .fill(LinearGradient(colors: [Theme.trackDeep, Theme.track],
                                             startPoint: .leading, endPoint: .trailing))
                        .shadow(color: Theme.track.opacity(0.5), radius: 6)
                    // Last week's ghost, drawn under the live runner.
                    if ghostMiles != nil { ghostDot(in: rect) }
                    // Runner dot, on that same lane.
                    RunnerDotView(animated: animated, rect: rect)
                }
            }
            .aspectRatio(1.9, contentMode: .fit)
            .frame(maxHeight: 230)
            .frame(maxWidth: .infinity)

            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.miles(miles))
                        .font(Theme.stat(40))
                        .foregroundStyle(Theme.chalk)
                        .contentTransition(.numericText())
                    Text("/ \(Fmt.miles(goal, decimals: 0)) MI")
                        .font(Theme.condensed(16))
                        .tracking(1.5)
                        .foregroundStyle(Theme.chalkDim)
                    if lapsCompleted >= 1 {
                        Text("· LAP \(lapsCompleted + 1)")
                            .font(Theme.condensed(14))
                            .tracking(1.5)
                            .foregroundStyle(Theme.gold)
                    }
                }
                Text(caption.uppercased())
                    .font(Theme.condensed(12))
                    .tracking(2)
                    .foregroundStyle(progress >= 1 ? Theme.gold : Theme.chalkDim)
                if let ghostCaption {
                    Text(ghostCaption.uppercased())
                        .font(Theme.condensed(11))
                        .tracking(1.8)
                        .foregroundStyle(Theme.chalkDim.opacity(0.8))
                }
            }
        }
        .onAppear {
            // Only trace the intro animation the first time the gauge shows
            // up in this session — switching tabs away and back recreates
            // this view, and replaying the lap trace every time reads as a
            // glitch rather than a fresh entrance.
            guard !OvalGauge.hasIntroed else {
                animated = progress
                return
            }
            OvalGauge.hasIntroed = true
            // Duration scales with lap count so multiple laps are visibly
            // traced around the track rather than blurring past in <1s.
            let laps = max(1, Int(progress.rounded(.up)))
            withAnimation(.easeOut(duration: min(4.0, 1.2 + Double(laps) * 0.6))) { animated = progress }
        }
        .onChange(of: progress) { old, new in
            let laps = max(1, Int((new - old).rounded(.up)))
            withAnimation(.easeOut(duration: min(3.0, 0.6 + Double(laps) * 0.5))) { animated = new }
        }
    }

    /// Whole laps completed (0 while still on the first lap).
    private var lapsCompleted: Int {
        guard animated > 0 else { return 0 }
        let whole = Int(animated)
        // Exactly on a lap boundary (e.g. animated == 2.0) counts as 2 completed.
        return animated.truncatingRemainder(dividingBy: 1) == 0 ? whole : whole
    }

    /// How many of the four visible lanes to light up gold for completed laps.
    private var completedLanes: Int { min(4, lapsCompleted) }

    /// Which lane rect the current (in-progress) lap draws on.
    private func currentLaneRect(in rect: CGRect) -> CGRect {
        let lane = min(3, lapsCompleted)
        return rect.insetBy(dx: CGFloat(lane) * 11, dy: CGFloat(lane) * 11)
    }

    /// Fraction of the current lap: exactly 1.0 lands on a full bright lap.
    private var currentLapFraction: Double {
        guard animated > 0 else { return 0 }
        let r = animated.truncatingRemainder(dividingBy: 1)
        return r == 0 ? 1 : r
    }

    private var caption: String {
        if progress >= 1 {
            let over = miles - goal
            return over > 0.2 ? "Goal met · +\(Fmt.miles(over)) mi bonus" : "Goal met"
        }
        return "\(Fmt.miles(max(0, goal - miles))) mi to go this week"
    }

    private var ghostCaption: String? {
        guard let ghostMiles else { return nil }
        let delta = miles - ghostMiles
        if abs(delta) < 0.1 { return "Even with last week's pace" }
        return delta > 0 ? "▲ \(Fmt.miles(delta)) mi ahead of last week"
                         : "▼ \(Fmt.miles(-delta)) mi behind last week"
    }

    /// Where you were at this moment last week — steel, small, no glow.
    @ViewBuilder
    private func ghostDot(in rect: CGRect) -> some View {
        if let ghostMiles, goal > 0 {
            let gp = ghostMiles / goal
            let lane = min(3, Int(gp))
            let t = gp.truncatingRemainder(dividingBy: 1)
            let laneRect = rect.insetBy(dx: CGFloat(lane) * 11, dy: CGFloat(lane) * 11)
            let p = StadiumShape.point(at: gp > 0 && t == 0 ? 1 : t, in: laneRect)
            Circle()
                .fill(Theme.trackDeep.opacity(0.9))
                .frame(width: 7, height: 7)
                .position(p)
                .help(String(format: "Last week you had %.1f mi by this point", ghostMiles))
        }
    }

    private func startLine(in rect: CGRect) -> some View {
        // The path starts at the middle of the bottom straight.
        Rectangle()
            .fill(Theme.chalk.opacity(0.5))
            .frame(width: 2, height: 14)
            .position(x: rect.midX, y: rect.maxY - 5)
    }

}

/// The runner dot, split out as its own `Animatable` view so SwiftUI
/// recomputes `StadiumShape.point(at:)` at every interpolated animation
/// frame instead of linearly interpolating the dot's raw (x, y) position
/// (which would cut a straight line across the infield instead of tracing
/// the oval — the bug this view exists to avoid).
private struct RunnerDotView: View, Animatable {
    var animated: Double
    var rect: CGRect

    var animatableData: Double {
        get { animated }
        set { animated = newValue }
    }

    var body: some View {
        ZStack {
            Circle().fill(Theme.track.opacity(0.35)).frame(width: 18, height: 18)
            Circle().fill(Theme.chalk).frame(width: 9, height: 9)
        }
        .position(point)
        .shadow(color: Theme.track, radius: 5)
    }

    private var lapsCompleted: Int {
        guard animated > 0 else { return 0 }
        return Int(animated)
    }

    private var laneRect: CGRect {
        let lane = min(3, lapsCompleted)
        return rect.insetBy(dx: CGFloat(lane) * 11, dy: CGFloat(lane) * 11)
    }

    private var point: CGPoint {
        let t = animated.truncatingRemainder(dividingBy: 1)
        let effectiveT = (animated > 0 && t == 0) ? 1.0 : t
        return StadiumShape.point(at: effectiveT, in: laneRect)
    }
}

/// A stadium (two straights + two semicircular bends), drawn clockwise
/// from the middle of the bottom straight — the start/finish line.
struct StadiumShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r = rect.height / 2
        let leftC = CGPoint(x: rect.minX + r, y: rect.midY)
        let rightC = CGPoint(x: rect.maxX - r, y: rect.midY)
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        // Bottom straight, running left (counter-clockwise like a real track? —
        // tracks run counter-clockwise, so we go left first).
        p.addLine(to: CGPoint(x: leftC.x, y: rect.maxY))
        p.addArc(center: leftC, radius: r, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: rightC.x, y: rect.minY))
        p.addArc(center: rightC, radius: r, startAngle: .degrees(270), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }

    /// Point at parameter t ∈ [0,1] along the same path (for the runner dot).
    static func point(at t: Double, in rect: CGRect) -> CGPoint {
        let r = Double(rect.height / 2)
        let straight = Double(rect.width) - 2 * r
        let arc = Double.pi * r
        let total = 2 * straight + 2 * arc
        var d = max(0, min(1, t)) * total

        // Segment 1: bottom straight, midX → left
        let firstLeg = straight / 2
        if d <= firstLeg { return CGPoint(x: rect.midX - d, y: rect.maxY) }
        d -= firstLeg
        // Segment 2: left bend, 90° → 270°
        if d <= arc {
            let angle = Double.pi / 2 + (d / arc) * Double.pi
            return CGPoint(x: rect.minX + r + cos(angle) * r, y: rect.midY + sin(angle) * r)
        }
        d -= arc
        // Segment 3: top straight, left → right
        if d <= straight { return CGPoint(x: rect.minX + r + d, y: rect.minY) }
        d -= straight
        // Segment 4: right bend, 270° → 90°
        if d <= arc {
            let angle = -Double.pi / 2 + (d / arc) * Double.pi
            return CGPoint(x: rect.maxX - r + cos(angle) * r, y: rect.midY + sin(angle) * r)
        }
        d -= arc
        // Segment 5: bottom straight, right → midX
        return CGPoint(x: rect.maxX - r - d, y: rect.maxY)
    }
}
