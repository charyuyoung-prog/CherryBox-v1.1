import SwiftUI

/// 紧凑封面列表，整行进入对应作品资料。
struct PickRelatedWorkCard: View {
    let work: Work
    let info: LibraryWorkInfo?
    var showsMiniPlayer = false
    var roleActor: String? = nil
    var onQuickPlay: ((UUID) -> Void)? = nil
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        NavigationLink(value: LibraryRoute.work(work.id, showsMiniPlayer: showsMiniPlayer)) {
            VStack(alignment: .leading, spacing: 6) {
                Text(work.displayTitle).workNamePrivacy().font(.system(.subheadline, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let roleActor {
                    Text("CV · \(roleActor.isEmpty ? "未确定" : roleActor)")
                        .font(.caption).foregroundStyle(theme.palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let actors = info?.actors, !actors.isEmpty {
                    Text(actors).font(.caption).foregroundStyle(theme.palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 132).padding(.trailing, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background {
                GeometryReader { geometry in
                    LocalArtwork(url: info?.cover).frame(width: 132, height: geometry.size.height)
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .white, location: 0),
                                .init(color: .white, location: 0.47),
                                .init(color: .white.opacity(0.45), location: 0.70),
                                .init(color: .clear, location: 0.90),
                                .init(color: .clear, location: 1)
                            ], startPoint: .leading, endPoint: .trailing)
                        }.offset(x: -4).accessibilityHidden(true)
                }
            }
            .homeGlass(radius: 18, showsFlowers: false)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hideWorkNames ? "前往作品" : "前往作品：\(work.displayTitle)")
        .overlay(alignment: .leading) {
            if let onQuickPlay {
                CollectionPlayButton(trackID: nil, play: { [id = work.id] in onQuickPlay(id) }, expandsHitArea: true)
                    .frame(width: 124)
                    .accessibilityLabel(hideWorkNames ? "快速播放" : "快速播放：\(work.displayTitle)")
            }
        }
    }
}
