import Foundation

// MARK: - Activity

/// One workout, normalized from Strava or an Apple Health import.
struct Activity: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var sportType: String            // "Run", "Ride", "Walk", ...
    var startLocal: Date
    var distanceMiles: Double
    var movingTimeSeconds: Int
    var elevationGainFeet: Int
    var calories: Int
    var averageHeartRate: Double?    // bpm, when known
    var maxHeartRate: Double?
    var prCount: Int
    var description: String
    var polyline: String             // encoded route polyline ("" if none)
    var splits: [Split]              // per-mile splits when synced from Strava
    var source: Source
    /// Downsampled heart-rate curve (bpm) across the activity, from an
    /// Apple Health import. Optional so pre-existing JSON still decodes.
    var hrSeries: [Double]? = nil
    /// Historical temperature (°F) at the run's start location/time, fetched
    /// lazily from a free weather API. Optional so old JSON still decodes.
    var temperatureF: Double? = nil

    enum Source: String, Codable { case strava, health }

    struct Split: Codable, Hashable {
        var mile: Int                // 1-based
        var seconds: Double          // moving time for this split
        var elevationFeet: Double
        var averageHeartRate: Double?
    }

    var isRun: Bool { sportType.localizedCaseInsensitiveContains("run") }
    var isRide: Bool {
        sportType.localizedCaseInsensitiveContains("ride") ||
        sportType.localizedCaseInsensitiveContains("bike") ||
        sportType.localizedCaseInsensitiveContains("cycl")
    }

    /// Seconds per mile; nil for zero-distance activities and rides (which
    /// use mph instead — minutes-per-mile isn't a meaningful cycling unit).
    var paceSecondsPerMile: Double? {
        guard distanceMiles > 0.05, !isRide else { return nil }
        return Double(movingTimeSeconds) / distanceMiles
    }

    /// Average speed in mph; nil for zero-duration activities.
    var averageSpeedMph: Double? {
        guard movingTimeSeconds > 0 else { return nil }
        return distanceMiles / (Double(movingTimeSeconds) / 3600)
    }
}

// MARK: - Health metrics

/// A dated scalar sample imported from an Apple Health export.
struct HealthSample: Codable, Hashable {
    var date: Date
    var value: Double
}

struct HealthData: Codable {
    var vo2Max: [HealthSample] = []          // ml/kg/min ("Cardio Fitness")
    var restingHeartRate: [HealthSample] = [] // bpm (true RHR or daily-min proxy)
    var bodyMassPounds: [HealthSample] = []
    /// Hours slept per night, dated by wake-up morning.
    /// Optional so health.json files from before sleep support still decode.
    var sleepHours: [HealthSample]? = nil
    /// Heart-rate variability (SDNN, ms) — only available from richer markdown
    /// exports. Higher is generally better-recovered.
    var hrvMs: [HealthSample]? = nil
    /// Overnight respiratory rate (breaths/min), also markdown-export only.
    var respiratoryRate: [HealthSample]? = nil
    var workoutsImported: Int = 0
    var lastImport: Date?

    var latestVO2Max: HealthSample? { vo2Max.max(by: { $0.date < $1.date }) }
    var latestRestingHR: HealthSample? { restingHeartRate.max(by: { $0.date < $1.date }) }
    var nights: [HealthSample] { sleepHours ?? [] }
    var latestSleep: HealthSample? { nights.max(by: { $0.date < $1.date }) }
    var hrv: [HealthSample] { hrvMs ?? [] }
    var latestHRV: HealthSample? { hrv.max(by: { $0.date < $1.date }) }
    var respirations: [HealthSample] { respiratoryRate ?? [] }
    var latestRespiratoryRate: HealthSample? { respirations.max(by: { $0.date < $1.date }) }

    /// Simple recovery read from HRV vs. its own 7-sample baseline (higher =
    /// better recovered), falling back to sleep if HRV isn't available.
    var recoveryVerdict: (label: String, good: Bool)? { recoveryVerdict(asOf: Date()) }

    /// Same recovery logic, but as it would have read on any past day — only
    /// using HRV/sleep readings up to and including that day. Powers the
    /// Daily Deep-Dive's historical cross-reference.
    func recoveryVerdict(asOf date: Date) -> (label: String, good: Bool)? {
        let recentHRV = hrv.filter { $0.date <= date }.sorted { $0.date > $1.date }
        if recentHRV.count >= 2 {
            let latest = recentHRV[0].value
            let baseline = recentHRV.dropFirst().prefix(7)
            let avg = baseline.map(\.value).reduce(0, +) / Double(max(1, baseline.count))
            if avg > 0 {
                let delta = (latest - avg) / avg
                if delta >= -0.1 { return ("Recovered", true) }
                if delta >= -0.25 { return ("Compromised", false) }
                return ("Under-recovered", false)
            }
        }
        if let sleep = nights.filter({ $0.date <= date }).max(by: { $0.date < $1.date })?.value {
            return sleep >= 7 ? ("Recovered", true) : ("Under-recovered", false)
        }
        return nil
    }
}

// MARK: - Personal records

struct PersonalRecord: Identifiable, Hashable {
    var id: String { label }
    var label: String                // "Fastest Mile", "Longest Run", ...
    var value: String                // formatted
    var activityID: String
    var activityName: String
    var date: Date
}

// MARK: - Training plan

enum RaceDistance: String, CaseIterable, Codable, Identifiable {
    case fiveK = "5K", tenK = "10K", half = "Half Marathon", marathon = "Marathon"
    var id: String { rawValue }
    var miles: Double {
        switch self {
        case .fiveK: 3.107
        case .tenK: 6.214
        case .half: 13.109
        case .marathon: 26.219
        }
    }
    /// Weekly peak volume multiplier relative to race distance.
    var peakWeeklyMiles: Double {
        switch self {
        case .fiveK: 25
        case .tenK: 32
        case .half: 40
        case .marathon: 50
        }
    }
}

// MARK: - Formatting helpers

enum Fmt {
    static func duration(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "8:04 /mi" from seconds-per-mile.
    static func pace(_ secPerMile: Double?) -> String {
        guard let sp = secPerMile, sp.isFinite, sp > 0 else { return "—" }
        let m = Int(sp) / 60, s = Int(sp) % 60
        return String(format: "%d:%02d", m, s)
    }

    static func miles(_ v: Double, decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f", v)
    }

    static let day: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE, MMM d"; return f
    }()
    static let shortDay: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMM d"; return f
    }()
    static let weekday: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE"; return f
    }()
    static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f
    }()
}
