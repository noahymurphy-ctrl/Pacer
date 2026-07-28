import SwiftUI
import Charts

/// Reports the tallest of several sibling views so unequal content (e.g. a
/// 2-line vs 3-line card) can still be given a shared, correct height
/// instead of a hand-picked number that only fits one specific data set.
private struct MaxHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private extension View {
    /// Reports this view's current rendered height up via `MaxHeightKey`,
    /// without affecting layout itself.
    func measuringHeight() -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(key: MaxHeightKey.self, value: geo.size.height)
            }
        )
    }
}

/// The clubhouse record board: career totals, this year against last, the
/// twelve-month arc, and every personal record with its story.
struct RecordsView: View {
    @EnvironmentObject var store: Store
    @State private var yearHighlightsHeight: CGFloat = 0

    var body: some View {
        let a = store.analytics
        let career = a.career
        CarbideScrollView {
            VStack(alignment: .leading, spacing: Theme.gap * 1.6) {
                careerCard(career).hoverLift().reveal(1).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: Theme.gap) {
                    yearCard(a).hoverLift().reveal(2)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .fixedSize(horizontal: false, vertical: true)
                        .measuringHeight()
                        .frame(height: yearHighlightsHeight > 0 ? yearHighlightsHeight : nil, alignment: .topLeading)
                    highlightsCard(a).hoverLift().reveal(2)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .fixedSize(horizontal: false, vertical: true)
                        .measuringHeight()
                        .frame(height: yearHighlightsHeight > 0 ? yearHighlightsHeight : nil, alignment: .topLeading)
                }
                .onPreferenceChange(MaxHeightKey.self) { yearHighlightsHeight = $0 }
                MonthlyMileageChart(months: a.monthlySummaries(count: 12))
                    .hoverLift().reveal(3).frame(height: 172)
                recordBoard(a).hoverLift().reveal(4).frame(minHeight: 200)
            }
        }
        .pacerPage(title: "Records", subtitle: "The whole story, and the marks that stand")
    }

    // MARK: - Career totals

    private func careerCard(_ c: Analytics.CareerStats) -> some View {
        TrackCard(title: "Career", accessory: c.firstActivity.map { "since \(Fmt.shortDay.string(from: $0))" }) {
            HStack(spacing: 0) {
                StatBlock(value: Fmt.miles(c.runMiles, decimals: 0), label: "Run Miles",
                          sub: "\(c.runCount) runs", color: Theme.track, size: 30)
                StatBlock(value: Fmt.miles(c.rideMiles, decimals: 0), label: "Ride Miles",
                          sub: "\(c.rideCount) rides", size: 30)
                StatBlock(value: hours(c.runSeconds + c.rideSeconds), label: "Hours Moving", size: 30)
                StatBlock(value: "\(c.elevationFeet)", label: "Feet Climbed",
                          sub: everestNote(c.elevationFeet), size: 30)
                if c.calories > 0 {
                    StatBlock(value: "\(c.calories / 1000)k", label: "Calories", size: 30)
                }
            }
        }
    }

    private func hours(_ seconds: Int) -> String {
        String(format: "%.0f", Double(seconds) / 3600)
    }

    private func everestNote(_ feet: Int) -> String? {
        let everests = Double(feet) / 29032
        return everests >= 0.1 ? String(format: "%.1f× Everest", everests) : nil
    }

    // MARK: - Year vs year

    private func yearCard(_ a: Analytics) -> some View {
        let year = Calendar.current.component(.year, from: Date())
        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        let thisYear = a.runMiles(inYear: year)
        let lastYearSamePoint = a.runMiles(inYear: year - 1, throughDayOfYear: dayOfYear)
        let delta = thisYear - lastYearSamePoint
        return TrackCard(title: "\(year) vs \(year - 1)") {
            HStack(spacing: 0) {
                StatBlock(value: Fmt.miles(thisYear, decimals: 0), label: "\(year) mi",
                          color: Theme.track, size: 26)
                StatBlock(value: Fmt.miles(lastYearSamePoint, decimals: 0), label: "\(year - 1) by now", size: 26)
                StatBlock(value: String(format: "%+.0f", delta), label: "Difference",
                          color: delta >= 0 ? Theme.infield : Theme.gold, size: 26)
            }
            Text(delta >= 0
                 ? "Ahead of last year's pace through the same date."
                 : "Behind last year's pace through the same date — plenty of season left.")
                .font(Theme.body(11)).foregroundStyle(Theme.chalkDim)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Highlights

    private func highlightsCard(_ a: Analytics) -> some View {
        TrackCard(title: "Highlights") {
            VStack(spacing: 10) {
                if let big = a.biggestDay {
                    highlightRow(label: "Biggest day", value: "\(Fmt.miles(big.miles)) mi",
                                 sub: Fmt.shortDay.string(from: big.date))
                }
                highlightRow(label: "Week streak", value: "\(a.weekStreak) weeks",
                             sub: "with at least one run")
                if let longest = a.runs.max(by: { $0.movingTimeSeconds < $1.movingTimeSeconds }) {
                    highlightRow(label: "Longest time on feet", value: Fmt.duration(longest.movingTimeSeconds),
                                 sub: Fmt.shortDay.string(from: longest.startLocal))
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func highlightRow(label: String, value: String, sub: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(Theme.body(12, weight: .medium)).foregroundStyle(Theme.chalk)
                Text(sub).font(Theme.body(10)).foregroundStyle(Theme.chalkDim)
            }
            Spacer()
            Text(value).font(Theme.mono(13)).foregroundStyle(Theme.gold)
        }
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
                                Image(systemName: "rosette")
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
            .frame(height: 190)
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
