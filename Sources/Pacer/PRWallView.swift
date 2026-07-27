import SwiftUI

/// The clubhouse trophy wall: one engraved plate per standard distance,
/// each holding the best time ever recorded at it — pure #FFFFFF, the one
/// color the rest of the app reserves only for personal records.
struct PRWallView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let prs = store.analytics.distancePRs
        let byID = Dictionary(uniqueKeysWithValues: store.analytics.activities.map { ($0.id, $0) })
        Group {
            if prs.isEmpty {
                TrackCard {
                    Text("Run a distance once and it'll be engraved here — the wall fills in as your history grows.")
                        .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 30)
                }
            } else {
                CarbideScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.gap),
                                        GridItem(.flexible(), spacing: Theme.gap)],
                              spacing: Theme.gap) {
                        ForEach(Array(prs.enumerated()), id: \.element.id) { i, pr in
                            PlateCard(pr: pr, activity: byID[pr.activityID]).reveal(i)
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
        }
        .pacerPage(title: "PR Wall", subtitle: "\(prs.count) of \(Analytics.wallDistances.count) distances engraved")
    }
}

private struct PlateCard: View {
    var pr: Analytics.DistancePR
    var activity: Activity?
    @State private var hovering = false

    private var daysAgo: Int {
        Calendar.current.dateComponents([.day], from: pr.date, to: Date()).day ?? 0
    }

    private var recency: String {
        switch daysAgo {
        case 0: return "Today"
        case 1: return "Yesterday"
        default: return "\(daysAgo) days ago"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(pr.label.uppercased())
                    .font(Theme.condensed(16))
                    .tracking(2.6)
                    .foregroundStyle(Theme.chalkDim)
                Spacer()
                Text(recency.uppercased())
                    .font(Theme.mono(10))
                    .tracking(1)
                    .foregroundStyle(Theme.chalkDim.opacity(0.7))
            }
            .padding(.bottom, 14)

            Rectangle().fill(Theme.hairline).frame(height: 1)
                .padding(.bottom, 20)

            Text(Fmt.duration(Int(pr.seconds)))
                .font(Theme.stat(56))
                .foregroundStyle(Theme.gold)
                .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 1)
                .lineLimit(1)
                .minimumScaleFactor(0.5)

            Text(Fmt.pace(pr.paceSecPerMile) + " /mi average")
                .font(Theme.mono(13))
                .foregroundStyle(Theme.chalkDim)
                .padding(.top, 4)

            Spacer(minLength: 20)

            Rectangle().fill(Theme.hairline).frame(height: 1)
                .padding(.bottom, 14)

            HStack(spacing: 0) {
                detailStat(value: "\(activity?.elevationGainFeet ?? 0)", unit: "ft", label: "Climb")
                if let hr = activity?.averageHeartRate {
                    detailStat(value: String(format: "%.0f", hr), unit: "bpm", label: "Avg HR")
                }
                if let cal = activity?.calories, cal > 0 {
                    detailStat(value: "\(cal)", unit: "cal", label: "Burned")
                }
            }
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 1) {
                Text(pr.activityName)
                    .font(Theme.body(12, weight: .medium))
                    .foregroundStyle(Theme.chalk)
                    .lineLimit(1)
                Text(Fmt.shortDay.string(from: pr.date))
                    .font(Theme.body(10.5))
                    .foregroundStyle(Theme.chalkDim)
            }
        }
        .padding(22)
        .frame(minHeight: 300, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .strokeBorder(Theme.gold.opacity(hovering ? 0.4 : 0.16), lineWidth: 1)
        )
        .overlay(CornerBrackets())
        .shadow(color: .black.opacity(hovering ? 0.35 : 0), radius: 14, y: 6)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
    }

    private func detailStat(value: String, unit: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(Theme.mono(15)).foregroundStyle(Theme.chalk)
                Text(unit).font(Theme.mono(10)).foregroundStyle(Theme.chalkDim)
            }
            Text(label.uppercased())
                .font(Theme.mono(9)).tracking(1)
                .foregroundStyle(Theme.chalkDim.opacity(0.8))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
