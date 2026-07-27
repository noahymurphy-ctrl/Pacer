import SwiftUI
import Charts

struct TrendsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        // Everything below is computed ONCE per data change; the charts own
        // their hover state, so mouse movement never re-runs Analytics.
        let a = store.analytics
        // No ScrollView: the two rows split the available height evenly so
        // the charts fill the screen instead of leaving dead space below.
        GeometryReader { geo in
            // Same constant drives both the vertical gap between rows and
            // the horizontal gap between the row-2 charts, so the grid reads
            // as evenly spaced in both directions instead of the vertical
            // gap looking tighter or looser than the horizontal one.
            let boxGap: CGFloat = 16
            let rowHeight = (geo.size.height - boxGap) / 2
            VStack(alignment: .leading, spacing: boxGap) {
                WeeklyMileageChart(weeks: a.weeklySummaries(count: 16), goal: store.weeklyGoalMiles,
                                   chartHeight: rowHeight - 90)
                    .frame(height: rowHeight)
                    .hoverLift().reveal(1)
                HStack(alignment: .top, spacing: boxGap) {
                    RunPaceChart(points: a.paceTrend(), chartHeight: rowHeight - 116)
                        .frame(maxWidth: .infinity).hoverLift().reveal(2)
                    FitnessChart(series: a.fitnessSeries(days: 90), chartHeight: rowHeight - 116)
                        .frame(maxWidth: .infinity).hoverLift().reveal(3)
                }
                .frame(height: rowHeight)
            }
        }
        .pacerPage(title: "Trends", subtitle: "The long view of your training")
    }
}

// MARK: - Weekly mileage

private struct WeeklyMileageChart: View {
    var weeks: [Analytics.WeekSummary]
    var goal: Double
    var chartHeight: CGFloat = 190
    @State private var hover: Analytics.WeekSummary?

    var body: some View {
        TrackCard(title: "Weekly Mileage", accessory: "last 16 weeks") {
            Chart(weeks) { w in
                BarMark(x: .value("Week", w.weekStart, unit: .weekOfYear),
                        y: .value("Miles", w.runMiles))
                .foregroundStyle(barStyle(w))
                .cornerRadius(3)
                RuleMark(y: .value("Goal", goal))
                    .foregroundStyle(Theme.gold.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .annotation(position: .topTrailing, alignment: .trailing) {
                        Text("GOAL \(Int(goal))")
                            .font(Theme.condensed(10)).tracking(1.5)
                            .foregroundStyle(Theme.gold.opacity(0.8))
                    }
                if let h = hover, h.weekStart == w.weekStart {
                    RuleMark(x: .value("Week", w.weekStart, unit: .weekOfYear))
                        .foregroundStyle(Theme.chalk.opacity(0.15))
                }
            }
            .chartYAxis { AxisMarks { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel().foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .chartXAxis { AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month()).foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .environment(\.calendar, Theme.mondayCalendar)
            .frame(height: max(120, chartHeight))
            .animation(nil, value: hover)
            .chartOverlay { proxy in
                HoverOverlay(proxy: proxy, onMove: { (date: Date) in
                    // Each bar's band spans a full week starting at weekStart,
                    // not a point — match by containment first so the right
                    // half of a bar doesn't read as the following week.
                    let nearest = weeks.first(where: { date >= $0.weekStart && date < $0.weekStart.addingTimeInterval(7 * 86400) })
                        ?? weeks.min(by: { abs($0.weekStart.timeIntervalSince(date)) < abs($1.weekStart.timeIntervalSince(date)) })
                    if hover?.weekStart != nearest?.weekStart { hover = nearest }
                }, onEnd: { hover = nil }) {
                    if let h = hover { tip(h) }
                }
            }
        }
    }

    private func barStyle(_ w: Analytics.WeekSummary) -> AnyShapeStyle {
        if hover?.weekStart == w.weekStart {
            return AnyShapeStyle(Theme.track.opacity(0.9))
        }
        return w.weekStart == weeks.last?.weekStart
            ? AnyShapeStyle(LinearGradient(colors: [Theme.track, Theme.trackDeep], startPoint: .top, endPoint: .bottom))
            : AnyShapeStyle(Theme.trackDeep.opacity(0.42))
    }

    private func tip(_ w: Analytics.WeekSummary) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("wk of \(Fmt.shortDay.string(from: w.weekStart))")
                .font(Theme.condensed(10)).tracking(1).foregroundStyle(Theme.chalkDim)
            Text("\(Fmt.miles(w.runMiles)) mi · \(w.runCount) runs · \(Fmt.duration(w.seconds))")
                .font(Theme.mono(10.5)).foregroundStyle(Theme.chalk)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.lane, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.chalk.opacity(0.1)))
    }
}

// MARK: - Pace trend

private struct RunPaceChart: View {
    var points: [Analytics.PacePoint]
    var chartHeight: CGFloat = 170
    @State private var hover: Analytics.PacePoint?

    var body: some View {
        TrackCard(title: "Run Pace", accessory: "last 120 days") {
            if points.count < 2 {
                Text("Needs a few more runs.").font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                    .frame(height: max(120, chartHeight))
            } else {
                Chart(points) { p in
                    LineMark(x: .value("Date", p.date), y: .value("Pace", p.paceSecPerMile / 60))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Theme.chalk.opacity(0.2))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    PointMark(x: .value("Date", p.date), y: .value("Pace", p.paceSecPerMile / 60))
                        .symbolSize(hover?.id == p.id ? 90 : 20 + p.miles * 8)
                        .foregroundStyle(hover?.id == p.id ? Theme.chalk : Theme.track.opacity(0.75))
                    if hover?.id == p.id {
                        RuleMark(x: .value("Date", p.date))
                            .foregroundStyle(Theme.chalk.opacity(0.15))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false), type: nil)
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text("\(Int(v)):\(String(format: "%02.0f", v.truncatingRemainder(dividingBy: 1) * 60))")
                                    .foregroundStyle(Theme.chalkDim).font(Theme.mono(10))
                            }
                        }
                    }
                }
                .chartXAxis { AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month()).foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
                .frame(height: max(120, chartHeight))
                .animation(nil, value: hover)
                .chartOverlay { proxy in
                    HoverOverlay(proxy: proxy, onMove: { (date: Date) in
                        let nearest = points.min(by: {
                            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                        })
                        if hover?.id != nearest?.id { hover = nearest }
                    }, onEnd: { hover = nil }) {
                        if let h = hover { tip(h) }
                    }
                }
                Text("Lower is faster · dot size = distance")
                    .font(Theme.body(10)).foregroundStyle(Theme.chalkDim.opacity(0.7))
            }
        }
    }

    private func tip(_ p: Analytics.PacePoint) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Fmt.shortDay.string(from: p.date))
                .font(Theme.condensed(10)).tracking(1).foregroundStyle(Theme.chalkDim)
            Text("\(Fmt.pace(p.paceSecPerMile)) /mi · \(Fmt.miles(p.miles)) mi")
                .font(Theme.mono(10.5)).foregroundStyle(Theme.chalk)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.lane, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.chalk.opacity(0.1)))
    }
}

// MARK: - Fitness / fatigue

private struct FitnessChart: View {
    var series: [Analytics.FitnessPoint]
    var chartHeight: CGFloat = 170
    @State private var hover: Analytics.FitnessPoint?

    var body: some View {
        TrackCard(title: "Fitness & Fatigue", accessory: "last 90 days") {
            Chart(series) { p in
                AreaMark(x: .value("Date", p.date), y: .value("Fitness", p.fitness))
                    .foregroundStyle(LinearGradient(colors: [Theme.track.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Date", p.date), y: .value("Fitness", p.fitness),
                         series: .value("Metric", "Fitness"))
                    .foregroundStyle(Theme.track)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                LineMark(x: .value("Date", p.date), y: .value("Fatigue", p.fatigue),
                         series: .value("Metric", "Fatigue"))
                    .foregroundStyle(Theme.chalkDim)
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                if let h = hover, h.date == p.date {
                    RuleMark(x: .value("Date", p.date))
                        .foregroundStyle(Theme.chalk.opacity(0.15))
                    PointMark(x: .value("Date", p.date), y: .value("Fitness", p.fitness))
                        .foregroundStyle(Theme.chalk)
                }
            }
            .chartYAxis { AxisMarks { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel().foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .chartXAxis { AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month()).foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .frame(height: max(120, chartHeight))
            .animation(nil, value: hover)
            .chartOverlay { proxy in
                HoverOverlay(proxy: proxy, onMove: { (date: Date) in
                    let nearest = series.min(by: {
                        abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                    })
                    if hover?.date != nearest?.date { hover = nearest }
                }, onEnd: { hover = nil }) {
                    if let h = hover { tip(h) }
                }
            }
            HStack(spacing: 14) {
                legend(color: Theme.track, text: "Fitness — solid")
                legend(color: Theme.chalkDim, text: "Fatigue — dashed")
            }
        }
    }

    private func tip(_ p: Analytics.FitnessPoint) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Fmt.shortDay.string(from: p.date))
                .font(Theme.condensed(10)).tracking(1).foregroundStyle(Theme.chalkDim)
            Text(String(format: "fit %.0f · fat %.0f · form %+.0f", p.fitness, p.fatigue, p.form))
                .font(Theme.mono(10.5)).foregroundStyle(Theme.chalk)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.lane, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.chalk.opacity(0.1)))
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(Theme.body(10)).foregroundStyle(Theme.chalkDim)
        }
    }
}

// MARK: - Shared hover plumbing

/// Transparent overlay that reports the hovered X value (as a Date) back to
/// the chart, and renders the tooltip itself at a FIXED vertical position
/// with clamped horizontal position — rather than Swift Charts' built-in
/// `.annotation(position:)`, which auto-flips near the plot edges and was
/// causing the tooltip to visibly jump up/sideways while hovering.
struct HoverOverlay<TooltipContent: View>: View {
    var proxy: ChartProxy
    var onMove: (Date) -> Void
    var onEnd: () -> Void
    @ViewBuilder var tooltip: () -> TooltipContent

    @State private var hoverX: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            Rectangle().fill(.clear).contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard let plotFrame = proxy.plotFrame else { return }
                        let origin = geo[plotFrame].origin
                        hoverX = location.x
                        if let date: Date = proxy.value(atX: location.x - origin.x) {
                            onMove(date)
                        }
                    case .ended:
                        onEnd()
                    }
                }
                .overlay {
                    tooltip()
                        .fixedSize()
                        .position(x: min(max(hoverX, 48), max(48, geo.size.width - 48)), y: 14)
                }
        }
    }
}
