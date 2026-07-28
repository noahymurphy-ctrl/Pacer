import SwiftUI
import Charts
import UniformTypeIdentifiers

/// Everything that comes from Apple Health, via one markdown export dropped
/// in each morning (covering the day before). Parsing happens entirely in
/// Swift on this Mac — no network call, no AI model, nothing sent anywhere.
struct HealthView: View {
    @EnvironmentObject var store: Store
    @State private var dropActive = false
    @State private var showPicker = false
    @State private var selectedMetric: HealthMetricKind?

    var body: some View {
        // No page-level ScrollView: every section below is sized to fit one
        // screen (charts tightened, single row instead of a 2×2 grid).
        VStack(alignment: .leading, spacing: Theme.gap) {
            dropBar.reveal(1).fixedSize(horizontal: false, vertical: true)
            recoveryCard.reveal(1).fixedSize(horizontal: false, vertical: true)
            metricsRow.reveal(2).fixedSize(horizontal: false, vertical: true)
            chartsSection
        }
        .pacerPage(title: "Health", subtitle: "Drop this morning's export — parsed on-device, feeds recovery and your activities")
        // The whole page is a drop target, so a file dropped anywhere lands.
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            store.importHealthMarkdown(from: url)
            return true
        } isTargeted: { dropActive = $0 }
        .fileImporter(isPresented: $showPicker,
                      allowedContentTypes: [.text, .plainText, UTType(filenameExtension: "md") ?? .text]) { result in
            if case .success(let url) = result {
                let ok = url.startAccessingSecurityScopedResource()
                store.importHealthMarkdown(from: url)
                if ok { url.stopAccessingSecurityScopedResource() }
            }
        }
        .sheet(item: $selectedMetric) { kind in
            HealthMetricDetailView(kind: kind, samples: samples(for: kind))
        }
    }

    /// The full sample history backing a given metric — the detail sheet
    /// gets everything on record, not just the trimmed window shown inline.
    private func samples(for kind: HealthMetricKind) -> [HealthSample] {
        switch kind {
        case .cardioFitness: store.health.vo2Max
        case .restingHR: store.health.restingHeartRate
        case .sleep: store.health.nights
        case .hrv: store.health.hrv
        case .respiratory: store.health.respirations
        }
    }

    /// Wraps a card so tapping it opens the full breakdown for that metric,
    /// with a quick press-down animation for tactile feedback.
    private func tappable<Content: View>(_ kind: HealthMetricKind, @ViewBuilder content: () -> Content) -> some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selectedMetric = kind }
        } label: {
            content()
        }
        .buttonStyle(CardPressStyle())
    }

    // MARK: - Drop bar

    /// Compact, full-width strip instead of the old billboard box.
    private var dropBar: some View {
        HStack(spacing: Theme.gap) {
            Image(systemName: dropActive ? "tray.and.arrow.down.fill" : "heart.text.square")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(dropActive ? Theme.track : Theme.chalkDim)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(dropActive ? "Drop it anywhere on this page"
                                : "Drop this morning's Health export (.md)")
                    .font(Theme.body(13, weight: .medium))
                    .foregroundStyle(Theme.chalk)
                Text(statusLine)
                    .font(Theme.body(11))
                    .foregroundStyle(statusIsError ? Theme.track : Theme.chalkDim)
                    .lineLimit(2)
            }
            Spacer()
            if let last = store.health.lastImport {
                Text("last import \(last.formatted(.relative(presentation: .named)))")
                    .font(Theme.mono(10.5))
                    .foregroundStyle(Theme.chalkDim.opacity(0.8))
            }
            Button("Choose File…") { showPicker = true }
                .buttonStyle(.borderedProminent)
                .tint(Theme.track)
        }
        .padding(16)
        .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 2))
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(dropActive ? Theme.track : Theme.chalk.opacity(0.12),
                              style: StrokeStyle(lineWidth: dropActive ? 2 : 1, dash: dropActive ? [7, 5] : []))
        )
        .animation(.easeInOut(duration: 0.15), value: dropActive)
    }

    private var statusLine: String {
        if let msg = store.importMessage { return msg }
        return "Parsed on this Mac in milliseconds — no AI, no network, no usage credits."
    }

    private var statusIsError: Bool {
        guard let msg = store.importMessage else { return false }
        return !msg.hasPrefix("Imported") && !msg.hasPrefix("Reading")
    }

    // MARK: - Recovery

    /// The headline readout: what all this data adds up to, and where it goes.
    @ViewBuilder
    private var recoveryCard: some View {
        if let verdict = store.health.recoveryVerdict {
            TrackCard {
                HStack(spacing: Theme.gap) {
                    ZStack {
                        Circle()
                            .fill((verdict.good ? Theme.infield : Theme.track).opacity(0.15))
                            .frame(width: 44, height: 44)
                        Image(systemName: verdict.good ? "battery.100percent" : "battery.25percent")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(verdict.good ? Theme.infield : Theme.track)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("RECOVERY")
                                .font(Theme.condensed(13)).tracking(2.2)
                                .foregroundStyle(Theme.chalkDim)
                            Text(verdict.label)
                                .font(Theme.body(15, weight: .semibold))
                                .foregroundStyle(verdict.good ? Theme.infield : Theme.track)
                        }
                        Text(recoveryDetail)
                            .font(Theme.body(11.5))
                            .foregroundStyle(Theme.chalkDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
            }
        }
    }

    private var recoveryDetail: String {
        let basis = store.health.hrv.count >= 2
            ? "Read from your HRV against its own recent baseline, with sleep as backup."
            : "Read from last night's sleep (HRV takes over once a few readings accumulate)."
        return basis + " This verdict feeds the Coach's Note and the Training Load card on the dashboard, and imported workouts carry their heart rate into Activities."
    }

    // MARK: - Current metrics

    private var metricsRow: some View {
        HStack(spacing: Theme.gap) {
            tappable(.cardioFitness) {
                metricCard(kind: .cardioFitness, sample: store.health.latestVO2Max, note: vo2Note)
            }
            tappable(.restingHR) {
                metricCard(kind: .restingHR, sample: store.health.latestRestingHR,
                           note: store.health.latestRestingHR.map { $0.value < 60 ? "Athlete territory" : "Healthy range" })
            }
            tappable(.sleep) {
                metricCard(kind: .sleep, sample: store.health.latestSleep, note: sleepNote)
            }
            tappable(.hrv) {
                metricCard(kind: .hrv, sample: store.health.latestHRV,
                           note: store.health.hrv.count >= 2 ? store.health.recoveryVerdict?.label : nil)
            }
            tappable(.respiratory) {
                metricCard(kind: .respiratory, sample: store.health.latestRespiratoryRate,
                           note: store.health.latestRespiratoryRate.map { HealthNorms.verdict(for: .respiratory, value: $0.value).label })
            }
        }
    }

    private var sleepNote: String? {
        guard let v = store.health.latestSleep?.value else { return nil }
        switch v {
        case ..<6.0: return "Short night — go easy"
        case ..<7.0: return "A little light"
        case ..<9.0: return "Good recovery window"
        default: return "Well rested"
        }
    }

    private var vo2Note: String? {
        guard let v = store.health.latestVO2Max?.value else { return nil }
        switch v {
        case ..<35: return "Building"
        case ..<45: return "Good"
        case ..<52: return "Excellent"
        default: return "Elite territory"
        }
    }

    private func metricCard(kind: HealthMetricKind, sample: HealthSample?, note: String?, decimals: Int = 1) -> some View {
        TrackCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    HStack(spacing: 5) {
                        Image(systemName: kind.icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(kind.color)
                        // Titles range from one word ("Sleep", "HRV") to three
                        // ("Resting Heart Rate") — without a shared height,
                        // the wrapped titles push their card's value row down
                        // relative to the others in the same row.
                        Text(kind.title.uppercased()).font(Theme.condensed(12.5)).tracking(1.4).foregroundStyle(Theme.chalkDim)
                            .lineLimit(2, reservesSpace: true)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.chalkDim.opacity(0.5))
                }
                if let sample {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(String(format: "%.\(decimals)f", sample.value))
                                .font(Theme.stat(26)).foregroundStyle(kind.color)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(kind.unit).font(Theme.condensed(11)).tracking(1)
                                .foregroundStyle(Theme.chalkDim)
                                // "ml/kg·min" is much longer than "bpm"/"ms"/
                                // "hours"/"brpm" — without a shrink allowance
                                // it forces this one card wider than its
                                // four siblings in the row.
                                .lineLimit(1).minimumScaleFactor(0.6).layoutPriority(-1)
                        }
                        Text(Fmt.shortDay.string(from: sample.date))
                            .font(Theme.body(10.5)).foregroundStyle(Theme.chalkDim)
                        // The note line always renders (blank if absent) so
                        // every card in the row is exactly the same height.
                        Text(note ?? " ").font(Theme.body(10.5, weight: .medium)).foregroundStyle(kind.color)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("—").font(Theme.stat(26)).foregroundStyle(Theme.chalkDim.opacity(0.4))
                        Text("waiting for a drop")
                            .font(Theme.body(10.5)).foregroundStyle(Theme.chalkDim.opacity(0.7))
                        Text(" ").font(Theme.body(10.5, weight: .medium))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Health graphs

    @ViewBuilder
    private var chartsSection: some View {
        if store.health.vo2Max.isEmpty && store.health.restingHeartRate.isEmpty
            && store.health.nights.isEmpty && store.health.hrv.isEmpty {
            TrackCard {
                Text("Drop your first export above to start building cardio fitness, resting heart rate, sleep, HRV, and respiratory rate trends here.")
                    .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            }
            .reveal(3)
        } else {
            // Sleep gets the hero slot; the rest share a single row beneath
            // it, so the whole section fits one screen instead of 2×2 rows.
            if !store.health.nights.isEmpty {
                tappable(.sleep) {
                    SleepChart(nights: Array(store.health.nights)).hoverLift()
                }
                .reveal(3)
            }
            HStack(alignment: .top, spacing: Theme.gap) {
                ForEach(availableMetricCharts, id: \.id) { entry in
                    tappable(entry.kind) {
                        entry.chart.frame(maxWidth: .infinity).hoverLift()
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .reveal(4)
        }
    }

    private var availableMetricCharts: [(id: String, kind: HealthMetricKind, chart: HealthMetricChart)] {
        var out: [(String, HealthMetricKind, HealthMetricChart)] = []
        if !store.health.hrv.isEmpty {
            out.append(("hrv", .hrv, HealthMetricChart(title: "HRV", samples: Array(store.health.hrv.suffix(60)), color: HealthMetricKind.hrv.color, unit: "ms")))
        }
        if !store.health.restingHeartRate.isEmpty {
            out.append(("rhr", .restingHR, HealthMetricChart(title: "Resting HR", samples: Array(store.health.restingHeartRate.suffix(60)), color: HealthMetricKind.restingHR.color, unit: "bpm")))
        }
        if !store.health.vo2Max.isEmpty {
            out.append(("vo2", .cardioFitness, HealthMetricChart(title: "Cardio Fitness", samples: Array(store.health.vo2Max.suffix(60)), color: HealthMetricKind.cardioFitness.color, unit: "ml/kg·min")))
        }
        if !store.health.respirations.isEmpty {
            out.append(("resp", .respiratory, HealthMetricChart(title: "Respiratory", samples: Array(store.health.respirations.suffix(60)), color: HealthMetricKind.respiratory.color, unit: "brpm")))
        }
        return out
    }

}

/// Full-width sleep bar chart — standalone so hover only re-renders this
/// card, never the whole Health page.
private struct SleepChart: View {
    var nights: [HealthSample]
    var chartHeight: CGFloat = 170
    @State private var hover: HealthSample?

    var body: some View {
        let data = nights.sorted { $0.date < $1.date }.suffix(30)
        let avg = data.map(\.value).reduce(0, +) / Double(max(1, data.count))
        let cal = Calendar.current
        // Pin the axis to a real 30-night window so one night renders as one
        // narrow bar in its day slot, not a monolith filling the plot.
        let domainEnd = cal.startOfDay(for: Date()).addingTimeInterval(43200)
        let domainStart = cal.date(byAdding: .day, value: -30, to: domainEnd)!
        TrackCard(title: "Sleep", accessory: String(format: "last 30 nights · avg %.1f h", avg)) {
            Chart(Array(data), id: \.date) { night in
                BarMark(x: .value("Night", night.date, unit: .day),
                        y: .value("Hours", night.value),
                        width: .ratio(0.55))
                    .foregroundStyle(hover?.date == night.date
                                     ? AnyShapeStyle(Theme.chalk)
                                     : AnyShapeStyle(LinearGradient(colors: [Theme.chalkDim.opacity(0.7), Theme.chalkDim.opacity(0.35)],
                                                                    startPoint: .top, endPoint: .bottom)))
                    .cornerRadius(3)
                RuleMark(y: .value("Target", 8))
                    .foregroundStyle(Theme.infield.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .annotation(position: .topLeading, alignment: .leading) {
                        Text("8H TARGET")
                            .font(Theme.condensed(10)).tracking(1.5)
                            .foregroundStyle(Theme.infield.opacity(0.7))
                    }
                if let h = hover, h.date == night.date {
                    RuleMark(x: .value("Night", night.date, unit: .day))
                        .foregroundStyle(Theme.chalk.opacity(0.12))
                }
            }
            .chartXScale(domain: domainStart...domainEnd)
            .chartYAxis { AxisMarks { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel().foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .chartXAxis { AxisMarks(preset: .aligned, values: .stride(by: .day, count: 5)) { AxisValueLabel(format: .dateTime.day().month()).foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .frame(height: max(100, chartHeight))
            .animation(nil, value: hover)
            .chartOverlay { proxy in
                HoverOverlay(proxy: proxy, onMove: { (date: Date) in
                    // Each bar's band spans the full day it represents, not
                    // a point — match by containment first so the right
                    // half of a bar doesn't read as the following night.
                    let nearest = data.first(where: { date >= $0.date && date < $0.date.addingTimeInterval(86400) })
                        ?? data.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) })
                    if hover?.date != nearest?.date { hover = nearest }
                }, onEnd: { hover = nil }) {
                    if let h = hover {
                        Text(String(format: "%.1f h · %@", h.value, Fmt.shortDay.string(from: h.date)))
                            .font(Theme.mono(10.5))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.lane, in: RoundedRectangle(cornerRadius: 5))
                            .foregroundStyle(Theme.chalk)
                    }
                }
            }
        }
    }
}

/// A line+area chart with its own hover state — kept as a standalone view
/// (rather than a shared helper function) so instances side by side never
/// fight over the same @State and swap tooltips.
struct HealthMetricChart: View {
    var title: String
    var samples: [HealthSample]
    var color: Color
    var unit: String
    var chartHeight: CGFloat = 150
    @State private var hover: HealthSample?

    var body: some View {
        let data = samples.sorted { $0.date < $1.date }
        TrackCard(title: title, accessory: data.last.map { String(format: "%.1f %@", $0.value, unit) }) {
            Chart(data, id: \.date) { s in
                LineMark(x: .value("Date", s.date), y: .value(unit, s.value))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                AreaMark(x: .value("Date", s.date), y: .value(unit, s.value))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom))
                PointMark(x: .value("Date", s.date), y: .value(unit, s.value))
                    .symbolSize(hover?.date == s.date ? 70 : 18)
                    .foregroundStyle(hover?.date == s.date ? Theme.chalk : color.opacity(0.8))
                if let h = hover, h.date == s.date {
                    RuleMark(x: .value("Date", s.date))
                        .foregroundStyle(Theme.chalk.opacity(0.12))
                }
            }
            .chartYScale(domain: .automatic(includesZero: false), type: nil)
            .chartYAxis { AxisMarks { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel().foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .chartXAxis { AxisMarks(preset: .aligned) { AxisValueLabel(format: .dateTime.day().month()).foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
            .frame(height: max(100, chartHeight))
            .animation(nil, value: hover)
            .chartOverlay { proxy in
                HoverOverlay(proxy: proxy, onMove: { (date: Date) in
                    let nearest = data.min(by: {
                        abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                    })
                    if hover?.date != nearest?.date { hover = nearest }
                }, onEnd: { hover = nil }) {
                    if let h = hover {
                        Text(String(format: "%.1f · %@", h.value, Fmt.shortDay.string(from: h.date)))
                            .font(Theme.mono(10.5))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.lane, in: RoundedRectangle(cornerRadius: 5))
                            .foregroundStyle(Theme.chalk)
                    }
                }
            }
        }
    }
}
