import SwiftUI
import AppKit

/// Carbide-styled shareable images: one run, or one week, rendered to a
/// fixed-size PNG and handed to the system share sheet. Everything here is
/// drawn from data already on screen elsewhere — no new state, just a
/// different, exportable presentation of it.
enum ShareCard {
    static let size = CGSize(width: 1080, height: 1350)

    @MainActor
    static func image(for activity: Activity) -> NSImage? {
        render(RunCardContent(activity: activity))
    }

    @MainActor
    static func image(forWeek week: Analytics.WeekSummary, goalMiles: Double, weekStreak: Int) -> NSImage? {
        render(WeekCardContent(week: week, goalMiles: goalMiles, weekStreak: weekStreak))
    }

    @MainActor
    private static func render<V: View>(_ content: V) -> NSImage? {
        let renderer = ImageRenderer(content: content.frame(width: size.width, height: size.height))
        renderer.scale = 2
        return renderer.nsImage
    }
}

/// Renders its card lazily on first appearance, then swaps in a real
/// `ShareLink` — so the button never needs a second tap to "wake up".
struct ShareButton: View {
    var filename: String
    var previewTitle: String
    var makeImage: () -> NSImage?

    @State private var url: URL?
    @State private var thumbnail: NSImage?

    var body: some View {
        Group {
            if let url, let thumbnail {
                ShareLink(item: url, preview: SharePreview(previewTitle, image: Image(nsImage: thumbnail))) {
                    label(ready: true)
                }
            } else {
                label(ready: false)
            }
        }
        .buttonStyle(.plain)
        .task { prepare() }
    }

    private func label(ready: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 11, weight: .semibold))
            Text("Share")
        }
        .font(Theme.body(12, weight: .medium))
        .foregroundStyle(ready ? Theme.chalk : Theme.chalkDim.opacity(0.4))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.lane, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.chalk.opacity(0.12)))
    }

    private func prepare() {
        guard url == nil, let img = makeImage() else { return }
        thumbnail = img
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(filename)
            .appendingPathExtension("png")
        try? png.write(to: dest)
        url = dest
    }
}

// MARK: - Shared card chrome

private struct CardScaffold<Content: View>: View {
    var kicker: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("PACER")
                        .font(Theme.display(34))
                        .foregroundStyle(Theme.chalk)
                        .tracking(4)
                    Rectangle().fill(Theme.track).frame(width: 42, height: 4).padding(.top, 3)
                }
                Spacer()
                Text("/ " + kicker.uppercased())
                    .font(Theme.mono(15))
                    .tracking(2)
                    .foregroundStyle(Theme.chalkDim)
            }
            .padding(.bottom, 46)

            content

            Spacer(minLength: 0)
        }
        .padding(48)
        .frame(width: ShareCard.size.width, height: ShareCard.size.height, alignment: .topLeading)
        .background(Theme.asphalt)
        .overlay(CardCornerBrackets())
    }
}

/// A larger-scale copy of `CornerBrackets`, sized for a 1080pt export instead
/// of a small on-screen card.
private struct CardCornerBrackets: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height, l: CGFloat = 30, inset: CGFloat = 18
            Path { p in
                p.move(to: .init(x: inset, y: inset + l)); p.addLine(to: .init(x: inset, y: inset)); p.addLine(to: .init(x: inset + l, y: inset))
                p.move(to: .init(x: w - inset - l, y: inset)); p.addLine(to: .init(x: w - inset, y: inset)); p.addLine(to: .init(x: w - inset, y: inset + l))
                p.move(to: .init(x: w - inset, y: h - inset - l)); p.addLine(to: .init(x: w - inset, y: h - inset)); p.addLine(to: .init(x: w - inset - l, y: h - inset))
                p.move(to: .init(x: inset + l, y: h - inset)); p.addLine(to: .init(x: inset, y: h - inset)); p.addLine(to: .init(x: inset, y: h - inset - l))
            }
            .stroke(Theme.chalk.opacity(0.4), lineWidth: 2.5)
        }
        .allowsHitTesting(false)
    }
}

private func cardStat(_ value: String, _ label: String, color: Color = Theme.chalk) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(value)
            .font(Theme.stat(46))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        Text(label.uppercased())
            .font(Theme.condensed(17))
            .tracking(2.2)
            .foregroundStyle(Theme.chalkDim)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
}

// MARK: - Run card

private struct RunCardContent: View {
    var activity: Activity

    private var routePoints: [CGPoint] {
        Polyline.decode(activity.polyline).map { CGPoint(x: $0.1, y: $0.0) } // (lon, lat)
    }

    var body: some View {
        CardScaffold(kicker: "Run Summary") {
            VStack(alignment: .leading, spacing: 8) {
                Text(activity.name)
                    .font(Theme.display(52))
                    .foregroundStyle(Theme.chalk)
                Text(Fmt.day.string(from: activity.startLocal).uppercased() + " · " + Fmt.time.string(from: activity.startLocal))
                    .font(Theme.mono(16))
                    .tracking(1.5)
                    .foregroundStyle(Theme.chalkDim)
            }
            .padding(.bottom, 36)

            if routePoints.count > 2 {
                RouteSilhouette(points: routePoints)
                    .frame(height: 340)
                    .padding(.bottom, 40)
            }

            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.bottom, 32)

            VStack(spacing: 28) {
                HStack(spacing: 0) {
                    cardStat(Fmt.miles(activity.distanceMiles, decimals: 2), "Miles", color: Theme.track)
                    cardStat(Fmt.duration(activity.movingTimeSeconds), "Time")
                }
                HStack(spacing: 0) {
                    if activity.isRide, let mph = activity.averageSpeedMph {
                        cardStat(String(format: "%.1f", mph), "MPH")
                    } else {
                        cardStat(Fmt.pace(activity.paceSecondsPerMile), "Pace /mi")
                    }
                    cardStat("\(activity.elevationGainFeet)", "Climb · ft")
                }
            }
        }
    }
}

/// A minimal aspect-fit outline of the route, drawn from raw lat/lon —
/// no map tiles, just the shape, monochrome, matching everything else.
private struct RouteSilhouette: View {
    var points: [CGPoint]

    var body: some View {
        GeometryReader { geo in
            let xs = points.map(\.x), ys = points.map(\.y)
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            let spanX = max(maxX - minX, 0.0001), spanY = max(maxY - minY, 0.0001)
            let scale = min(geo.size.width / spanX, geo.size.height / spanY) * 0.86
            let w = spanX * scale, h = spanY * scale
            let offsetX = (geo.size.width - w) / 2, offsetY = (geo.size.height - h) / 2

            Path { p in
                for (i, pt) in points.enumerated() {
                    let x = (pt.x - minX) * scale + offsetX
                    let y = geo.size.height - ((pt.y - minY) * scale + offsetY) // flip: lat increases upward
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(Theme.track, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Week card

private struct WeekCardContent: View {
    var week: Analytics.WeekSummary
    var goalMiles: Double
    var weekStreak: Int

    var body: some View {
        CardScaffold(kicker: "Week Summary") {
            VStack(alignment: .leading, spacing: 8) {
                Text(Fmt.shortDay.string(from: week.weekStart) + " — " + Fmt.shortDay.string(from: weekEnd))
                    .font(Theme.mono(16)).tracking(1.5).foregroundStyle(Theme.chalkDim)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Fmt.miles(week.runMiles))
                        .font(Theme.display(64)).foregroundStyle(Theme.chalk)
                    Text("/ \(Int(goalMiles)) MI GOAL")
                        .font(Theme.mono(18)).tracking(1.5).foregroundStyle(Theme.chalkDim)
                }
            }
            .padding(.bottom, 30)

            OvalGauge(miles: week.runMiles, goal: goalMiles)
                .frame(height: 280)
                .padding(.bottom, 40)

            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.bottom, 32)

            VStack(spacing: 28) {
                HStack(spacing: 0) {
                    cardStat("\(week.runCount)", "Runs", color: Theme.track)
                    cardStat(Fmt.duration(week.seconds), "Time")
                }
                HStack(spacing: 0) {
                    cardStat("\(week.elevationFeet)", "Climb · ft")
                    cardStat("\(weekStreak)", "Week Streak", color: Theme.gold)
                }
            }
        }
    }

    private var weekEnd: Date {
        Calendar.current.date(byAdding: .day, value: 6, to: week.weekStart) ?? week.weekStart
    }
}
