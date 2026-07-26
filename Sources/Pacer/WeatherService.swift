import Foundation
import CoreLocation

/// Historical weather at a run's start location and time, via Open-Meteo's
/// free archive API (no key, no account, no cost). Used to give the coach
/// context like "that pace in 90°F heat was harder than it looks."
enum WeatherService {

    /// Fetches the temperature (°F) closest to `date` at `coordinate`.
    /// Returns nil on any failure — weather is a nice-to-have, never a
    /// blocker — and for very recent dates the archive may not have
    /// reanalysis data yet (typically a few days' lag).
    static func fetchTemperatureF(at coordinate: (lat: Double, lon: Double), date: Date) async -> Double? {
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let day = dayFormatter.string(from: date)

        var comps = URLComponents(string: "https://archive-api.open-meteo.com/v1/archive")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(coordinate.lat)),
            URLQueryItem(name: "longitude", value: String(coordinate.lon)),
            URLQueryItem(name: "start_date", value: day),
            URLQueryItem(name: "end_date", value: day),
            URLQueryItem(name: "hourly", value: "temperature_2m"),
            URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        guard let url = comps.url else { return nil }

        struct Response: Decodable {
            struct Hourly: Decodable { var time: [String]; var temperature_2m: [Double?] }
            var hourly: Hourly
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let resp = try JSONDecoder().decode(Response.self, from: data)
            let targetHour = Calendar.current.component(.hour, from: date)
            for (i, t) in resp.hourly.time.enumerated() {
                // time looks like "2026-07-16T14:00"
                guard t.hasPrefix(day), let hourStr = t.split(separator: "T").last,
                      let hh = Int(hourStr.prefix(2)) else { continue }
                if hh == targetHour { return resp.hourly.temperature_2m[i] }
            }
            return resp.hourly.temperature_2m.compactMap { $0 }.first
        } catch {
            return nil
        }
    }

    /// Today's daytime peak temperature (°F) at `coordinate`, from Open-Meteo's
    /// forecast API — same free service as the archive, different endpoint.
    /// Used to give the coach's daily line weather awareness. Nil on failure.
    static func fetchTodayPeakF(at coordinate: (lat: Double, lon: Double)) async -> Double? {
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(coordinate.lat)),
            URLQueryItem(name: "longitude", value: String(coordinate.lon)),
            URLQueryItem(name: "hourly", value: "temperature_2m"),
            URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        guard let url = comps.url else { return nil }

        struct Response: Decodable {
            struct Hourly: Decodable { var time: [String]; var temperature_2m: [Double?] }
            var hourly: Hourly
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let resp = try JSONDecoder().decode(Response.self, from: data)
            // Peak over the running hours of the day (6:00–21:00).
            let temps = zip(resp.hourly.time, resp.hourly.temperature_2m).compactMap { t, temp -> Double? in
                guard let hourStr = t.split(separator: "T").last, let hh = Int(hourStr.prefix(2)),
                      (6...21).contains(hh) else { return nil }
                return temp
            }
            return temps.max()
        } catch {
            return nil
        }
    }

    /// First coordinate along an encoded polyline, if any.
    static func startCoordinate(polyline: String) -> (lat: Double, lon: Double)? {
        guard let first = Polyline.decode(polyline).first else { return nil }
        return (first.0, first.1)
    }

    /// Plain-language heat/cold note for coaching prompts.
    static func note(forF temperature: Double) -> String {
        switch temperature {
        case ..<20: return "brutally cold"
        case ..<35: return "cold"
        case ..<55: return "cool"
        case ..<70: return "mild"
        case ..<82: return "warm"
        case ..<90: return "hot"
        default: return "extreme heat"
        }
    }
}
