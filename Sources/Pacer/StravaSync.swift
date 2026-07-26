import Foundation

/// Syncs activity history straight from the Strava API, reusing the
/// refresh token BeamBoard's setup flow already saved
/// (~/Library/Application Support/BeamBoard/strava_auth.json).
actor StravaSync {
    struct Auth: Codable {
        var client_id: String
        var client_secret: String
        var refresh_token: String
    }

    enum SyncError: LocalizedError {
        case noAuth, tokenRefreshFailed, apiError(String)
        var errorDescription: String? {
            switch self {
            case .noAuth:
                return "No Strava connection found. Run BeamBoard's Strava setup once, then sync again."
            case .tokenRefreshFailed:
                return "Strava sign-in expired. Re-run BeamBoard's Strava setup to reconnect."
            case .apiError(let s):
                return "Strava error: \(s)"
            }
        }
    }

    static let authURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/BeamBoard/strava_auth.json")

    static var isConnected: Bool { FileManager.default.fileExists(atPath: authURL.path) }

    private let api = "https://www.strava.com/api/v3"

    // MARK: - Token

    private func accessToken() async throws -> String {
        guard let data = try? Data(contentsOf: Self.authURL),
              var auth = try? JSONDecoder().decode(Auth.self, from: data) else {
            throw SyncError.noAuth
        }
        var req = URLRequest(url: URL(string: "https://www.strava.com/oauth/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = [
            "client_id=\(auth.client_id)",
            "client_secret=\(auth.client_secret)",
            "refresh_token=\(auth.refresh_token)",
            "grant_type=refresh_token",
        ].joined(separator: "&").data(using: .utf8)

        let (body, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let token = json["access_token"] as? String else {
            throw SyncError.tokenRefreshFailed
        }
        if let newRefresh = json["refresh_token"] as? String, newRefresh != auth.refresh_token {
            auth.refresh_token = newRefresh
            try? JSONEncoder().encode(auth).write(to: Self.authURL)
        }
        return token
    }

    private func getJSON(_ path: String, token: String) async throws -> Any {
        var req = URLRequest(url: URL(string: api + path)!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw SyncError.apiError("HTTP \(code) on \(path)") }
        return try JSONSerialization.jsonObject(with: data)
    }

    // MARK: - Sync

    /// Fetch up to `maxActivities` recent activities — the default reaches
    /// years back so year-over-year comparisons are honest. List pages are
    /// cheap (100 summaries per request); detail calls (splits, heart rate,
    /// calories) are budgeted to stay well inside rate limits, and previously
    /// synced details are reused via `known`.
    func fetchActivities(known: [String: Activity], maxActivities: Int = 2000,
                         detailBudget: Int = 25,
                         progress: @escaping @Sendable (String) -> Void) async throws -> [Activity] {
        let token = try await accessToken()
        var summaries: [[String: Any]] = []
        var page = 1
        while summaries.count < maxActivities {
            progress("Fetching activity list — page \(page)…")
            guard let batch = try await getJSON("/athlete/activities?per_page=100&page=\(page)", token: token)
                as? [[String: Any]] else { break }
            summaries.append(contentsOf: batch)
            if batch.count < 100 { break }
            page += 1
        }
        summaries = Array(summaries.prefix(maxActivities))

        var out: [Activity] = []
        var budget = detailBudget
        for (i, s) in summaries.enumerated() {
            guard let idNum = s["id"] else { continue }
            let id = "\(idNum)"
            var activity = parseSummary(s, id: id)

            if let existing = known[id], !existing.splits.isEmpty || existing.calories > 0 {
                // Keep detail fields we already paid for.
                activity.splits = existing.splits
                activity.calories = max(activity.calories, existing.calories)
                activity.averageHeartRate = activity.averageHeartRate ?? existing.averageHeartRate
                activity.maxHeartRate = activity.maxHeartRate ?? existing.maxHeartRate
                activity.description = existing.description.isEmpty ? activity.description : existing.description
            } else if budget > 0, activity.isRun {
                budget -= 1
                progress("Fetching splits \(i + 1)/\(min(summaries.count, detailBudget))…")
                if let detail = try? await getJSON("/activities/\(id)", token: token) as? [String: Any] {
                    applyDetail(detail, to: &activity)
                }
            }
            out.append(activity)
        }
        progress("Synced \(out.count) activities.")
        return out
    }

    // MARK: - Parsing

    private func parseSummary(_ s: [String: Any], id: String) -> Activity {
        let startLocal = (s["start_date_local"] as? String).flatMap(Self.parseISO) ?? Date()
        return Activity(
            id: id,
            name: s["name"] as? String ?? "Workout",
            sportType: s["sport_type"] as? String ?? s["type"] as? String ?? "Workout",
            startLocal: startLocal,
            distanceMiles: (s["distance"] as? Double ?? 0) / 1609.344,
            movingTimeSeconds: s["moving_time"] as? Int ?? 0,
            elevationGainFeet: Int(((s["total_elevation_gain"] as? Double) ?? 0) * 3.28084),
            calories: 0,
            averageHeartRate: s["average_heartrate"] as? Double,
            maxHeartRate: s["max_heartrate"] as? Double,
            prCount: s["pr_count"] as? Int ?? 0,
            description: "",
            polyline: ((s["map"] as? [String: Any])?["summary_polyline"] as? String) ?? "",
            splits: [],
            source: .strava
        )
    }

    private func applyDetail(_ d: [String: Any], to activity: inout Activity) {
        activity.calories = Int((d["calories"] as? Double) ?? 0)
        activity.description = d["description"] as? String ?? ""
        if let poly = (d["map"] as? [String: Any])?["polyline"] as? String, !poly.isEmpty {
            activity.polyline = poly
        }
        if let splits = d["splits_standard"] as? [[String: Any]] {
            activity.splits = splits.enumerated().compactMap { i, s in
                guard let time = s["moving_time"] as? Double ?? (s["moving_time"] as? Int).map(Double.init)
                else { return nil }
                // Skip trailing partial splits shorter than a tenth of a mile.
                let dist = (s["distance"] as? Double ?? 0) / 1609.344
                guard dist > 0.1 else { return nil }
                // Normalize partial last mile to full-mile pace for comparability.
                let normalized = dist < 0.95 ? time / dist : time
                return Activity.Split(
                    mile: i + 1,
                    seconds: normalized,
                    elevationFeet: ((s["elevation_difference"] as? Double) ?? 0) * 3.28084,
                    averageHeartRate: s["average_heartrate"] as? Double
                )
            }
        }
    }

    static func parseISO(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: s.replacingOccurrences(of: "Z", with: ""))
    }
}
