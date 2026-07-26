import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device coaching commentary via Apple's Foundation Models framework
/// (the Apple Intelligence local model — nothing leaves the Mac).
/// Falls back to a rules-based summary when the model isn't available.
enum CoachAI {

    static var isModelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    // MARK: - Weekly summary (dashboard)

    static func weeklySummary(analytics a: Analytics, goalMiles: Double,
                              race: RaceDistance, raceDate: Date,
                              health: HealthData? = nil) async -> String {
        var facts = weeklyFacts(a, goalMiles: goalMiles, race: race, raceDate: raceDate)
        if let nights = health?.nights, !nights.isEmpty {
            let recent = nights.sorted { $0.date > $1.date }.prefix(7)
            let avg = recent.map(\.value).reduce(0, +) / Double(recent.count)
            facts += String(format: "\nSleep: averaging %.1f hours over the last %d nights.", avg, recent.count)
            if let last = recent.first {
                facts += String(format: " Last night: %.1f hours.", last.value)
            }
        }
        if let hrv = health?.hrv, hrv.count >= 2 {
            let recent = hrv.sorted { $0.date > $1.date }.prefix(7)
            let avg = recent.map(\.value).reduce(0, +) / Double(recent.count)
            facts += String(format: "\nHRV (SDNN): averaging %.0f ms over the last %d readings.", avg, recent.count)
        }
        if let verdict = health?.recoveryVerdict {
            facts += "\nRecovery status (already assessed from HRV/sleep — trust this): \(verdict.label)."
        }
        let prompt = """
        You are a friendly, no-nonsense running coach. Using ONLY the facts below, write a 2–3 sentence \
        readout of this runner's week: what stands out, one thing to watch, one concrete suggestion for \
        the next few days — factor recovery status into that suggestion when it's listed (e.g. back off if \
        under-recovered, green-light harder work if recovered), and factor weather into how you read an \
        effort when temperature is listed (a given pace in hot or cold conditions is harder than the same \
        pace in mild weather). Plain text, no lists, no greetings, no emoji. \
        Facts:
        \(facts)
        """
        if let text = await generate(prompt) { return text }
        return fallbackWeekly(a, goalMiles: goalMiles, health: health)
    }

    // MARK: - Daily Deep-Dive (on demand only — never called automatically)

    static func deepDiveNarrative(_ report: DailyReport) async -> String {
        let facts = deepDiveFacts(report)
        let prompt = """
        You are a sports-science analyst cross-referencing one runner's day. Using ONLY the facts below \
        — do not invent numbers — write a 3–5 sentence narrative that connects the dots between sleep, \
        HRV/recovery, resting heart rate, cardio fitness, weather, and what they actually did that day, \
        ending with one concrete takeaway. Plain text, no lists, no greetings, no emoji. Facts:
        \(facts)
        """
        if let text = await generate(prompt) { return text }
        return fallbackDeepDive(report)
    }

    private static func deepDiveFacts(_ r: DailyReport) -> String {
        var lines = ["Date: \(Fmt.day.string(from: r.date))."]
        if r.activities.isEmpty {
            lines.append("No activities recorded this day.")
        } else {
            for a in r.activities {
                var line = "Activity: \(a.name) (\(a.sportType)), \(Fmt.miles(a.distanceMiles)) miles in \(Fmt.duration(a.movingTimeSeconds))"
                if let pace = a.paceSecondsPerMile { line += ", pace \(Fmt.pace(pace))/mi" }
                else if a.isRide, let mph = a.averageSpeedMph { line += String(format: ", %.1f mph", mph) }
                if let hr = a.averageHeartRate { line += ", avg HR \(Int(hr)) bpm" }
                if let t = a.temperatureF { line += ", \(Int(t))°F (\(WeatherService.note(forF: t)))" }
                lines.append(line + ".")
            }
            lines.append("Total training load that day: \(Int(r.totalLoad)) points (already computed — trust this).")
        }
        if let sleep = r.sleepHours {
            lines.append(String(format: "Sleep the night before: %.1f hours.", sleep))
        }
        if let hrv = r.hrvToday {
            var line = String(format: "HRV that day: %.0f ms", hrv)
            if let base = r.hrvBaseline {
                line += String(format: " (7-day baseline before this day: %.0f ms).", base)
            } else { line += "." }
            lines.append(line)
        }
        if let verdict = r.recoveryVerdict {
            lines.append("Recovery verdict for this day (already assessed from HRV/sleep — trust this): \(verdict.label).")
        }
        if let rhr = r.restingHR { lines.append("Resting heart rate around this day: \(Int(rhr)) bpm.") }
        if let vo2 = r.cardioFitness { lines.append(String(format: "Cardio fitness (VO₂ max) around this day: %.1f ml/kg·min.", vo2)) }
        if let resp = r.respiratoryRate { lines.append(String(format: "Respiratory rate around this day: %.1f breaths/min.", resp)) }
        if let f = r.fitness, let fat = r.fatigue, let form = r.form {
            lines.append(String(format: "Fitness %.0f, fatigue %.0f, form %+.0f as of this day (negative form = carrying fatigue).", f, fat, form))
        }
        if let acwr = r.acwr {
            let verdict = acwr < 0.8 ? "below the productive range" : acwr < 1.3 ? "in the safe range" :
                          acwr < 1.5 ? "slightly elevated" : "in the injury-risk zone"
            lines.append(String(format: "Acute:chronic load ratio as of this day: %.2f, %@ (already assessed — trust this).", acwr, verdict))
        }
        return lines.joined(separator: "\n")
    }

    static func fallbackDeepDive(_ r: DailyReport) -> String {
        var parts: [String] = []
        if let sleep = r.sleepHours {
            parts.append(String(format: "Slept %.1f hours", sleep))
        }
        if let verdict = r.recoveryVerdict {
            parts.append("recovery read as \(verdict.label.lowercased())")
        }
        if let hrv = r.hrvToday, let base = r.hrvBaseline, base > 0 {
            let pct = (hrv - base) / base * 100
            parts.append(String(format: "HRV was %.0f%% %@ its 7-day baseline", abs(pct), pct >= 0 ? "above" : "below"))
        }
        var s = parts.isEmpty ? "Limited health data for this day." : parts.joined(separator: ", ").prefix(1).uppercased() + parts.joined(separator: ", ").dropFirst() + "."
        if !r.activities.isEmpty {
            let miles = r.activities.reduce(0) { $0 + $1.distanceMiles }
            s += String(format: " Logged %.1f miles across %d activit%@, %d training load points.",
                        miles, r.activities.count, r.activities.count == 1 ? "y" : "ies", Int(r.totalLoad))
            if let hottest = r.hottestF, hottest >= 78 {
                s += String(format: " That effort came in %.0f°F heat, tougher than the numbers alone show.", hottest)
            }
        } else {
            s += " No activities logged."
        }
        if let acwr = r.acwr, acwr > 1.5 {
            s += " Load was in the injury-risk zone that day — worth watching how the following days felt."
        }
        return s
    }

    // MARK: - Model call

    private static func generate(_ prompt: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            return await withTaskGroup(of: String?.self) { group in
                group.addTask {
                    do {
                        let session = LanguageModelSession()
                        let response = try await session.respond(to: prompt)
                        let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                        return text.isEmpty ? nil : text
                    } catch {
                        return nil
                    }
                }
                group.addTask {
                    try? await Task.sleep(nanoseconds: 20_000_000_000) // 20s timeout
                    return nil
                }
                let result = await group.next() ?? nil
                group.cancelAll()
                return result
            }
        }
        #endif
        return nil
    }

    // MARK: - Fact sheets (grounding)

    private static func weeklyFacts(_ a: Analytics, goalMiles: Double,
                                    race: RaceDistance, raceDate: Date) -> String {
        let week = a.thisWeek
        let last = a.weeklySummaries(count: 2).first
        let fit = a.fitnessSeries(days: 1).last
        let weeksOut = max(0, Calendar.current.dateComponents([.weekOfYear], from: Date(), to: raceDate).weekOfYear ?? 0)
        let delta = week.runMiles - goalMiles
        let goalStatus = delta >= 0
            ? String(format: "goal already exceeded by %.1f miles", delta)
            : String(format: "%.1f miles still to go", -delta)
        var lines = [
            "This week so far: \(Fmt.miles(week.runMiles)) miles across \(week.runCount) runs. Weekly goal: \(Int(goalMiles)) miles — \(goalStatus) (already computed — trust this).",
            "Last week: \(Fmt.miles(last?.runMiles ?? 0)) miles.",
            "Fitness score \(Int(fit?.fitness ?? 0)), fatigue \(Int(fit?.fatigue ?? 0)), form \(Int(fit?.form ?? 0)) (negative form = carrying fatigue).",
            "Goal race: \(race.rawValue) in \(weeksOut) weeks.",
        ]
        if let ratio = a.acuteChronicRatio() {
            let verdict = ratio < 0.8 ? "below the productive range — room to build" :
                          ratio < 1.3 ? "inside the safe, productive range" :
                          ratio < 1.5 ? "slightly elevated — keep an eye on recovery" :
                          "in the injury-risk zone — back off"
            lines.append(String(format: "Acute:chronic load ratio %.2f, which is %@ (already assessed — trust this).", ratio, verdict))
        }
        let weekStart = a.startOfWeek(Date())
        if let longest = a.runs.filter({ $0.startLocal >= weekStart }).max(by: { $0.distanceMiles < $1.distanceMiles }) {
            lines.append("Longest run this week: \(Fmt.miles(longest.distanceMiles)) miles at \(Fmt.pace(longest.paceSecondsPerMile))/mi.")
        }
        let weekRunsWithWeather = a.runs.filter { $0.startLocal >= weekStart && $0.temperatureF != nil }
        if let hottest = weekRunsWithWeather.max(by: { ($0.temperatureF ?? 0) < ($1.temperatureF ?? 0) }),
           let temp = hottest.temperatureF {
            lines.append(String(format: "Hottest run this week: %.0f°F (%@) on \"%@\" — factor conditions into how hard that effort actually was (already assessed — trust this).",
                                temp, WeatherService.note(forF: temp), hottest.name))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Deterministic fallbacks

    static func fallbackWeekly(_ a: Analytics, goalMiles: Double, health: HealthData? = nil) -> String {
        let week = a.thisWeek
        let toGo = goalMiles - week.runMiles
        var s = week.runMiles >= goalMiles
            ? "Goal week: \(Fmt.miles(week.runMiles)) miles banked, \(Fmt.miles(week.runMiles - goalMiles)) over target."
            : "\(Fmt.miles(week.runMiles)) miles down, \(Fmt.miles(toGo)) to go for the week."
        if let ratio = a.acuteChronicRatio() {
            if ratio > 1.5 { s += " Load is spiking — favor easy miles and sleep." }
            else if ratio < 0.8 { s += " Load is light — room to add a quality session." }
            else { s += " Load ramp is in the sweet spot; keep the rhythm." }
        }
        if let verdict = health?.recoveryVerdict {
            s += verdict.good ? " Recovery looks good — a harder session is fair game." : " Recovery is \(verdict.label.lowercased()) — favor easy miles for now."
        }
        let weekStart = a.startOfWeek(Date())
        if let hottest = a.runs.filter({ $0.startLocal >= weekStart && $0.temperatureF != nil })
            .max(by: { ($0.temperatureF ?? 0) < ($1.temperatureF ?? 0) }), let temp = hottest.temperatureF, temp >= 78 {
            s += String(format: " Your hottest run was %.0f°F — the effort behind that pace was tougher than the number alone shows.", temp)
        }
        return s
    }
}
