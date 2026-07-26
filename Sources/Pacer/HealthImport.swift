import Foundation

/// Imports a single markdown Health export, dropped by hand each morning.
///
/// Everything here is plain deterministic Swift string parsing — no network
/// calls, no AI model, nothing leaves the Mac. It runs in a few milliseconds
/// on this machine, no matter how the file arrived.
enum HealthImport {

    struct Scanned {
        var samples: [(metric: String, sample: HealthSample)] = []
        var sleepIntervals: [(start: Date, end: Date)] = []
        /// Full workout records (real HR, distance, pace) recovered from the export.
        var workouts: [Activity] = []
    }

    enum ImportError: LocalizedError {
        case unreadable, unrecognizedFormat
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Couldn't read that file."
            case .unrecognizedFormat: return "That doesn't look like a Health export markdown file."
            }
        }
    }

    /// Reads and parses a dropped file in one step.
    static func importFile(at url: URL) throws -> Scanned {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw ImportError.unreadable }
        guard text.hasPrefix("# Health Data Export") else { throw ImportError.unrecognizedFormat }
        var result = Scanned()
        parse(text, into: &result)
        return result
    }

    // MARK: - Markdown parsing

    /// Handles a whole-file markdown export with sleep sessions, 5-minute
    /// heart-rate/HRV/respiratory bins, and full workout records. All
    /// HH:mm:ss times in the file are naive clock times anchored to the
    /// export's start date.
    static func parse(_ text: String, into result: inout Scanned) {
        let lines = text.components(separatedBy: .newlines)
        guard let anchor = anchorDate(lines) else { return }
        let cal = Calendar.current

        var i = 0
        while i < lines.count {
            let line = lines[i]

            if let (start, endRaw) = sessionDates(line, anchor: anchor) {
                var end = endRaw
                if end <= start { end = cal.date(byAdding: .day, value: 1, to: end) ?? end }
                var j = i + 1
                while j < lines.count, j < i + 6, !lines[j].hasPrefix("##") {
                    if let minutes = asleepMinutes(lines[j]) {
                        result.sleepIntervals.append((end.addingTimeInterval(-minutes * 60), end))
                        break
                    }
                    j += 1
                }
                i += 1
                continue
            }

            if line.hasPrefix("### Heart Rate") {
                // Bin stream: time,avg,min,max — take the min column as the
                // conservative reading for the resting-rate proxy.
                i = parseStream(lines, from: i, anchor: anchor, metric: "heartRate", column: 2, into: &result)
                continue
            }

            if line.hasPrefix("### "), let metric = streamMetric(for: line) {
                i = parseStream(lines, from: i, anchor: anchor, metric: metric, column: 1, into: &result)
                continue
            }

            // Daily csv tables ("date,restingHR,walkingHR,vo2max,…") — pull
            // out any column we recognize; tables with no known columns
            // (steps, flights, …) fall through harmlessly.
            if line.hasPrefix("```"), i + 1 < lines.count, lines[i + 1].hasPrefix("date,") {
                i = parseDailyTable(lines, from: i, into: &result)
                continue
            }

            if let sport = workoutHeaderSport(line) {
                var fields: [String: String] = [:]
                var j = i + 1
                while j < lines.count, !lines[j].hasPrefix("#") {
                    let l = lines[j].trimmingCharacters(in: .whitespaces)
                    if l.hasPrefix("- "), let colon = l.firstIndex(of: ":") {
                        let key = String(l[l.index(l.startIndex, offsetBy: 2)..<colon])
                            .trimmingCharacters(in: .whitespaces)
                        let value = String(l[l.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                        fields[key] = value
                    }
                    j += 1
                }
                if let activity = workoutActivity(sport: sport, fields: fields) {
                    result.workouts.append(activity)
                }
                i = j
                continue
            }

            i += 1
        }
    }

    /// Maps a "### <name>" section header to one of our metric keys — every
    /// stream section besides Heart Rate (which needs its own daily-min
    /// logic) follows the same `time,value` or `time,avg,min,max` shape.
    private static func streamMetric(for headerLine: String) -> String? {
        let h = headerLine.lowercased()
        if h.contains("hrv") { return "hrv" }
        if h.contains("respiratory") { return "respiratoryRate" }
        if h.contains("cardio fitness") || h.contains("vo2") { return "vo2Max" }
        if h.contains("resting heart rate") { return "restingHeartRate" }
        if h.contains("body mass") || h.contains("weight") { return "bodyMassPounds" }
        return nil
    }

    /// Reads a fenced ```csv block of `time,col1,col2,...` rows, taking
    /// `column` as the value, tagging each sample with `metric`. Handles both
    /// timestamp forms the exporter uses: `HH:mm:ss` (single-day exports,
    /// with midnight-rollover detection) and `MM-dd HH:mm:ss` (multi-day).
    /// Returns the index just past the closing fence.
    private static func parseStream(_ lines: [String], from start: Int, anchor: Date,
                                    metric: String, column: Int, into result: inout Scanned) -> Int {
        var i = start + 1
        while i < lines.count, !lines[i].hasPrefix("```") { i += 1 }
        i += 1 // skip opening fence
        if i < lines.count, lines[i].hasPrefix("time,") { i += 1 } // header row
        var prevSeconds = -1, dayOffset = 0
        while i < lines.count, lines[i] != "```" {
            let cols = lines[i].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if cols.count > column,
               let date = streamDate(cols[0], anchor: anchor, prevSeconds: &prevSeconds, dayOffset: &dayOffset),
               let v = Double(cols[column]) {
                if metric == "heartRate" {
                    if v > 30, v < 220 { result.samples.append((metric, HealthSample(date: date, value: v))) }
                } else {
                    result.samples.append((metric, HealthSample(date: date, value: v)))
                }
            }
            i += 1
        }
        return i + 1
    }

    /// A daily table: header `date,colA,colB,…` then `yyyy-MM-dd,…` rows.
    /// Extracts every column whose name we recognize (restingHR, vo2max, …);
    /// blank cells are skipped. Returns the index past the closing fence.
    private static func parseDailyTable(_ lines: [String], from start: Int, into result: inout Scanned) -> Int {
        var i = start + 1
        let header = lines[i].split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
        }
        var columnMetric: [Int: String] = [:]
        for (idx, name) in header.enumerated() where idx > 0 {
            if name.contains("restinghr") || name == "restingheartrate" { columnMetric[idx] = "restingHeartRate" }
            else if name.contains("vo2") || name.contains("cardiofitness") { columnMetric[idx] = "vo2Max" }
            else if name.contains("bodymass") || name == "weight" { columnMetric[idx] = "bodyMassPounds" }
        }
        i += 1
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        while i < lines.count, lines[i] != "```" {
            let cols = lines[i].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if let day = f.date(from: cols[0]) {
                // Stamp daily values at noon so day-level dedup is stable.
                let noon = day.addingTimeInterval(12 * 3600)
                for (idx, metric) in columnMetric where idx < cols.count {
                    if let v = Double(cols[idx].trimmingCharacters(in: .whitespaces)), v > 0 {
                        result.samples.append((metric, HealthSample(date: noon, value: v)))
                    }
                }
            }
            i += 1
        }
        return i + 1
    }

    private static func anchorDate(_ lines: [String]) -> Date? {
        guard let rangeLine = lines.first(where: { $0.contains("- range:") }),
              let match = rangeLine.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(rangeLine[match]))
    }

    private static func timeOfDaySeconds(_ s: String) -> Int? {
        let parts = s.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }

    /// `HH:mm:ss` or `MM-dd HH:mm:ss` → absolute date. The `HH:mm:ss` form
    /// tracks midnight rollovers via prevSeconds/dayOffset; the `MM-dd` form
    /// is absolute against the anchor's year (with Dec→Jan wrap handling).
    private static func streamDate(_ token: String, anchor: Date,
                                   prevSeconds: inout Int, dayOffset: inout Int) -> Date? {
        let cal = Calendar.current
        let t = token.trimmingCharacters(in: .whitespaces)
        if t.contains(" ") {
            let parts = t.split(separator: " ")
            guard parts.count == 2 else { return nil }
            let md = parts[0].split(separator: "-").compactMap { Int($0) }
            let hms = parts[1].split(separator: ":").compactMap { Int($0) }
            guard md.count == 2, hms.count >= 2 else { return nil }
            var comps = cal.dateComponents([.year], from: anchor)
            comps.month = md[0]; comps.day = md[1]
            comps.hour = hms[0]; comps.minute = hms[1]; comps.second = hms.count > 2 ? hms[2] : 0
            var d = cal.date(from: comps)
            if let dd = d, dd < anchor.addingTimeInterval(-180 * 86400) {
                comps.year = (comps.year ?? 0) + 1
                d = cal.date(from: comps)
            }
            return d
        }
        guard let tod = timeOfDaySeconds(t) else { return nil }
        if prevSeconds >= 0, tod < prevSeconds - 3600 { dayOffset += 1 }
        prevSeconds = tod
        return cal.date(byAdding: .day, value: dayOffset, to: anchor.addingTimeInterval(Double(tod)))
    }

    /// "## Session 1 — 07-10 22:57:46 → 07-11 06:35:49 (7h 38m)" (multi-day)
    /// or "## Session 1 — 00:04:11 → 08:28:34 (8h 24m)" (single-day).
    private static func sessionDates(_ line: String, anchor: Date) -> (Date, Date)? {
        guard line.hasPrefix("## Session"), let dash = line.range(of: "— ") else { return nil }
        let parts = line[dash.upperBound...].components(separatedBy: " → ")
        guard parts.count == 2 else { return nil }
        let endToken = parts[1].components(separatedBy: " (").first ?? parts[1]
        var p = -1, o = 0
        guard let start = streamDate(parts[0], anchor: anchor, prevSeconds: &p, dayOffset: &o) else { return nil }
        p = -1; o = 0
        guard let end = streamDate(endToken, anchor: anchor, prevSeconds: &p, dayOffset: &o) else { return nil }
        return (start, end)
    }

    private static func asleepMinutes(_ line: String) -> Double? {
        guard let range = line.range(of: #"asleep (\d+)h (\d+)m"#, options: .regularExpression) else { return nil }
        let nums = line[range].split(whereSeparator: { !$0.isNumber })
        guard nums.count >= 2, let h = Double(nums[0]), let m = Double(nums[1]) else { return nil }
        return h * 60 + m
    }

    private static func workoutHeaderSport(_ line: String) -> String? {
        guard line.hasPrefix("#### Workout"), let dash = line.range(of: "— ") else { return nil }
        let rest = line[dash.upperBound...]
        guard let paren = rest.range(of: " (", options: .backwards) else { return String(rest) }
        return String(rest[rest.startIndex..<paren.lowerBound])
    }

    private static func parseDate(_ s: String) -> Date? {
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss"]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in formats {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return ISO8601DateFormatter().date(from: s)
    }

    private static func workoutActivity(sport: String, fields: [String: String]) -> Activity? {
        guard let startStr = fields["start"], let start = parseDate(startStr) else { return nil }
        let duration = fields["end"].flatMap(parseDate).map { Int($0.timeIntervalSince(start)) } ?? 0
        guard duration > 0 else { return nil }

        var miles = 0.0
        if let distStr = fields["distance"]?.replacingOccurrences(of: " km", with: ""), let km = Double(distStr) {
            miles = km / 1.609344
        }
        var elevationFeet = 0
        if let elevStr = fields["elevation gain"]?.replacingOccurrences(of: " m", with: ""), let m = Double(elevStr) {
            elevationFeet = Int((m * 3.28084).rounded())
        }
        var calories = 0
        if let energy = fields["energy"],
           let activeStr = energy.components(separatedBy: "active ").last?.components(separatedBy: " kcal").first,
           let kcal = Double(activeStr) {
            calories = Int(kcal)
        }
        var avgHR: Double?, maxHR: Double?
        if let hrStr = fields["heart rate"] {
            for p in hrStr.components(separatedBy: "·").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if p.hasPrefix("avg"), let v = Double(p.replacingOccurrences(of: "avg ", with: "").replacingOccurrences(of: " bpm", with: "")) {
                    avgHR = v
                }
                if p.hasPrefix("max"), let v = Double(p.replacingOccurrences(of: "max ", with: "")) {
                    maxHR = v
                }
            }
        }
        return Activity(
            id: "health-md-\(Int(start.timeIntervalSince1970))",
            name: "\(sport) · \(fields["source"] ?? "Health export")",
            sportType: sport,
            startLocal: start,
            distanceMiles: miles,
            movingTimeSeconds: duration,
            elevationGainFeet: elevationFeet,
            calories: calories,
            averageHeartRate: avgHR, maxHeartRate: maxHR,
            prCount: 0, description: "Imported from Health export",
            polyline: "", splits: [], source: .health
        )
    }

    // MARK: - Merge

    /// Fold scanned data into HealthData. Returns how many new points landed.
    static func merge(_ scanned: Scanned, into health: inout HealthData) -> Int {
        var added = 0
        let cal = Calendar.current

        // Daily scalar metrics first (true values from the export's daily
        // tables), deduped by calendar day. Re-drops overwrite in place, and
        // true RHR beats any daily-min proxy already stored for that day.
        for (metric, sample) in scanned.samples where ["restingHeartRate", "vo2Max", "bodyMassPounds"].contains(metric) {
            let keyPath: WritableKeyPath<HealthData, [HealthSample]> =
                metric == "restingHeartRate" ? \.restingHeartRate :
                metric == "vo2Max" ? \.vo2Max : \.bodyMassPounds
            let day = cal.startOfDay(for: sample.date)
            if let i = health[keyPath: keyPath].firstIndex(where: { cal.startOfDay(for: $0.date) == day }) {
                health[keyPath: keyPath][i] = HealthSample(date: sample.date, value: sample.value)
            } else {
                health[keyPath: keyPath].append(HealthSample(date: sample.date, value: sample.value))
                added += 1
            }
        }

        // High-frequency series (HRV, respiratory rate), deduped by minute.
        for (metric, sample) in scanned.samples where metric == "hrv" || metric == "respiratoryRate" {
            let minute = floor(sample.date.timeIntervalSince1970 / 60)
            var arr = (metric == "hrv" ? health.hrvMs : health.respiratoryRate) ?? []
            let exists = arr.contains { floor($0.date.timeIntervalSince1970 / 60) == minute }
            if !exists {
                arr.append(HealthSample(date: sample.date, value: sample.value))
                added += 1
            }
            if metric == "hrv" { health.hrvMs = arr } else { health.respiratoryRate = arr }
        }

        // Sleep: union overlapping segments per night, store total hours
        // against the wake-up day.
        let byNight = Dictionary(grouping: scanned.sleepIntervals) { cal.startOfDay(for: $0.end) }
        for (night, intervalsRaw) in byNight {
            let intervals = intervalsRaw.sorted { $0.start < $1.start }
            var total: TimeInterval = 0
            var currentStart = intervals[0].start
            var currentEnd = intervals[0].end
            for iv in intervals.dropFirst() {
                if iv.start <= currentEnd {
                    currentEnd = max(currentEnd, iv.end)
                } else {
                    total += currentEnd.timeIntervalSince(currentStart)
                    currentStart = iv.start; currentEnd = iv.end
                }
            }
            total += currentEnd.timeIntervalSince(currentStart)
            let hours = min(16, total / 3600)
            guard hours > 0.5 else { continue }

            var nights = health.sleepHours ?? []
            if let i = nights.firstIndex(where: { cal.startOfDay(for: $0.date) == night }) {
                nights[i].value = max(nights[i].value, hours)
            } else {
                nights.append(HealthSample(date: night, value: hours))
                added += 1
            }
            health.sleepHours = nights
        }

        // Last: raw heart-rate stream distilled into a daily-min resting
        // proxy, but only for days with no real resting value already.
        let rawHR = scanned.samples.filter { $0.metric == "heartRate" }
        let byDay = Dictionary(grouping: rawHR) { cal.startOfDay(for: $0.sample.date) }
        for (day, readings) in byDay {
            guard !health.restingHeartRate.contains(where: { cal.startOfDay(for: $0.date) == day }),
                  let lowest = readings.min(by: { $0.sample.value < $1.sample.value }) else { continue }
            health.restingHeartRate.append(HealthSample(date: lowest.sample.date, value: lowest.sample.value))
            added += 1
        }
        return added
    }

    /// Copy heart rate (and calories) from Health workouts onto the matching
    /// Strava activities (start within 15 minutes) — Strava has the route and
    /// splits, the Watch has the heart rate; together they're complete.
    /// Returns how many activities gained heart-rate data.
    static func attachHeartRate(to strava: inout [Activity], from healthWorkouts: [Activity]) -> Int {
        var matched = 0
        for hw in healthWorkouts {
            let t = hw.startLocal.timeIntervalSince1970
            guard let i = strava.firstIndex(where: { abs($0.startLocal.timeIntervalSince1970 - t) < 900 }) else { continue }
            var gainedHR = false
            if strava[i].averageHeartRate == nil, let v = hw.averageHeartRate {
                strava[i].averageHeartRate = v
                gainedHR = true
            }
            if strava[i].maxHeartRate == nil, let v = hw.maxHeartRate {
                strava[i].maxHeartRate = v
                gainedHR = true
            }
            if strava[i].calories == 0, hw.calories > 0 { strava[i].calories = hw.calories }
            if gainedHR { matched += 1 }
        }
        return matched
    }

    /// Merge Health workouts into the Strava history, dropping Health entries
    /// that duplicate a Strava activity (start within 15 minutes) or an
    /// already-imported Health workout (same id).
    static func mergeWorkouts(strava: [Activity], healthWorkouts: [Activity]) -> [Activity] {
        let stravaStarts = strava.map(\.startLocal.timeIntervalSince1970)
        var seen = Set<String>()
        let unique = healthWorkouts.filter { hw in
            let t = hw.startLocal.timeIntervalSince1970
            return hw.movingTimeSeconds >= 300
                && seen.insert(hw.id).inserted
                && !stravaStarts.contains { abs($0 - t) < 900 }
        }
        return (strava + unique).sorted { $0.startLocal > $1.startLocal }
    }
}
