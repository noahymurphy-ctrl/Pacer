import Foundation

/// A full cross-reference of one calendar day, built only when the user asks
/// for it (never automatically) — every metric Pacer has, checked against
/// every other metric, all computed on-device from data already on disk.
struct DailyReport {
    var date: Date
    var activities: [Activity]
    var sleepHours: Double?
    var hrvToday: Double?
    var hrvBaseline: Double?
    var restingHR: Double?
    var cardioFitness: Double?
    var respiratoryRate: Double?
    var totalLoad: Double
    var fitness: Double?
    var fatigue: Double?
    var form: Double?
    var acwr: Double?
    var recoveryVerdict: (label: String, good: Bool)?
    var hottestF: Double?
    // 30-day baselines ending on this day, so every vital can say
    // "vs your own recent normal" instead of a bare number.
    var sleepAvg30: Double?
    var restingHRAvg30: Double?
    var respAvg30: Double?
    var weekMilesToDate: Double = 0

    var hasAnyData: Bool {
        !activities.isEmpty || sleepHours != nil || hrvToday != nil || restingHR != nil
            || cardioFitness != nil || respiratoryRate != nil
    }
}

enum DeepDive {
    /// Builds the full cross-reference for `day`. Deterministic, synchronous,
    /// and cheap (a handful of array scans) — safe to call directly from a
    /// button tap with no loading state needed.
    static func build(day: Date, activities allActivities: [Activity], health: HealthData, analytics: Analytics) -> DailyReport {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!

        let dayActivities = allActivities.filter { $0.startLocal >= dayStart && $0.startLocal < dayEnd }
            .sorted { $0.startLocal < $1.startLocal }

        func nearestOnOrBefore(_ samples: [HealthSample]) -> HealthSample? {
            samples.filter { $0.date < dayEnd }.max(by: { $0.date < $1.date })
        }
        func onDay(_ samples: [HealthSample]) -> [HealthSample] {
            samples.filter { $0.date >= dayStart && $0.date < dayEnd }
        }

        // HRV uses the exact same inputs as recoveryVerdict (latest reading
        // vs the 7 before it) so the findings and the verdict pill can never
        // tell two different stories about the same day.
        let recentHRV = health.hrv.filter { $0.date < dayEnd }.sorted { $0.date > $1.date }
        let hrvToday = onDay(health.hrv).isEmpty ? nil : recentHRV.first?.value
        let hrvBaselineSet = recentHRV.dropFirst().prefix(7)
        let hrvBaseline = hrvBaselineSet.isEmpty ? nil : hrvBaselineSet.map(\.value).reduce(0, +) / Double(hrvBaselineSet.count)

        let sleepNight = health.nights.first { cal.isDate($0.date, inSameDayAs: dayStart) }

        let fitPoint = analytics.fitnessSeries(days: 1, endingOn: dayStart).last
        let load = dayActivities.reduce(0.0) { $0 + analytics.load(for: $1) }
        let hottest = dayActivities.compactMap(\.temperatureF).max()

        func avg30(_ samples: [HealthSample]) -> Double? {
            let cutoff = cal.date(byAdding: .day, value: -30, to: dayEnd)!
            let window = samples.filter { $0.date >= cutoff && $0.date < dayEnd }
            guard window.count >= 3 else { return nil }
            return window.map(\.value).reduce(0, +) / Double(window.count)
        }

        let weekStart = analytics.startOfWeek(dayStart)
        let weekMiles = allActivities
            .filter { $0.isRun && $0.startLocal >= weekStart && $0.startLocal < dayEnd }
            .reduce(0.0) { $0 + $1.distanceMiles }

        return DailyReport(
            date: dayStart,
            activities: dayActivities,
            sleepHours: sleepNight?.value,
            hrvToday: hrvToday,
            hrvBaseline: hrvBaseline,
            restingHR: nearestOnOrBefore(health.restingHeartRate)?.value,
            cardioFitness: nearestOnOrBefore(health.vo2Max)?.value,
            respiratoryRate: nearestOnOrBefore(health.respirations)?.value,
            totalLoad: load,
            fitness: fitPoint?.fitness,
            fatigue: fitPoint?.fatigue,
            form: fitPoint?.form,
            acwr: analytics.acuteChronicRatio(endingOn: dayStart),
            recoveryVerdict: health.recoveryVerdict(asOf: dayEnd.addingTimeInterval(-1)),
            hottestF: hottest,
            sleepAvg30: avg30(health.nights),
            restingHRAvg30: avg30(health.restingHeartRate),
            respAvg30: avg30(health.respirations),
            weekMilesToDate: weekMiles
        )
    }

    // MARK: - Deterministic findings

    /// Plain-English findings, one per signal — computed locally with no AI,
    /// so the day's story is always specific, numeric, and instant.
    static func findings(for r: DailyReport) -> [(text: String, good: Bool?)] {
        var out: [(String, Bool?)] = []

        if let sleep = r.sleepHours {
            if let avg = r.sleepAvg30 {
                let d = sleep - avg
                let cmp = abs(d) < 0.3 ? "right on your 30-day average"
                    : String(format: "%.1f h %@ your 30-day average of %.1f h", abs(d), d > 0 ? "above" : "below", avg)
                out.append((String(format: "Slept %.1f hours — %@.", sleep, cmp), sleep >= 7))
            } else {
                out.append((String(format: "Slept %.1f hours.", sleep), sleep >= 7))
            }
        }

        if let hrv = r.hrvToday, let base = r.hrvBaseline, base > 0 {
            let pct = (hrv - base) / base * 100
            let read = pct >= -10 ? "your nervous system was ready for load"
                : pct >= -25 ? "somewhat suppressed — a caution flag"
                : "well below baseline — the body was asking for rest"
            out.append((String(format: "HRV %.0f ms, %+.0f%% vs your 7-reading baseline — %@.", hrv, pct, read), pct >= -10))
        }

        if let rhr = r.restingHR {
            if let avg = r.restingHRAvg30 {
                let d = rhr - avg
                if abs(d) >= 3 {
                    out.append((String(format: "Resting HR %.0f bpm, %.0f %@ your usual %.0f — %@.", rhr, abs(d),
                                       d > 0 ? "above" : "below", avg,
                                       d > 0 ? "elevated resting HR often means incomplete recovery, illness, or heat" : "a good efficiency sign"), d <= 0))
                } else {
                    out.append((String(format: "Resting HR %.0f bpm — normal for you.", rhr), true))
                }
            } else {
                out.append((String(format: "Resting HR %.0f bpm.", rhr), nil))
            }
        }

        if let resp = r.respiratoryRate, let avg = r.respAvg30, abs(resp - avg) >= 1.5 {
            out.append((String(format: "Respiratory rate %.1f brpm vs your usual %.1f — a sustained shift here can precede illness.", resp, avg), false))
        }

        for act in r.activities {
            var bits: [String] = [String(format: "%@ · %.1f mi in %@", act.sportType, act.distanceMiles, Fmt.duration(act.movingTimeSeconds))]
            if act.isRun, let pace = act.paceSecondsPerMile { bits.append("at \(Fmt.pace(pace))/mi") }
            if let hr = act.averageHeartRate {
                var h = "avg HR \(Int(hr))"
                if let mx = act.maxHeartRate { h += " (max \(Int(mx)))" }
                bits.append(h)
            }
            if act.elevationGainFeet > 50 { bits.append("\(act.elevationGainFeet) ft of climb") }
            if let t = act.temperatureF { bits.append("in \(Int(t))°F \(WeatherService.note(forF: t)) conditions") }
            if act.prCount > 0 { bits.append("— \(act.prCount) Strava PR\(act.prCount == 1 ? "" : "s")") }
            out.append(("\(act.name): " + bits.joined(separator: ", ") + ".", nil))
        }

        if r.totalLoad > 0 {
            var s = String(format: "The day added %.0f load points", r.totalLoad)
            if r.weekMilesToDate > 0 { s += String(format: ", bringing the week to %.1f run miles", r.weekMilesToDate) }
            if let acwr = r.acwr {
                s += String(format: ". That put the load ramp at %.2f× your 4-week base — %@", acwr,
                            acwr > 1.5 ? "past the safe zone; the days after this needed to be easy"
                            : acwr >= 0.8 ? "inside the safe building zone" : "well under your base")
            }
            out.append((s + ".", r.acwr.map { $0 <= 1.5 }))
        } else if !r.hasAnyData {
            // nothing
        } else {
            out.append(("A full rest day — no training load.", true))
        }

        if let form = r.form {
            let read = form < -20 ? "deep fatigue territory: race-day legs were a long way off"
                : form < -10 ? "carrying meaningful fatigue, normal for a building block"
                : form < 10 ? "fresh — a good day for quality work"
                : "very fresh, tapered or coming back from time off"
            out.append((String(format: "Form stood at %+.0f (fitness minus fatigue) — %@.", form, read), form >= -20))
        }

        return out
    }
}
