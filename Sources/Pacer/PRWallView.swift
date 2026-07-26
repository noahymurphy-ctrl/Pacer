import SwiftUI

/// The clubhouse trophy wall: one engraved plate per standard distance,
/// each holding the best time ever recorded at it — pure #FFFFFF, the one
/// color the rest of the app reserves only for personal records.
struct PRWallView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let prs = store.analytics.distancePRs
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
                                        GridItem(.flexible(), spacing: Theme.gap),
                                        GridItem(.flexible(), spacing: Theme.gap)],
                              spacing: Theme.gap) {
                        ForEach(Array(prs.enumerated()), id: \.element.id) { i, pr in
                            PlateCard(pr: pr).reveal(i)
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
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(pr.label.uppercased())
                .font(Theme.condensed(14))
                .tracking(2.4)
                .foregroundStyle(Theme.chalkDim)

            Rectangle().fill(Theme.hairline).frame(height: 1)

            Text(Fmt.duration(Int(pr.seconds)))
                .font(Theme.stat(40))
                .foregroundStyle(Theme.gold)
                .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 1)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(Fmt.pace(pr.paceSecPerMile) + " /mi")
                .font(Theme.mono(12))
                .foregroundStyle(Theme.chalkDim)

            Spacer(minLength: 6)

            VStack(alignment: .leading, spacing: 1) {
                Text(pr.activityName)
                    .font(Theme.body(11, weight: .medium))
                    .foregroundStyle(Theme.chalk)
                    .lineLimit(1)
                Text(Fmt.shortDay.string(from: pr.date))
                    .font(Theme.body(10.5))
                    .foregroundStyle(Theme.chalkDim)
            }
        }
        .padding(18)
        .frame(minHeight: 170, maxHeight: .infinity, alignment: .topLeading)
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
}
