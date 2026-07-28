import SwiftUI
import Charts

/// The clubhouse record board: career totals, this year against last, the
/// twelve-month arc, and every personal record with its story.
///
/// Page contents, top to bottom:
///  - Career: 5 lifetime stat blocks (run miles, ride miles, hours moving,
///    feet climbed, calories)
///  - Year vs year: mileage comparison to the same date last year +
///    season-pace sentence
///  - Highlights: biggest day, week streak, longest time on feet
///  - Monthly Mileage: 12-month bar chart with hover tooltip
///  - Record Board: list of personal records (longest run, fastest pace,
///    fastest mile, biggest week, most climbing, ...)
///
/// Year-vs-year and Highlights are each their own full-width card, stacked
/// vertically rather than side by side — putting them side by side meant
/// forcing two independently-sized cards to a matching height, which was a
/// persistent source of clipping bugs. Full-width cards each size to their
/// own natural content; there's nothing to keep in sync.
struct RecordsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let a = store.analytics
        let career = a.career
        CarbideScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                careerCard(career).hoverLift().reveal(1).fixedSize(horizontal: false, vertical: true)
                yearComparisonCard(a).hoverLift().reveal(2).fixedSize(horizontal: false, vertical: true)
                highlightsCard(a).hoverLift().reveal(3).fixedSize(horizontal: false, vertical: true)
                MonthlyMileageChart(months: a.monthlySummaries(count: 12))
                    .hoverLift().reveal(3).frame(height: 190)
                recordBoard(a).hoverLift().reveal(4).frame(minHeight: 220)
            }
            .padding(.bottom, 20)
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

    /// Full-width on its own — no sibling card to keep height in sync with,
    /// so its size is just whatever this content naturally needs.
    private func yearComparisonCard(_ a: Analytics) -> some View {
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
        }
    }

    // MARK: - Highlights

    /// Also full-width on its own row, for the same reason.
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
            Text(value).font(Theme.stat(24)).foregroundStyle(Theme.gold)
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
            .frame(height: 150)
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
