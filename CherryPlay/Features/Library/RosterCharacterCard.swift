import SwiftUI

/// 花名册的人物名牌：连贯的肖像与玻璃底部，列表文字与照片顶端对齐。
struct RosterCharacterCard: View {
    let entry: PickEntry
    let mode: LibraryDisplayMode
    var reservesFavoriteSpace = false
    @Environment(\.appTheme) private var theme
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @Environment(\.pickTagLibrary) private var tagLibrary
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption2) private var metadataSize = 10.0
    @ScaledMetric(relativeTo: .caption2) private var tagTextHeight = 14.0

    private var actor: String {
        entry.actor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知" : entry.actor
    }
    private var compact: Bool { mode == .compact }

    var body: some View {
        Group {
            if mode == .list {
                comparisonListCard
            } else if compact {
                compactCard
            } else if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    portrait.aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    details.padding(.horizontal, 6).padding(.bottom, 6)
                }
                .padding(6).homeGlass(radius: 24, artwork: true, showsFlowers: false)
            } else {
                comparisonPortraitCard
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .accessibilityElement(children: .combine)
    }

    private var compactCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            portrait.aspectRatio(0.9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 18))
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.name).font(.system(.caption, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText)
                    .lineLimit(1).truncationMode(.tail)
                Text(personalInformation).font(.caption2)
                    .foregroundStyle(theme.palette.secondaryText)
                    .lineLimit(1).truncationMode(.tail)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var comparisonPortraitCard: some View {
        // 保留现行肖像卡片的尺寸计算，实际画面由下方覆盖层绘制。
        portraitCardLayout().hidden().accessibilityHidden(true)
            .overlay {
                GeometryReader { geometry in
                    PickPortrait(cover: entry.cover, silhouette: entry.silhouette,
                                 photo: entry.photo, photoURL: entry.photoURL, builtinAdjustment: entry.builtinAdjustment,
                                 portraitAspectRatio: geometry.size.width / geometry.size.height)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                    .overlay {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0.55),
                            .init(color: theme.palette.surface.opacity(0.08), location: 0.68),
                            .init(color: theme.palette.surface.opacity(theme == .day ? 0.22 : 0.65), location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .overlay(alignment: .bottom) {
                        centeredInformation
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(alignment: .bottomTrailing) {
                                HomeFloralEtching(theme: theme, showsWholeFlower: true)
                                    .frame(width: 30, height: 30)
                                    .padding(.trailing, 5).padding(.bottom, 3)
                            }
                            .homeGlass(radius: 24, artwork: true, showsFlowers: false, translucentArtwork: true)
                            .overlay {
                                RoundedRectangle(cornerRadius: 24)
                                    .strokeBorder(.white.opacity(theme == .day ? 0.38 : 0.16), lineWidth: 0.5)
                            }
                            .padding(.horizontal, 7).padding(.bottom, 5)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 25))
            .overlay {
                RoundedRectangle(cornerRadius: 25)
                    .strokeBorder(.white.opacity(theme == .day ? 0.4 : 0.15), lineWidth: 0.5)
            }
    }

    private var centeredInformation: some View {
        VStack(spacing: 3) {
            Text(entry.name).font(.system(.headline, design: .serif).weight(.bold))
                .foregroundStyle(theme.palette.primaryText).lineLimit(2)
            Text(actor).font(.caption.weight(.medium)).foregroundStyle(theme.palette.accent).lineLimit(1)
            Text(personalInformation).font(.system(size: metadataSize))
                .foregroundStyle(theme.palette.primaryText.opacity(0.75))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var comparisonListCard: some View {
        HStack(alignment: .top, spacing: 8) {
            details
        }
        .padding(.leading, 172).padding(.trailing, 12).padding(.vertical, 12)
        .frame(height: reservesFavoriteSpace ? 160 : nil, alignment: .top)
        .frame(minHeight: reservesFavoriteSpace ? nil : 134, alignment: .top)
        .background(alignment: .bottomTrailing) {
            HStack(alignment: .bottom, spacing: -5) {
                HomeFloralEtching(theme: theme, showsWholeFlower: true).frame(width: 28, height: 28)
                HomeFloralEtching(theme: theme, showsWholeFlower: true).frame(width: 46, height: 46)
            }.padding(.trailing, 6).padding(.bottom, 5)
        }
        .background {
            GeometryReader { geometry in
                portrait.frame(width: 180, height: geometry.size.height)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: 0.47),
                            .init(color: .white.opacity(0.45), location: 0.70),
                            .init(color: .clear, location: 0.90),
                            .init(color: .clear, location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
                    .offset(x: -8)
            }
        }
        .homeGlass(radius: 24, showsFlowers: false)
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }

    private func portraitCardLayout() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                Color.clear
            }
                .aspectRatio(0.9, contentMode: .fit)
                .overlay { PortraitGlassFade(edgeOnly: true) }
            details
                .padding(.horizontal, 11)
                .padding(.top, 7)
                .padding(.bottom, 8)
        }
        .homeGlass(radius: 25, artwork: true, showsFlowers: false)
        .clipShape(RoundedRectangle(cornerRadius: 25))
    }

    private var portrait: some View {
        PickPortrait(cover: entry.cover, silhouette: entry.silhouette,
                     photo: entry.photo, photoURL: entry.photoURL, builtinAdjustment: entry.builtinAdjustment)
            .accessibilityHidden(true)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            if mode == .list {
                scrollingLine(entry.name, font: .system(.headline, design: .serif).weight(.semibold),
                              color: theme.palette.primaryText, tracking: 0.2)
                    .padding(.trailing, reservesFavoriteSpace ? 34 : 0)
                scrollingLine(actor, font: .caption, color: theme.palette.accent.opacity(0.9))
                scrollingLine("\(personalInformation) · \(field(["身高", "身長", "height"]))",
                              font: .caption2, color: theme.palette.secondaryText)
            } else {
                Text(entry.name)
                    .font(.system(.subheadline, design: .serif).weight(.semibold)).tracking(0.2)
                    .foregroundStyle(theme.palette.primaryText)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(actor).font(.caption2).foregroundStyle(theme.palette.accent.opacity(0.9))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                Text(personalInformation).font(.caption2).foregroundStyle(theme.palette.secondaryText)
            }
            if mode == .list && (reservesFavoriteSpace || !entry.tags.isEmpty) {
                PickTagLayout(spacing: 4) {
                    ForEach(PickTags.priority(entry.tags)) { rawTag in
                        let tag = PickTagLibraryStore.resolved(rawTag, definitions: tagLibrary)
                        Text(tag.name).font(.caption2).lineLimit(reservesFavoriteSpace ? 1 : nil)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .frame(height: reservesFavoriteSpace ? tagTextHeight + 6 : nil)
                            .foregroundStyle(tag.color?.ink(for: theme) ?? theme.palette.accent)
                            .background((tag.color?.ink(for: theme) ?? theme.palette.accent).opacity(0.12), in: Capsule())
                            .accessibilityLabel("\(categoryTexts.title(tag.category))：\(tag.name)")
                    }
                }
                .frame(height: reservesFavoriteSpace ? (tagTextHeight + 6) * 3 + 8 : nil, alignment: .top)
                .clipped()
                .padding(.top, 3)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var personalInformation: String {
        "\(field(["年龄", "年齡", "年齢", "age"])) · \(field(PickProfileField.occupationLabels))"
    }

    /// 单行文本超出可用宽度时左右滑动，不靠换行增加卡片高度。
    private func scrollingLine(_ text: String, font: Font, color: Color, tracking: CGFloat = 0) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(text).font(font).foregroundStyle(color).tracking(tracking)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private func field(_ labels: [String]) -> String {
        let keys = Set(labels.map(PickCatalog.normalized))
        let value = entry.fields.first { keys.contains(PickCatalog.normalized($0.label)) }?
            .value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "未知" : value
    }
}
