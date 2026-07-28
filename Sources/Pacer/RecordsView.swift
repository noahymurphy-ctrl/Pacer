import SwiftUI
import Charts

/// The clubhouse record board — career-in-progress framing for the current
/// season: how this year is going versus last year, the shape of the last
/// 12 months, the season's standout moments, and every personal record.
///
/// No page-level ScrollView on purpose: a `GeometryReader` splits the
/// available height into four proportional bands (stats / chart /
/// highlights / record board) so the whole page always fits one screen,
/// however tall or short the window is — the same technique Trends and PR
/// Wall already use, rather than a page-level scroll or hand-picked pixel
/// heights that only happen to fit one window size.
struct RecordsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let a = store.analytics
        GeometryReader { geo in
            let gaps = Theme.gap * 3
            let available = max(0, geo.size.height - gaps)
            let statsH = max(110, available * 0.19)
            let chartH = max(140, available * 0.33)
            let highlightsH = max(90, available * 0.16)
            let boardH = max(120, available - statsH - chartH - highlightsH)

            VStack(alignment: .leading, spacing: Theme.gap) {
                thisYearCard(a).hoverLift().reveal(1).frame(height: statsH)
                MonthlyMileageChart(months: a.monthlySummaries(count: 12))
                    .hoverLift().reveal(2).frame(height: chartH)
                highlightsCard(a).hoverLift().reveal(3).frame(height: highlightsH)
                recordBoard(a).hoverLift().reveal(4).frame(height: boardH)
            }
        }
        .pacerPage(title: "Records", subtitle: "This season, and the marks that stand")
    }

    // MARK: - This Year

    private func thisYearCard(_ a: Analytics) -> some View {
        let year = Calendar.current.component(.year, from: Date())
        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        let runsThisYear = a.runCount(inYear: year)
        let runsLastYear = a.runCount(inYear: year - 1, throughDayOfYear: dayOfYear)
        let milesThisYear = a.runMiles(inYear: year)
        let milesLastYear = a.runMiles(inYear: year - 1, throughDayOfYear: dayOfYear)
        let runDelta = runsThisYear - runsLastYear
        let mileDelta = milesThisYear - milesLastYear

        return TrackCard(title: "This Year", accessory: "vs same date, \(year - 1)") {
            HStack(spacing: 0) {
                StatBlock(value: "\(runsThisYear)", label: "Runs · \(year)", size: 26)
                StatBlock(value: "\(runsLastYear)", label: "Runs · \(year - 1) by now",
                          sub: String(format: "%+d", runDelta),
                          subColor: runDelta >= 0 ? Theme.infield : Theme.gold, size: 26)
                StatBlock(value: Fmt.miles(milesThisYear, decimals: 0), label: "Miles · \(year)",
                          color: Theme.track, size: 26)
                StatBlock(value: Fmt.miles(milesLastYear, decimals: 0), label: "Miles · \(year - 1) by now",
                          sub: String(format: "%+.0f mi", mileDelta),
                          subColor: mileDelta >= 0 ? Theme.infield : Theme.gold, size: 26)
            }
        }
    }

    // MARK: - Highlights

    private func highlightsCard(_ a: Analytics) -> some View {
        TrackCard(title: "Highlights") {
            HStack(spacing: 0) {
                if let big = a.biggestDay {
                    highlightBlock(label: "Biggest day", value: "\(Fmt.miles(big.miles)) mi",
                                    sub: Fmt.shortDay.string(from: big.date))
                }
                highlightBlock(label: "Week streak", value: "\(a.weekStreak) weeks",
                                sub: "with at least one run")
                if let longest = a.runs.max(by: { $0.movingTimeSeconds < $1.movingTimeSeconds }) {
                    highlightBlock(label: "Longest time on feet", value: Fmt.duration(longest.movingTimeSeconds),
                                    sub: Fmt.shortDay.string(from: longest.startLocal))
                }
            }
        }
    }

    private func highlightBlock(label: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Theme.stat(22)).foregroundStyle(Theme.gold)
            Text(label).font(Theme.body(12, weight: .medium)).foregroundStyle(Theme.chalk)
            Text(sub).font(Theme.body(10)).foregroundStyle(Theme.chalkDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Record board

    private func recordBoard(_ a: Analytics) -> some View {
        TrackCard(title: "Record Board") {
            let prs = a.personalRecords
            if prs.isEmpty {
                Text("Records appear once runs are synced.")
                    .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
            } else {
                CarbideScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(prs.enumerated()), id: \.element.id) { i, pr in
                            if i > 0 { Rectangle().fill(Theme.hairline).frame(height: 1) }
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: "star.square.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.gold)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(pr.label)
                                        .font(Theme.body(13, weight: .medium)).foregroundStyle(Theme.chalk)
                                    Text("\(pr.activityName) · \(Fmt.shortDay.string(from: pr.date))")
                                        .font(Theme.body(10.5)).foregroundStyle(Theme.chalkDim)
                                }
                                Spacer()
                                Text(pr.value)
                                    .font(Theme.mono(15)).foregroundStyle(Theme.gold)
                            }
                            .padding(.vertical, 9)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Monthly mileage

private struct MonthlyMileageChart: View {
    var months: [Analytics.MonthSummary]
    @State private var hover: Analytics.MonthSummary?

    var body: some View {
        TrackCard(title: "Monthly Mileage", accessory: "last 12 months") {
            Chart(months) { m in
                BarMark(x: .value("Month", m.monthStart, unit: .month),
                        y: .value("Miles", m.runMiles))
                .foregroundStyle(barStyle(m))
                .cornerRadius(3)
                if let h = hover, h.monthStart == m.monthStart {
                    RuleMark(x: .value("Month", m.monthStart, unit: .month))
                        .foregroundStyle(Theme.chalk.opacity(0.12))
                }
            }
            .chartYAxis { AxisMarks { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel().foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .chartXAxis { AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month(.narrow)).foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .frame(maxHeight: .infinity)
            .animation(nil, value: hover)
            .chartOverlay { proxy in
                HoverOverlay(proxy: proxy, onMove: { (date: Date) in
                    // Each bar's band spans its whole calendar month, not a
                    // point — match by containment first so the right half
                    // of a bar doesn't read as the following month.
                    let nearest = months.first(where: { m in
                        guard let next = Calendar.current.date(byAdding: .month, value: 1, to: m.monthStart) else { return false }
                        return date >= m.monthStart && date < next
                    }) ?? months.min(by: { abs($0.monthStart.timeIntervalSince(date)) < abs($1.monthStart.timeIntervalSince(date)) })
                    if hover?.monthStart != nearest?.monthStart { hover = nearest }
                }, onEnd: { hover = nil }) {
                    if let h = hover {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(monthName(h.monthStart))
                                .font(Theme.condensed(10)).tracking(1).foregroundStyle(Theme.chalkDim)
                            Text("\(Fmt.miles(h.runMiles)) mi · \(h.runCount) runs")
                                .font(Theme.mono(10.5)).foregroundStyle(Theme.chalk)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Theme.lane, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.chalk.opacity(0.1)))
                    }
                }
            }
        }
    }

    private func barStyle(_ m: Analytics.MonthSummary) -> AnyShapeStyle {
        if hover?.monthStart == m.monthStart {
            return AnyShapeStyle(Theme.track.opacity(0.9))
        }
        return m.monthStart == months.last?.monthStart
            ? AnyShapeStyle(LinearGradient(colors: [Theme.track, Theme.trackDeep], startPoint: .top, endPoint: .bottom))
            : AnyShapeStyle(Theme.lane)
    }

    private func monthName(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"
        return f.string(from: d)
    }
}
