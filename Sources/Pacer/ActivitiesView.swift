import SwiftUI
import MapKit
import Charts

struct ActivitiesView: View {
    @EnvironmentObject var store: Store
    @State private var selected: Activity?
    @State private var query: String = ""
    @State private var sport: String = "All"
    @State private var year: String = "All"

    /// Sport types actually present, most-common first, so the picker never
    /// shows an option with zero matches.
    private var sportOptions: [String] {
        let counts = Dictionary(grouping: store.activities, by: \.sportType).mapValues(\.count)
        return ["All"] + counts.keys.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }
    }

    private var yearOptions: [String] {
        let years = Set(store.activities.map { Calendar.current.component(.year, from: $0.startLocal) })
        return ["All"] + years.sorted(by: >).map(String.init)
    }

    private var filtered: [Activity] {
        store.activities.filter { act in
            (sport == "All" || act.sportType == sport)
                && (year == "All" || String(Calendar.current.component(.year, from: act.startLocal)) == year)
                && (query.isEmpty || act.name.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        HStack(spacing: Theme.gap) {
            // List
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.chalkDim)
                    TextField("Search by name…", text: $query)
                        .textFieldStyle(.plain)
                        .font(Theme.body(12.5))
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.chalkDim)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 7))

                HStack(spacing: 6) {
                    filterMenu(selection: $sport, options: sportOptions)
                    filterMenu(selection: $year, options: yearOptions)
                }

                CarbideScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filtered) { act in
                            row(act)
                        }
                        if filtered.isEmpty {
                            Text("No activities match.")
                                .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                                .padding(.top, 20)
                        }
                    }
                }
            }
            .frame(width: 340)

            // Detail
            Group {
                if let act = selected ?? filtered.first {
                    ActivityDetail(activity: act, analytics: store.analytics)
                } else {
                    TrackCard { Text("Select an activity").foregroundStyle(Theme.chalkDim) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .pacerPage(title: "Activities", subtitle: "\(filtered.count) of \(store.activities.count) in the log")
    }

    private func filterMenu(selection: Binding<String>, options: [String]) -> some View {
        Menu {
            ForEach(options, id: \.self) { opt in
                Button {
                    selection.wrappedValue = opt
                } label: {
                    if selection.wrappedValue == opt { Label(opt, systemImage: "checkmark") } else { Text(opt) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selection.wrappedValue)
                    .font(Theme.body(11.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(selection.wrappedValue == "All" ? Theme.chalkDim : Theme.chalk)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func row(_ act: Activity) -> some View {
        let isSelected = (selected ?? filtered.first)?.id == act.id
        return Button {
            selected = act
        } label: {
            HStack(spacing: 10) {
                Rectangle()
                    .fill(act.isRun ? Theme.track : Theme.chalkDim.opacity(0.4))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(act.name)
                        .font(Theme.body(13, weight: .medium))
                        .foregroundStyle(Theme.chalk)
                        .lineLimit(1)
                    Text("\(Fmt.day.string(from: act.startLocal)) · \(Fmt.time.string(from: act.startLocal))")
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.chalkDim)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.miles(act.distanceMiles) + " mi")
                        .font(Theme.mono(12)).foregroundStyle(Theme.chalk)
                    Text(Fmt.duration(act.movingTimeSeconds))
                        .font(Theme.mono(11)).foregroundStyle(Theme.chalkDim)
                }
            }
            .padding(.vertical, 8).padding(.horizontal, 10)
            .background(isSelected ? Theme.lane : Theme.sublayer,
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelected ? Theme.track.opacity(0.5) : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Detail

struct ActivityDetail: View {
    var activity: Activity
    var analytics: Analytics
    @EnvironmentObject var store: Store

    var body: some View {
        // No page-level ScrollView: the header takes its natural size, and
        // the route map stretches to fill whatever's left — so a ride with
        // no splits/HR data doesn't leave a big empty gap below the map.
        VStack(alignment: .leading, spacing: Theme.gap) {
            TrackCard {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        SportChip(sport: activity.sportType)
                        Text(activity.name)
                            .font(Theme.display(24))
                            .foregroundStyle(Theme.chalk)
                        Text(Fmt.day.string(from: activity.startLocal) + " · " + Fmt.time.string(from: activity.startLocal))
                            .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                        if !activity.description.isEmpty {
                            Text(activity.description)
                                .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                                .padding(.top, 2)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        if activity.prCount > 0 {
                            Text("\(activity.prCount) PR\(activity.prCount > 1 ? "s" : "")")
                                .font(Theme.condensed(12)).tracking(1.5)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Theme.gold.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(Theme.gold)
                        }
                        ShareButton(filename: "Pacer - \(activity.name)",
                                    previewTitle: activity.name,
                                    makeImage: { ShareCard.image(for: activity) })
                            .id(activity.id)
                    }
                }
                Rectangle().fill(Theme.hairline).frame(height: 1)
                HStack(spacing: 10) {
                    StatBlock(value: Fmt.miles(activity.distanceMiles, decimals: 2), label: "Miles", size: 19)
                    StatBlock(value: Fmt.duration(activity.movingTimeSeconds), label: "Time", size: 19)
                    if activity.isRide, let mph = activity.averageSpeedMph {
                        StatBlock(value: String(format: "%.1f", mph), label: "MPH", size: 19)
                    } else {
                        StatBlock(value: Fmt.pace(activity.paceSecondsPerMile), label: "Pace /mi", size: 19)
                    }
                    StatBlock(value: "\(activity.elevationGainFeet)", label: "Climb · ft", size: 19)
                    if activity.calories > 0 {
                        StatBlock(value: "\(activity.calories)", label: "Calories", size: 19)
                    }
                    if let hr = activity.averageHeartRate {
                        StatBlock(value: "\(Int(hr))", label: "Avg HR", size: 19)
                    }
                    if let temp = activity.temperatureF {
                        StatBlock(value: "\(Int(temp))°", label: "Weather", sub: WeatherService.note(forF: temp), size: 19)
                    }
                    StatBlock(value: String(format: "%.0f", analytics.load(for: activity)), label: "Load", size: 19)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if !activity.polyline.isEmpty {
                TrackCard(title: "Route") {
                    RouteMap(polyline: activity.polyline)
                }
                .frame(maxHeight: .infinity)
            }

            if let hr = activity.hrSeries, hr.count > 5 {
                TrackCard(title: "Heart Rate",
                          accessory: heartAccessory) {
                    HeartRateChart(series: hr, durationSeconds: activity.movingTimeSeconds)
                }
                .frame(height: 190)
            }

            if !activity.splits.isEmpty {
                TrackCard(title: "Mile Splits") {
                    CarbideScrollView(axis: .horizontal) {
                        SplitsBars(splits: activity.splits)
                    }
                }
                .frame(height: 170)
            }
        }
    }

    private var heartAccessory: String? {
        guard let avg = activity.averageHeartRate else { return nil }
        var s = "avg \(Int(avg))"
        if let mx = activity.maxHeartRate { s += " · max \(Int(mx))" }
        return s + " bpm · Apple Health"
    }

}

// MARK: - Real map with the route overlaid

/// The route on a Carbide-styled map: Apple's dark tiles pushed to pure
/// monochrome (desaturated, darkened) so the map reads as another instrument
/// panel, with the run as the one white line on it.
struct RouteMap: View {
    var polyline: String

    var body: some View {
        let pts = Polyline.decode(polyline).map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
        if pts.count > 1 {
            Map(initialPosition: .region(region(for: pts)), interactionModes: [.zoom, .pan]) {
                MapPolyline(coordinates: pts)
                    .stroke(Theme.track, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                Annotation("", coordinate: pts.first!) {
                    Rectangle().fill(Theme.track).frame(width: 8, height: 8)
                        .overlay(Rectangle().strokeBorder(.black.opacity(0.6), lineWidth: 1))
                }
                Annotation("", coordinate: pts.last!) {
                    Rectangle().fill(Color.black).frame(width: 8, height: 8)
                        .overlay(Rectangle().strokeBorder(Theme.track, lineWidth: 1.5))
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
            .mapControlVisibility(.hidden)
            .grayscale(1)
            .contrast(1.08)
            .brightness(-0.04)
            .overlay(
                // Edge vignette so the tiles sink into the card instead of
                // ending at a hard bright seam.
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(Theme.chalk.opacity(0.12), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .overlay(CornerBrackets())
        } else {
            Text("No route recorded")
                .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func region(for pts: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let lats = pts.map(\.latitude), lons = pts.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2,
                                            longitude: (lons.min()! + lons.max()!) / 2)
        return MKCoordinateRegion(center: center, span: MKCoordinateSpan(
            latitudeDelta: max(0.005, (lats.max()! - lats.min()!) * 1.35),
            longitudeDelta: max(0.005, (lons.max()! - lons.min()!) * 1.35)))
    }
}

// MARK: - Heart-rate chart (hover for exact bpm)

struct HeartRateChart: View {
    var series: [Double]
    var durationSeconds: Int
    var chartHeight: CGFloat? = nil
    @State private var hoverIndex: Int?

    private var points: [(idx: Int, minute: Double, bpm: Double)] {
        let step = Double(durationSeconds) / 60 / Double(max(1, series.count - 1))
        return series.enumerated().map { ($0.offset, Double($0.offset) * step, $0.element) }
    }

    var body: some View {
        Chart(points, id: \.idx) { p in
            AreaMark(x: .value("Min", p.minute), y: .value("BPM", p.bpm))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(LinearGradient(colors: [Theme.track.opacity(0.35), .clear],
                                                startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("Min", p.minute), y: .value("BPM", p.bpm))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(Theme.track)
                .lineStyle(StrokeStyle(lineWidth: 2))
            if let h = hoverIndex, h == p.idx {
                RuleMark(x: .value("Min", p.minute))
                    .foregroundStyle(Theme.chalk.opacity(0.25))
                PointMark(x: .value("Min", p.minute), y: .value("BPM", p.bpm))
                    .foregroundStyle(Theme.chalk)
                    .annotation(position: .top) {
                        Text("\(Int(p.bpm)) bpm · \(Int(p.minute))′")
                            .font(Theme.mono(10.5))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.lane, in: RoundedRectangle(cornerRadius: 5))
                            .foregroundStyle(Theme.chalk)
                    }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false), type: nil)
        .chartYAxis { AxisMarks { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel().foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
        .chartXAxis { AxisMarks { AxisValueLabel().foregroundStyle(Theme.chalkDim).font(Theme.mono(10)) } }
        .frame(height: chartHeight ?? 160)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            let origin = geo[proxy.plotFrame!].origin
                            if let minute: Double = proxy.value(atX: location.x - origin.x) {
                                hoverIndex = points.min(by: { abs($0.minute - minute) < abs($1.minute - minute) })?.idx
                            }
                        case .ended:
                            hoverIndex = nil
                        }
                    }
            }
        }
    }
}

// MARK: - Splits

struct SplitsBars: View {
    var splits: [Activity.Split]

    var body: some View {
        let fastest = splits.map(\.seconds).min() ?? 1
        let slowest = splits.map(\.seconds).max() ?? 1
        VStack(spacing: 5) {
            ForEach(splits, id: \.mile) { s in
                HStack(spacing: 10) {
                    Text("\(s.mile)")
                        .font(Theme.mono(11)).foregroundStyle(Theme.chalkDim)
                        .frame(width: 22, alignment: .trailing)
                    GeometryReader { geo in
                        let frac = slowest > 0 ? s.seconds / slowest : 0
                        RoundedRectangle(cornerRadius: 3)
                            .fill(s.seconds == fastest
                                  ? AnyShapeStyle(LinearGradient(colors: [Theme.trackDeep, Theme.track], startPoint: .leading, endPoint: .trailing))
                                  : AnyShapeStyle(Theme.lane))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.chalk.opacity(0.07)))
                            .frame(width: max(30, geo.size.width * frac))
                    }
                    .frame(height: 18)
                    Text(Fmt.duration(Int(s.seconds)))
                        .font(Theme.mono(12))
                        .foregroundStyle(s.seconds == fastest ? Theme.chalk : Theme.chalkDim)
                        .frame(width: 46, alignment: .trailing)
                    Text(s.averageHeartRate.map { "\(Int($0)) bpm" } ?? "")
                        .font(Theme.mono(10)).foregroundStyle(Theme.chalkDim.opacity(0.7))
                        .frame(width: 56, alignment: .trailing)
                }
            }
        }
    }
}

/// Google encoded-polyline decoder.
enum Polyline {
    static func decode(_ str: String) -> [(Double, Double)] {
        var points: [(Double, Double)] = []
        var lat = 0, lon = 0
        var idx = str.startIndex
        func next() -> Int? {
            var result = 0, shift = 0
            while idx < str.endIndex {
                let c = Int(str[idx].asciiValue ?? 63) - 63
                idx = str.index(after: idx)
                result |= (c & 0x1F) << shift
                shift += 5
                if c < 0x20 {
                    return (result & 1) != 0 ? ~(result >> 1) : result >> 1
                }
            }
            return nil
        }
        while idx < str.endIndex {
            guard let dLat = next(), let dLon = next() else { break }
            lat += dLat; lon += dLon
            points.append((Double(lat) / 1e5, Double(lon) / 1e5))
        }
        return points
    }
}
