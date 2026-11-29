import SwiftUI

/// 作品与人物名册共用列宽、图片比例、圆角和信息区节奏。
struct WorkLibraryCard: View {
    let work: Work
    let mode: LibraryDisplayMode
    let info: LibraryWorkInfo?
    var statistics: [String] = []
    var spendingLine: SingleLineNumber?
    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            if mode == .list {
                LibraryListCard(cover: info?.cover) { labels }
            } else {
                LibrarySeparatedCard(cover: info?.cover, title: work.displayTitle,
                                     subtitle: actorLabel, titleIsWorkName: true, pinned: work.isPinnedToHome, compact: mode == .compact,
                                     statistics: statistics, spendingLine: spendingLine)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(work.isPinnedToHome ? "已在首页置顶" : "未在首页置顶")
    }

    private var labels: some View {
        VStack(alignment: mode == .list ? .leading : .center, spacing: mode == .compact ? 3 : 4) {
            HStack(spacing: 4) {
                if work.isPinnedToHome {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(theme.palette.accent)
                        .accessibilityHidden(true)
                }
                if mode == .list {
                    Text(work.displayTitle).workNamePrivacy().font(.system(.subheadline, design: .serif).weight(.semibold))
                        .foregroundStyle(theme.palette.primaryText)
                        .lineLimit(2).truncationMode(.tail).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if mode == .grid {
                    Text(work.displayTitle).workNamePrivacy().font(.system(.subheadline, design: .serif).weight(.semibold))
                        .foregroundStyle(theme.palette.primaryText)
                        .lineLimit(1, reservesSpace: true).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                } else {
                    singleLine(work.displayTitle,
                               font: .system(mode == .compact ? .caption : .subheadline, design: .serif).weight(.semibold),
                               color: theme.palette.primaryText).workNamePrivacy()
                }
            }
            singleLine(actorLabel, font: .caption2, color: theme.palette.accent)
            spendingLine?.font(.caption2).foregroundStyle(theme.palette.secondaryText)
            ForEach(statistics, id: \.self) { text in
                Text(text).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: mode == .list ? .leading : .center)
    }

    private func singleLine(_ text: String, font: Font, color: Color) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(text).font(font).foregroundStyle(color).lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: mode == .list ? .leading : .center)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(font).foregroundStyle(color).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }.accessibilityElement(children: .ignore).accessibilityLabel(text)
        }
    }

    private var actorLabel: String {
        guard let actors = info?.actors, !actors.isEmpty else { return "声优未填写" }
        return actors
    }
}

/// 作品与收藏夹列表共用封面尺寸、渐隐和卡片内边距。
struct LibraryListCard<Content: View>: View {
    let cover: URL?
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(.leading, 104).padding(.trailing, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .background {
                GeometryReader { geometry in
                    LocalArtwork(url: cover).frame(width: 100, height: geometry.size.height)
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
    }
}
