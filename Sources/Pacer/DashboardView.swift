import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let a = store.analytics
        let week = a.thisWeek
        // No ScrollView here on purpose: everything below is sized to fit
        // one screen. The two lists (Recent, Records) get their own small
        // internal scroll areas so a long history never pushes the page
        // taller than the window.
        VStack(spacing: Theme.gap) {
            CoachStrip()
                .reveal(1)

            HStack(alignment: .top, spacing: Theme.gap) {
            // Left column — the oval, then the log.
            VStack(spacing: Theme.gap) {
                TrackCard(title: "This Week", accessory: weekRange) {
                    OvalGauge(miles: week.runMiles, goal: store.weeklyGoalMiles,
                              ghostMiles: lastWeekMilesToDate)
                    HStack(spacing: 0) {
                        StatBlock(value: "\(week.runCount)", label: "Runs")
                        StatBlock(value: Fmt.duration(week.seconds), label: "Time")
                        StatBlock(value: "\(week.elevationFeet)", label: "Climb · ft")
                        StatBlock(value: "\(a.weekStreak)", label: "Week Streak", color: Theme.gold)
                    }
                    .padding(.top, 4)
                }
                .hoverLift()
                .reveal(1)
                .fixedSize(horizontal: false, vertical: true)

                recentCard(a)
                    .hoverLift()
                    .reveal(3)
                    .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Right column — coach, load, predictions, records. Scrolls
            // internally if the stack is taller than the window, so Records
            // is always fully reachable instead of being squeezed to a sliver.
            CarbideScrollView {
                VStack(spacing: Theme.gap) {
                    coachCard.hoverLift().reveal(2).fixedSize(horizontal: false, vertical: true)
                    formCard(a).hoverLift().reveal(3).fixedSize(horizontal: false, vertical: true)
                    raceCard(a).hoverLift().reveal(4).fixedSize(horizontal: false, vertical: true)
                    prCard(a).hoverLift().reveal(5).frame(minHeight: 190)
                }
            }
            .frame(width: 320)
            .frame(maxHeight: .infinity)
            }
        }
        .pacerPage(title: "Dashboard", subtitle: subtitle)
    }

    private var subtitle: String {
        if store.syncing { return store.syncStatus }
        if let last = store.lastSync {
            return "Strava · synced \(last.formatted(.relative(presentation: .named)))"
        }
        return "Waiting for first sync"
    }

    private var weekRange: String {
        let start = store.analytics.startOfWeek(Date())
        return "\(Fmt.shortDay.string(from: start)) – today"
    }

    /// Run miles accumulated by this same weekday+time last week — the ghost
    /// dot's position on the oval.
    private var lastWeekMilesToDate: Double? {
        let a = store.analytics
        let sow = a.startOfWeek(Date())
        guard let lastSow = Calendar.current.date(byAdding: .day, value: -7, to: sow) else { return nil }
        let cutoff = lastSow.addingTimeInterval(Date().timeIntervalSince(sow))
        let miles = a.activities
            .filter { $0.isRun && $0.startLocal >= lastSow && $0.startLocal < cutoff }
            .reduce(0) { $0 + $1.distanceMiles }
        return miles > 0 ? miles : nil
    }

    // MARK: - Coach's note (on-device AI)

    private var coachCard: some View {
        TrackCard(title: "Coach's Note",
                  accessory: CoachAI.isModelAvailable ? "on-device AI" : nil) {
            if let brief = store.weeklyBrief {
                // Capped height with its own scroll, so a long note can't
                // push Records off the bottom of the screen.
                CarbideScrollView {
                    Text(brief)
                        .font(Theme.body(12.5))
                        .foregroundStyle(Theme.chalk)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
                .frame(height: 72)
                // Fade the last few points so a clipped line reads as
                // "scrolls for more", not a rendering bug.
                .mask(
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.88),
                                           .init(color: .black.opacity(0.1), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                )
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading your week…")
                        .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                }
                .padding(.vertical, 6)
                .frame(height: 72, alignment: .top)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: store.weeklyBrief)
    }

    // MARK: - Fitness / fatigue / form

    private func formCard(_ a: Analytics) -> some View {
        let now = a.fitnessSeries(days: 1).last
        let ratio = a.acuteChronicRatio()
        return TrackCard(title: "Training Load") {
            VStack(spacing: 9) {
                HStack(spacing: 0) {
                    StatBlock(value: String(format: "%.0f", now?.fitness ?? 0), label: "Fitness",
                              sub: "42-day avg", size: 20)
                        .help("Fitness (CTL): your 42-day average daily training load. Not a percentage or 0–100 score — only the trend over time matters, higher means more base fitness banked.")
                    StatBlock(value: String(format: "%.0f", now?.fatigue ?? 0), label: "Fatigue",
                              sub: "7-day avg", size: 20)
                        .help("Fatigue (ATL): your 7-day average daily training load. Rises and falls fast — reflects how much hard, recent work you're carrying.")
                    StatBlock(value: String(format: "%+.0f", now?.form ?? 0), label: "Form",
                              sub: formNote(now?.form ?? 0),
                              color: (now?.form ?? 0) >= -10 ? Theme.infield : Theme.track, size: 20)
                        .help("Form = Fitness − Fatigue. −10 to 0 is normal mid-training. Below −20: back off soon. Above +10: tapered/detrained and ready for a hard effort or race.")
                }
                // Two separate signals, labeled as such: BODY is how recovered you
                // are today (HRV/sleep); RAMP is how fast this week's workload grew
                // vs your 4-week base. They can disagree — a fresh body can still
                // be mid-spike — so a combined bottom line does the interpreting.
                if let verdict = store.health.recoveryVerdict {
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    signalRow(label: "BODY",
                              dot: verdict.good ? Theme.infield : Theme.track,
                              text: verdict.label,
                              detail: !store.health.hrv.isEmpty ? "from HRV" : "from sleep")
                        .help("How recovered your body is today, read from HRV (or sleep). Independent of how much you trained.")
                }
                if let ratio {
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    VStack(alignment: .leading, spacing: 5) {
                        signalRow(label: "RAMP",
                                  dot: ratioColor(ratio),
                                  text: ratioLabel(ratio),
                                  detail: String(format: "%.2f× 4-wk avg", ratio))
                        RampBar(ratio: ratio)
                    }
                    .help("How fast this week's workload grew vs. your last 4 weeks' average. 0.8–1.3 builds fitness safely; above 1.5 is injury-risk territory — even when the body currently feels fine.")
                }
                if let line = bottomLine(recovered: store.health.recoveryVerdict?.good, ratio: ratio) {
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    Text(line)
                        .font(Theme.body(11, weight: .medium))
                        .foregroundStyle(Theme.chalk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func signalRow(label: String, dot: Color, text: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(label)
                .font(Theme.mono(10)).tracking(2)
                .foregroundStyle(Theme.chalkDim)
                .frame(width: 40, alignment: .leading)
            Text(text)
                .font(Theme.body(12, weight: .medium))
                .foregroundStyle(Theme.chalk)
            Spacer()
            Text(detail)
                .font(Theme.body(10))
                .foregroundStyle(Theme.chalkDim.opacity(0.75))
        }
    }

    /// The interpreting sentence: what BODY + RAMP mean when read together.
    private func bottomLine(recovered: Bool?, ratio: Double?) -> String? {
        guard let ratio else { return nil }
        let spiking = ratio >= 1.5
        let ramping = ratio >= 1.3 && ratio < 1.5
        switch (recovered, spiking, ramping) {
        case (false, true, _):
            return "Both flags up: load spiked and the body hasn't absorbed it. Take an easy day or two."
        case (true, true, _):
            return "Body's holding, but this jump outruns your base. Don't stack another big week."
        case (false, false, true):
            return "Fast ramp, lagging recovery — keep runs easy until BODY goes green."
        case (true, false, true):
            return "Building fast and absorbing it. One more moderate week, then let it settle."
        case (false, false, false):
            return "Load is sensible — the fatigue is sleep or stress, not the ramp. Sleep first."
        case (true, false, false):
            return ratio < 0.8 ? "Fresh and under-loaded — room to push this week."
                               : "Green across the board: sustainable load, recovered body. Keep building."
        case (nil, true, _):
            return "Load spiked past the safe zone. No health data to confirm recovery — take the easy days."
        case (nil, _, _):
            return nil
        }
    }

    private func formNote(_ form: Double) -> String {
        switch form {
        case ..<(-20): return "back off soon"
        case ..<(-10): return "carrying fatigue"
        case ..<10: return "fresh"
        default: return "tapered / detrained"
        }
    }

    private func ratioColor(_ r: Double) -> Color {
        switch r {
        case ..<0.8: Theme.chalkDim
        case ..<1.3: Theme.infield
        case ..<1.5: Theme.gold
        default: Theme.track
        }
    }
    private func ratioLabel(_ r: Double) -> String {
        switch r {
        case ..<0.8: "Low — room to build"
        case ..<1.3: "Sweet spot"
        case ..<1.5: "Fast — watch it"
        default: "Spiking — injury risk"
        }
    }

    // MARK: - Race prediction

    private func raceCard(_ a: Analytics) -> some View {
        TrackCard(title: "Race Predictor", accessory: a.predictionBaseline.map { "from \($0.name)" }) {
            if a.predictionBaseline == nil {
                Text("Needs a hard run of 15+ minutes in the last 90 days.")
                    .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
            } else {
                VStack(spacing: 6) {
                    ForEach(RaceDistance.allCases) { race in
                        HStack {
                            Text(race.rawValue.uppercased())
                                .font(Theme.condensed(13)).tracking(1.5)
                                .foregroundStyle(race == store.goalRace ? Theme.gold : Theme.chalkDim)
                            Spacer()
                            Text(a.predictedTime(for: race).map { Fmt.duration($0) } ?? "—")
                                .font(Theme.mono(13.5))
                                .foregroundStyle(Theme.chalk)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Recent activities

    private func recentCard(_ a: Analytics) -> some View {
        TrackCard(title: "Recent") {
            if a.activities.isEmpty {
                Text("No activities yet. Sync Strava in Settings, or import an Apple Health export in the Health tab.")
                    .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
            } else {
                // Scrolls internally so a long history never grows the card
                // past the space the dashboard layout gives it.
                CarbideScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(a.activities.prefix(30).enumerated()), id: \.element.id) { i, act in
                            if i > 0 { Rectangle().fill(Theme.hairline).frame(height: 1) }
                            RecentRow(activity: act)
                        }
                    }
                }
            }
        }
    }

    // MARK: - PRs

    private func prCard(_ a: Analytics) -> some View {
        TrackCard(title: "Records") {
            if a.personalRecords.isEmpty {
                Text("Records appear once runs are synced.")
                    .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
            } else {
                CarbideScrollView {
                    VStack(spacing: 10) {
                        ForEach(a.personalRecords) { pr in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(pr.label)
                                        .font(Theme.body(12, weight: .medium))
                                        .foregroundStyle(Theme.chalk)
                                    Text(Fmt.shortDay.string(from: pr.date))
                                        .font(Theme.body(10))
                                        .foregroundStyle(Theme.chalkDim)
                                }
                                Spacer()
                                Text(pr.value)
                                    .font(Theme.mono(12.5))
                                    .foregroundStyle(Theme.gold)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One row in the Recent list, with a hover highlight.
private struct RecentRow: View {
    var activity: Activity
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            SportChip(sport: activity.sportType)
                .frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(activity.name)
                    .font(Theme.body(13, weight: .medium))
                    .foregroundStyle(Theme.chalk)
                    .lineLimit(1)
                Text(Fmt.day.string(from: activity.startLocal))
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.chalkDim)
            }
            Spacer()
            if activity.hrSeries != nil {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.track.opacity(0.8))
                    .help("Heart-rate data from Apple Health")
            }
            Text(Fmt.miles(activity.distanceMiles) + " mi")
                .font(Theme.mono(12.5)).foregroundStyle(Theme.chalk)
                .frame(width: 64, alignment: .trailing)
            Group {
                if activity.isRide, let mph = activity.averageSpeedMph {
                    Text(String(format: "%.1f mph", mph))
                } else {
                    Text(Fmt.pace(activity.paceSecondsPerMile) + " /mi")
                }
            }
            .font(Theme.mono(12.5)).foregroundStyle(Theme.chalkDim)
            .frame(width: 76, alignment: .trailing)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 6)
        .background(hovering ? Theme.lane.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 3))
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
    }
}

/// The acute:chronic ramp zone bar with a position marker.
private struct RampBar: View {
    var ratio: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = min(1, max(0, ratio / 2)) * w   // scale 0…2.0
            ZStack(alignment: .leading) {
                HStack(spacing: 2) {
                    Rectangle().fill(Theme.chalkDim.opacity(0.25)).frame(width: w * 0.4)   // 0–0.8
                    Rectangle().fill(Theme.infield.opacity(0.45)).frame(width: w * 0.25)   // 0.8–1.3
                    Rectangle().fill(Theme.gold.opacity(0.4)).frame(width: w * 0.10)       // 1.3–1.5
                    Rectangle().fill(Theme.track.opacity(0.45))                            // 1.5+
                }
                .frame(height: 4)
                .clipShape(Capsule())
                Circle()
                    .fill(Theme.chalk)
                    .frame(width: 9, height: 9)
                    .offset(x: x - 4.5)
                    .shadow(color: .black.opacity(0.5), radius: 2)
            }
        }
        .frame(height: 9)
    }
}
