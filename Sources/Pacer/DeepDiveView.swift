import SwiftUI

/// Deep Dive — its own page: pick a day off the strip and every metric Pacer
/// has for it is cross-referenced on the spot. All analysis is on-device and
/// on-demand; nothing runs until a day is selected.
struct DeepDiveView: View {
    @EnvironmentObject var store: Store
    @State private var selectedDate = Calendar.current.startOfDay(for: Date())
    @State private var stripEnd = Calendar.current.startOfDay(for: Date())
    @State private var report: DailyReport?
    @State private var narrative: String?
    @State private var loading = false
    @State private var requestToken = 0
    @Namespace private var chipNS

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            dayStrip.reveal(1)

            if let report {
                CarbideScrollView {
                    VStack(alignment: .leading, spacing: Theme.gap * 1.6) {
                        headline(report).reveal(0)
                        findingsCard(report).reveal(1)
                        HStack(alignment: .top, spacing: Theme.gap) {
                            vitalsCard(report)
                            trainingCard(report)
                        }
                        .reveal(2)
                        ForEach(Array(report.activities.enumerated()), id: \.element.id) { i, act in
                            activityBlock(act).reveal(3 + i)
                        }
                        if let narrative {
                            narrativeCard(narrative).reveal(3 + report.activities.count)
                        }
                    }
                    .padding(.bottom, 20)
                }
                .id(report.date) // restart the stagger on every day change
                .transition(.opacity)
            } else {
                emptyState.transition(.opacity)
            }
        }
        .pacerPage(title: "Deep Dive", subtitle: "One day, every signal cross-referenced — on-device, only when you ask")
        .animation(.easeOut(duration: 0.25), value: report?.date)
        .onAppear { if report == nil { analyze() } }
    }

    // MARK: - Day strip

    /// Two weeks of days as selectable chips, with dots marking which days
    /// actually hold data — so picking a day is a glance, not a calendar hunt.
    private var dayStrip: some View {
        let days = stripDays
        return HStack(spacing: 6) {
            stripArrow("chevron.left") {
                stripEnd = Calendar.current.date(byAdding: .day, value: -14, to: stripEnd)!
            }

            ForEach(days, id: \.self) { day in
                dayChip(day)
            }

            stripArrow("chevron.right") {
                let next = Calendar.current.date(byAdding: .day, value: 14, to: stripEnd)!
                stripEnd = min(next, Calendar.current.startOfDay(for: Date()))
            }
            .disabled(Calendar.current.isDateInToday(stripEnd))
            .opacity(Calendar.current.isDateInToday(stripEnd) ? 0.3 : 1)

            Spacer(minLength: 8)

            Text(monthLabel(days))
                .font(Theme.mono(10)).tracking(2)
                .foregroundStyle(Theme.chalkDim)

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    stripEnd = Calendar.current.startOfDay(for: Date())
                    selectedDate = stripEnd
                }
                analyze()
            } label: {
                Text("TODAY")
                    .font(Theme.mono(10)).tracking(2)
                    .foregroundStyle(Theme.chalk)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Theme.lane, in: RoundedRectangle(cornerRadius: 2))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.chalk.opacity(0.12)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.chalk.opacity(0.11)))
        .overlay(CornerBrackets())
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: stripEnd)
    }

    private var stripDays: [Date] {
        let cal = Calendar.current
        return (0..<14).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: stripEnd) }
    }

    private func monthLabel(_ days: [Date]) -> String {
        guard let first = days.first, let last = days.last else { return "" }
        let f = DateFormatter(); f.dateFormat = "MMM"
        let a = f.string(from: first), b = f.string(from: last)
        return a == b ? a.uppercased() : "\(a)–\(b)".uppercased()
    }

    private func stripArrow(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.chalkDim)
                .frame(width: 24, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dayChip(_ day: Date) -> some View {
        let cal = Calendar.current
        let selected = cal.isDate(day, inSameDayAs: selectedDate)
        let hasRun = store.activities.contains { cal.isDate($0.startLocal, inSameDayAs: day) }
        let hasHealth = store.health.nights.contains { cal.isDate($0.date, inSameDayAs: day) }
            || store.health.hrv.contains { cal.isDate($0.date, inSameDayAs: day) }
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selectedDate = day }
            analyze()
        } label: {
            VStack(spacing: 3) {
                Text(Fmt.weekday.string(from: day).prefix(1).uppercased())
                    .font(Theme.mono(9))
                    .foregroundStyle(selected ? Theme.asphalt : Theme.chalkDim.opacity(0.8))
                Text("\(cal.component(.day, from: day))")
                    .font(Theme.stat(13))
                    .foregroundStyle(selected ? Theme.asphalt : Theme.chalk)
                HStack(spacing: 3) {
                    Circle().fill(selected ? Theme.asphalt : Theme.track).frame(width: 3.5, height: 3.5)
                        .opacity(hasRun ? 1 : 0)
                    Circle().fill(selected ? Theme.asphalt.opacity(0.6) : Theme.chalkDim).frame(width: 3.5, height: 3.5)
                        .opacity(hasHealth ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.track)
                        .matchedGeometryEffect(id: "chip", in: chipNS)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - States

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "magnifyingglass.circle")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.chalkDim.opacity(0.6))
            Text("Pick a day off the strip — dots mark days with data.")
                .font(Theme.body(13)).foregroundStyle(Theme.chalkDim)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Analysis

    private func analyze() {
        requestToken += 1
        let token = requestToken
        loading = true
        let day = selectedDate
        let built = DeepDive.build(day: day, activities: store.activities, health: store.health, analytics: store.analytics)
        withAnimation(.easeOut(duration: 0.25)) { report = built; narrative = nil }
        Task {
            let text = await CoachAI.deepDiveNarrative(built)
            guard token == requestToken else { return } // superseded by a newer day
            withAnimation(.easeOut(duration: 0.3)) {
                narrative = text
                loading = false
            }
        }
    }

    // MARK: - Headline

    private func headline(_ r: DailyReport) -> some View {
        HStack(spacing: 12) {
            Text(Fmt.day.string(from: r.date).uppercased())
                .font(Theme.display(20))
                .foregroundStyle(Theme.chalk)
                .tracking(1)
            if let verdict = r.recoveryVerdict {
                HStack(spacing: 6) {
                    Circle().fill(verdict.good ? Theme.infield : Theme.track).frame(width: 7, height: 7)
                    Text(verdict.label.uppercased())
                        .font(Theme.mono(10)).tracking(1.5)
                        .foregroundStyle(verdict.good ? Theme.infield : Theme.track)
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 2))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.chalk.opacity(0.1)))
            }
            if let t = r.hottestF {
                Text("\(Int(t))°F \(WeatherService.note(forF: t).uppercased())")
                    .font(Theme.mono(10)).tracking(1.5)
                    .foregroundStyle(Theme.chalkDim)
            }
            Spacer()
            if loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("coach reading the day…")
                        .font(Theme.mono(10)).foregroundStyle(Theme.chalkDim)
                }
            }
        }
    }

    // MARK: - Findings

    private func findingsCard(_ r: DailyReport) -> some View {
        TrackCard(title: "What The Day Says", accessory: "computed on-device") {
            if !r.hasAnyData {
                Text("Nothing on record for this day — no activities, sleep, HRV, or other health metrics. Rest days without a Health import look like this.")
                    .font(Theme.body(12.5)).foregroundStyle(Theme.chalkDim)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(DeepDive.findings(for: r).enumerated()), id: \.offset) { i, finding in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Group {
                                switch finding.good {
                                case .some(true):  Circle().fill(Theme.infield)
                                case .some(false): Circle().fill(Theme.track)
                                case .none:        Circle().strokeBorder(Theme.chalkDim, lineWidth: 1)
                                }
                            }
                            .frame(width: 7, height: 7)
                            .padding(.top, 1)
                            Text(finding.text)
                                .font(Theme.body(12.5))
                                .foregroundStyle(Theme.chalk)
                                .lineSpacing(2.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .reveal(i)
                    }
                }
            }
        }
    }

    // MARK: - Vitals & training

    private func vitalsCard(_ r: DailyReport) -> some View {
        TrackCard(title: "Vitals", accessory: "vs your 30-day normal") {
            HStack(spacing: 0) {
                if let v = r.sleepHours {
                    StatBlock(value: String(format: "%.1f", v), label: "Sleep · h",
                              sub: delta(v, vs: r.sleepAvg30, unit: "h"), size: 28)
                }
                if let v = r.hrvToday {
                    StatBlock(value: String(format: "%.0f", v), label: "HRV · ms",
                              sub: hrvSub(r), size: 28)
                }
                if let v = r.restingHR {
                    StatBlock(value: "\(Int(v))", label: "Resting HR",
                              sub: delta(v, vs: r.restingHRAvg30, unit: "bpm"), size: 28)
                }
                if let v = r.respiratoryRate {
                    StatBlock(value: String(format: "%.1f", v), label: "Resp · brpm",
                              sub: delta(v, vs: r.respAvg30, unit: ""), size: 28)
                }
                if r.sleepHours == nil && r.hrvToday == nil && r.restingHR == nil && r.respiratoryRate == nil {
                    Text("No health metrics for this day.")
                        .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity)
    }

    private func delta(_ v: Double, vs avg: Double?, unit: String) -> String? {
        guard let avg, avg != 0 else { return nil }
        let d = v - avg
        guard abs(d) >= 0.05 else { return "on your average" }
        return String(format: "%+.1f%@ vs usual", d, unit.isEmpty ? "" : " " + unit)
    }

    private func hrvSub(_ r: DailyReport) -> String? {
        guard let hrv = r.hrvToday, let base = r.hrvBaseline, base > 0 else { return nil }
        return String(format: "%+.0f%% vs baseline", (hrv - base) / base * 100)
    }

    private func trainingCard(_ r: DailyReport) -> some View {
        TrackCard(title: "Training Context", accessory: "as of this day") {
            HStack(spacing: 0) {
                StatBlock(value: String(format: "%.0f", r.totalLoad), label: "Day Load",
                          sub: r.activities.isEmpty ? "rest day" : "\(r.activities.count) session\(r.activities.count == 1 ? "" : "s")",
                          color: r.totalLoad > 0 ? Theme.track : Theme.chalkDim, size: 28)
                if let form = r.form {
                    StatBlock(value: String(format: "%+.0f", form), label: "Form",
                              sub: form < -20 ? "back off" : form < 10 ? "normal" : "fresh",
                              color: form >= -20 ? Theme.infield : Theme.track, size: 28)
                }
                if let acwr = r.acwr {
                    StatBlock(value: String(format: "%.2f×", acwr), label: "Ramp",
                              sub: acwr > 1.5 ? "injury risk" : acwr >= 0.8 ? "safe zone" : "under base",
                              color: acwr > 1.5 ? Theme.track : Theme.infield, size: 28)
                }
                if r.weekMilesToDate > 0 {
                    StatBlock(value: Fmt.miles(r.weekMilesToDate), label: "Week · mi",
                              sub: "through this day", size: 28)
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Per-activity breakdown

    /// The full record of one session: stat row, then splits and HR curve
    /// whenever the data exists — same components the Activities page uses.
    private func activityBlock(_ act: Activity) -> some View {
        TrackCard(title: act.name, accessory: Fmt.time.string(from: act.startLocal)) {
            HStack(spacing: 0) {
                StatBlock(value: Fmt.miles(act.distanceMiles), label: "Miles", size: 26)
                if act.isRun {
                    StatBlock(value: Fmt.pace(act.paceSecondsPerMile), label: "Pace /mi", size: 26)
                } else if let mph = act.averageSpeedMph {
                    StatBlock(value: String(format: "%.1f", mph), label: "MPH", size: 26)
                }
                StatBlock(value: Fmt.duration(act.movingTimeSeconds), label: "Time", size: 26)
                if act.elevationGainFeet > 0 {
                    StatBlock(value: "\(act.elevationGainFeet)", label: "Climb · ft", size: 26)
                }
                if act.calories > 0 {
                    StatBlock(value: "\(act.calories)", label: "Calories", size: 26)
                }
                if let hr = act.averageHeartRate {
                    StatBlock(value: "\(Int(hr))", label: "Avg HR",
                              sub: act.maxHeartRate.map { "max \(Int($0))" }, size: 26)
                }
                if let t = act.temperatureF {
                    StatBlock(value: "\(Int(t))°", label: "Weather",
                              sub: WeatherService.note(forF: t), size: 26)
                }
            }
            .padding(.vertical, 10)
            if !act.splits.isEmpty {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                CarbideScrollView(axis: .horizontal) { SplitsBars(splits: act.splits) }
                    .frame(height: 120)
            }
            if let hr = act.hrSeries, hr.count > 5 {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                HeartRateChart(series: hr, durationSeconds: act.movingTimeSeconds, chartHeight: 110)
            }
        }
    }

    // MARK: - AI narrative

    private func narrativeCard(_ text: String) -> some View {
        TrackCard(title: "Coach's Read", accessory: CoachAI.isModelAvailable ? "on-device AI" : nil) {
            Text(text)
                .font(Theme.body(13))
                .foregroundStyle(Theme.chalk)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
