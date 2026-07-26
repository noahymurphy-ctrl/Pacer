import SwiftUI
import Charts

/// Identifies one of the five Health metric modules — shared by the compact
/// card, the trend chart, and the expanded breakdown, so all three agree on
/// title, color, and unit in one place instead of drifting apart.
enum HealthMetricKind: String, Identifiable {
    case cardioFitness, restingHR, sleep, hrv, respiratory
    var id: String { rawValue }

    var title: String {
        switch self {
        case .cardioFitness: "Cardio Fitness"
        case .restingHR: "Resting Heart Rate"
        case .sleep: "Sleep"
        case .hrv: "HRV"
        case .respiratory: "Respiratory Rate"
        }
    }
    var unit: String {
        switch self {
        case .cardioFitness: "ml/kg·min"
        case .restingHR: "bpm"
        case .sleep: "hours"
        case .hrv: "ms"
        case .respiratory: "brpm"
        }
    }
    var icon: String {
        switch self {
        case .cardioFitness: "lungs.fill"
        case .restingHR: "heart.fill"
        case .sleep: "moon.zzz.fill"
        case .hrv: "waveform.path.ecg"
        case .respiratory: "wind"
        }
    }
    /// One accent for all five modules — under Carbide, per-metric hues made
    /// respiratory read dimmer than its siblings and the row looked mismatched.
    var color: Color { Theme.track }
    var blurb: String {
        switch self {
        case .cardioFitness: "VO₂ max — the ceiling on how much oxygen your body can put to work. The best single predictor of endurance capacity, and it rises with consistent aerobic training."
        case .restingHR: "Beats per minute at rest. Trends down as your heart gets more efficient per beat — a falling resting rate over months is one of the clearest signs of improving fitness."
        case .sleep: "Hours logged per night. Recovery — muscle repair, HRV rebound, next-day performance — happens overnight, not during the workout itself."
        case .hrv: "Heart rate variability — the swing in time between heartbeats. Higher generally means your nervous system is recovered and ready for load; a dip below your own baseline is the earliest warning sign."
        case .respiratory: "Breaths per minute at rest. Usually the quietest metric, which is exactly why a sustained shift is worth noticing — it can move before other signs of illness or overtraining show up."
        }
    }
}

/// General adult reference bands — not personalized to age or sex, since
/// Pacer doesn't collect either. Framed as "typical adult range," not a
/// medical judgment.
enum HealthNorms {
    struct Zone: Identifiable {
        var label: String
        var range: ClosedRange<Double>
        var color: Color
        var id: String { label }
    }

    static func domain(for kind: HealthMetricKind) -> ClosedRange<Double> {
        switch kind {
        case .cardioFitness: return 20...60
        case .restingHR: return 45...100
        case .sleep: return 4...10
        case .hrv: return 10...100
        case .respiratory: return 8...24
        }
    }

    static func zones(for kind: HealthMetricKind) -> [Zone] {
        switch kind {
        case .cardioFitness:
            return [
                Zone(label: "Building", range: 20...35, color: Theme.chalkDim),
                Zone(label: "Good", range: 35...45, color: Theme.gold),
                Zone(label: "Excellent", range: 45...52, color: Theme.infield),
                Zone(label: "Elite", range: 52...60, color: Theme.track),
            ]
        case .restingHR: // lower is better, so the "good" end sits on the left
            return [
                Zone(label: "Athlete", range: 45...60, color: Theme.track),
                Zone(label: "Good", range: 60...70, color: Theme.infield),
                Zone(label: "Average", range: 70...80, color: Theme.gold),
                Zone(label: "Elevated", range: 80...100, color: Theme.chalkDim),
            ]
        case .sleep:
            return [
                Zone(label: "Short", range: 4...6, color: Theme.chalkDim),
                Zone(label: "Light", range: 6...7, color: Theme.gold),
                Zone(label: "Ideal", range: 7...9, color: Theme.infield),
                Zone(label: "Long", range: 9...10, color: Theme.gold),
            ]
        case .hrv:
            return [
                Zone(label: "Low", range: 10...20, color: Theme.chalkDim),
                Zone(label: "Below Avg", range: 20...40, color: Theme.gold),
                Zone(label: "Average", range: 40...60, color: Theme.infield),
                Zone(label: "Above Avg", range: 60...100, color: Theme.track),
            ]
        case .respiratory:
            return [
                Zone(label: "Low", range: 8...12, color: Theme.gold),
                Zone(label: "Normal", range: 12...18, color: Theme.infield),
                Zone(label: "Elevated", range: 18...20, color: Theme.gold),
                Zone(label: "High", range: 20...24, color: Theme.chalkDim),
            ]
        }
    }

    static func verdict(for kind: HealthMetricKind, value: Double) -> (label: String, color: Color) {
        let bands = zones(for: kind)
        for z in bands where z.range.contains(value) { return (z.label, z.color) }
        if let first = bands.first, value < first.range.lowerBound { return (first.label, first.color) }
        if let last = bands.last { return (last.label, last.color) }
        return ("—", Theme.chalkDim)
    }

    static var referenceCaption: String {
        "Placed against typical adult reference ranges — not personalized to your age or sex, and your own trend over time matters more than the absolute number."
    }
}

/// A segmented reference bar with a marker at the current value — the
/// "where you compare" visual shared by every metric's detail sheet.
private struct ComparisonBar: View {
    var zones: [HealthNorms.Zone]
    var domain: ClosedRange<Double>
    var value: Double
    var accent: Color
    @State private var shown = false

    var body: some View {
        let span = domain.upperBound - domain.lowerBound
        let frac = max(0, min(1, (value - domain.lowerBound) / span))
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    HStack(spacing: 2) {
                        ForEach(zones) { z in
                            let zoneSpan = min(z.range.upperBound, domain.upperBound) - max(z.range.lowerBound, domain.lowerBound)
                            Rectangle()
                                .fill(z.color.opacity(0.32))
                                .frame(width: max(2, w * CGFloat(zoneSpan / span)))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(accent)
                        .frame(width: 3, height: 22)
                        .shadow(color: accent.opacity(0.7), radius: 5)
                        .offset(x: shown ? max(0, min(w - 3, w * frac - 1.5)) : 0, y: -3)
                        .opacity(shown ? 1 : 0)
                }
            }
            .frame(height: 18)
            HStack {
                ForEach(zones) { z in
                    Text(z.label.uppercased())
                        .font(Theme.condensed(9)).tracking(0.6)
                        .foregroundStyle(Theme.chalkDim.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: z.id == zones.first?.id ? .leading : (z.id == zones.last?.id ? .trailing : .center))
                }
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.75).delay(0.15)) { shown = true }
        }
    }
}

/// The expanded, full breakdown for one Health metric: history, stats, and
/// where the latest reading sits against a general adult reference range.
/// Opens only when a card is tapped — never computed ahead of time.
struct HealthMetricDetailView: View {
    var kind: HealthMetricKind
    var samples: [HealthSample]
    @Environment(\.dismiss) private var dismiss
    @State private var appear = false

    private var sorted: [HealthSample] { samples.sorted { $0.date < $1.date } }
    private var latest: HealthSample? { sorted.last }

    private func average(lastDays days: Int) -> Double? {
        guard let anchor = latest?.date else { return nil }
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: anchor)!
        let window = sorted.filter { $0.date > cutoff }
        guard !window.isEmpty else { return nil }
        return window.map(\.value).reduce(0, +) / Double(window.count)
    }

    private var allTimeAvg: Double? {
        guard !sorted.isEmpty else { return nil }
        return sorted.map(\.value).reduce(0, +) / Double(sorted.count)
    }
    private var minVal: Double? { sorted.map(\.value).min() }
    private var maxVal: Double? { sorted.map(\.value).max() }

    /// Direction versus ~30 days before the latest reading, so "trend" means
    /// something even when the most recent handful of samples are noisy.
    private var trend: (delta: Double, goodDirection: Bool)? {
        guard let latest else { return nil }
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: latest.date)!
        guard let baseline = sorted.last(where: { $0.date <= cutoff }) ?? sorted.first,
              baseline.date != latest.date else { return nil }
        let delta = latest.value - baseline.value
        let up = delta >= 0
        let goodDirection = kind == .restingHR ? !up : up
        return (delta, goodDirection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            CarbideScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let latest {
                        comparisonCard(latest).reveal(0)
                        statsRow.reveal(1)
                        historyCard.reveal(2)
                    } else {
                        TrackCard {
                            Text("No \(kind.title.lowercased()) data yet.")
                                .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                        }
                    }
                }
                .padding(.bottom, 22)
            }
        }
        .padding(24)
        .frame(minWidth: 680, idealWidth: 760, minHeight: 600, idealHeight: 680)
        .background(Theme.asphalt)
    }

    private var header: some View {
        HStack(alignment: .top) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(kind.color.opacity(0.16)).frame(width: 42, height: 42)
                    Image(systemName: kind.icon).font(.system(size: 16, weight: .medium)).foregroundStyle(kind.color)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title.uppercased()).font(Theme.display(22)).foregroundStyle(Theme.chalk).tracking(0.5)
                    Text(kind.blurb)
                        .font(Theme.body(11.5)).foregroundStyle(Theme.chalkDim)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 520, alignment: .leading)
                }
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.chalkDim)
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 16)
    }

    private func comparisonCard(_ latest: HealthSample) -> some View {
        let verdict = HealthNorms.verdict(for: kind, value: latest.value)
        return TrackCard(title: "Where You Compare", accessory: Fmt.shortDay.string(from: latest.date)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "%.1f", latest.value)).font(Theme.stat(30)).foregroundStyle(kind.color)
                    Text(kind.unit).font(Theme.condensed(12)).tracking(1).foregroundStyle(Theme.chalkDim)
                    Spacer()
                    Text(verdict.label.uppercased())
                        .font(Theme.condensed(14)).tracking(1.2)
                        .foregroundStyle(verdict.color)
                }
                ComparisonBar(zones: HealthNorms.zones(for: kind), domain: HealthNorms.domain(for: kind),
                              value: latest.value, accent: kind.color)
                Text(HealthNorms.referenceCaption)
                    .font(Theme.body(10.5)).foregroundStyle(Theme.chalkDim.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statsRow: some View {
        TrackCard(title: "The Numbers") {
            HStack(spacing: 0) {
                if let v = average(lastDays: 7) {
                    StatBlock(value: String(format: "%.1f", v), label: "7-day avg", color: kind.color, size: 20)
                }
                if let v = average(lastDays: 30) {
                    StatBlock(value: String(format: "%.1f", v), label: "30-day avg", color: kind.color, size: 20)
                }
                if let v = allTimeAvg {
                    StatBlock(value: String(format: "%.1f", v), label: "All-time avg", size: 20)
                }
                if let lo = minVal, let hi = maxVal {
                    StatBlock(value: String(format: "%.0f–%.0f", lo, hi), label: "Range", size: 20)
                }
                if let trend {
                    StatBlock(value: String(format: "%+.1f", trend.delta), label: "Vs 30d ago",
                              color: trend.goodDirection ? Theme.infield : Theme.track, size: 20)
                }
            }
        }
    }

    private var historyCard: some View {
        HealthMetricChart(title: "History", samples: sorted, color: kind.color, unit: kind.unit, chartHeight: 240)
    }
}
