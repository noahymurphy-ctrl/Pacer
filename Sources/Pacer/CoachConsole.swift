import SwiftUI

/// COACH — the machine voice of Pacer. One job: at every launch, a local
/// model (Ollama, gemma3) writes a single motivational line and it types out
/// on the dashboard strip behind a blinking block cursor. One request, then
/// `keep_alive: 0` tells Ollama to unload the model immediately, so nothing
/// sits in RAM after the line is written.
///
/// Streaming and typing are decoupled on purpose: Ollama delivers tokens in
/// bursts, so raw streaming reads as stutter. Tokens land in a buffer and a
/// fixed-cadence loop reveals one character at a time.
@MainActor
final class Coach: ObservableObject {
    @Published var typed = ""
    @Published var lineDone = false

    private var buffer: [Character] = []
    private var streamDone = false
    private var started = false

    private static let fallbacks = [
        "The plan does not care how you feel at mile one.",
        "Nobody is coming to run it for you.",
        "Consistency is the only talent you control.",
        "Slow is fine. Stopped is a decision.",
        "The morning you skip is the one your race remembers.",
        "You are one run away from a better week.",
    ]

    func start(store: Store) {
        guard !started else { return }
        started = true
        Task { await self.streamDailyLine(store: store) }
        Task { await self.typeLoop() }
    }

    /// Today's forecast where Noah runs, as a phrase for the prompt. Waits
    /// briefly for the store to load so it can read the last run's start
    /// coordinate; returns nil fast whenever any link in that chain is missing.
    private func weatherPhrase(store: Store) async -> String? {
        for _ in 0..<10 where store.analytics.activities.isEmpty {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        guard let act = store.analytics.activities.first(where: { !$0.polyline.isEmpty }),
              let coord = WeatherService.startCoordinate(polyline: act.polyline),
              let peak = await WeatherService.fetchTodayPeakF(at: coord) else { return nil }
        return "Today's forecast where he runs is \(WeatherService.note(forF: peak)), peaking near \(Int(peak))°F."
    }

    private func streamDailyLine(store: Store) async {
        struct Chunk: Decodable { let response: String?; let done: Bool? }
        struct Payload: Encodable {
            let model = "gemma3:latest"
            let prompt: String
            let keep_alive = 0   // unload the model as soon as the line is done
        }
        let day = Date().formatted(.dateTime.weekday(.wide))
        let weather = await weatherPhrase(store: store)
        let prompt = """
        You are COACH, the boot voice of a runner's training console. \
        Write exactly one motivational line for a runner opening the console on \(day). \
        \(weather.map { $0 + " Work the weather into the line if it matters (early start for heat, layers for cold)." } ?? "") \
        Hard-edged and plainspoken, not cheesy. Maximum 14 words. \
        No quotation marks, no emoji, no preamble — output only the line.
        """
        do {
            var req = URLRequest(url: URL(string: "http://localhost:11434/api/generate")!)
            req.httpMethod = "POST"
            req.timeoutInterval = 6
            req.httpBody = try JSONEncoder().encode(Payload(prompt: prompt))
            let (bytes, _) = try await URLSession.shared.bytes(for: req)
            for try await line in bytes.lines {
                guard let c = try? JSONDecoder().decode(Chunk.self, from: Data(line.utf8)) else { continue }
                if let t = c.response, !t.isEmpty { buffer.append(contentsOf: cleaned(t)) }
                if c.done == true { break }
            }
            if typed.isEmpty && buffer.isEmpty { buffer.append(contentsOf: Self.fallbacks.randomElement()!) }
        } catch {
            if typed.isEmpty && buffer.isEmpty { buffer.append(contentsOf: Self.fallbacks.randomElement()!) }
        }
        streamDone = true
    }

    private func typeLoop() async {
        while !lineDone {
            if !buffer.isEmpty {
                typed.append(buffer.removeFirst())
                try? await Task.sleep(nanoseconds: 22_000_000)
            } else if streamDone {
                lineDone = true
            } else {
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
        }
    }

    private func cleaned(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\n", with: " ")
    }
}

/// Blinking block cursor — the standard 530 ms terminal cadence. Solid while
/// the machine is typing, blinking when it waits.
struct TerminalCursor: View {
    var active: Bool
    var size: CGFloat = 15

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.53)) { context in
            let on = Int(context.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0
            Rectangle()
                .fill(Theme.track)
                .frame(width: size * 0.52, height: size * 1.15)
                .opacity(active || on ? 1 : 0.08)
        }
    }
}

/// Dashboard strip: the coach's one-liner typing on the left, live health
/// telemetry on the right — resting HR, HRV, last night's sleep, recovery.
struct CoachStrip: View {
    @EnvironmentObject var coach: Coach
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Theme.track).frame(width: 3, height: 16)
            Text("COACH")
                .font(Theme.mono(10)).tracking(3)
                .foregroundStyle(Theme.chalkDim)
            HStack(spacing: 0) {
                Text("> ").foregroundStyle(Theme.chalkDim)
                Text(coach.typed).foregroundStyle(Theme.track)
                TerminalCursor(active: !coach.lineDone, size: 13)
                    .padding(.leading, 2)
            }
            .font(Theme.mono(13))
            .lineLimit(1)

            Spacer(minLength: 16)

            telemetry
        }
        .padding(16)
        .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.chalk.opacity(0.11), lineWidth: 1))
        .overlay(CornerBrackets())
    }

    private var telemetry: some View {
        HStack(spacing: 14) {
            if let rhr = store.health.latestRestingHR {
                readout("RHR", String(format: "%.0f", rhr.value))
            }
            if let hrv = store.health.latestHRV {
                readout("HRV", String(format: "%.0f", hrv.value))
            }
            if let sleep = store.health.latestSleep {
                readout("SLEEP", String(format: "%.1fH", sleep.value))
            }
            if let v = store.health.recoveryVerdict {
                HStack(spacing: 5) {
                    Circle().fill(v.good ? Theme.infield : Theme.track).frame(width: 6, height: 6)
                    Text(v.label.uppercased())
                        .font(Theme.mono(10)).tracking(1.5)
                        .foregroundStyle(v.good ? Theme.infield : Theme.track)
                }
            }
        }
        .lineLimit(1)
    }

    private func readout(_ label: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(Theme.mono(9.5)).tracking(1.5)
                .foregroundStyle(Theme.chalkDim.opacity(0.8))
            Text(value)
                .font(Theme.mono(11.5))
                .foregroundStyle(Theme.chalk)
        }
    }
}
