import SwiftUI
import SwiftData
import UIKit

/// 收藏夹与播放列表共用的题头，封面和资料明确分区。
struct CollectionDetailHeader: View {
    let title: String
    let detail: String
    let cover: URL?
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .caption2) private var descriptionFontSize: CGFloat = 15
    @ScaledMetric(relativeTo: .subheadline) private var coverWidth: CGFloat = 120

    var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.palette.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(theme.palette.accent.opacity(0.12), in: Capsule())
                    .overlay { Capsule().strokeBorder(theme.palette.accent.opacity(0.18), lineWidth: 0.5) }
                    .accessibilityAddTraits(.isHeader)
                WorkDetailTitle(text: detail, fontSize: 15, serif: false, secondary: true,
                                lineLimit: 3)
                    .frame(height: ceil(UIFont.systemFont(ofSize: descriptionFontSize).lineHeight * 3), alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(detail.isEmpty)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 16)
                shape.fill(.ultraThinMaterial)
                shape.fill(theme == .day ? theme.palette.surface.opacity(0.62)
                           : Color(red: 0.32, green: 0.31, blue: 0.43).opacity(0.85))
                shape.fill(LinearGradient(colors: [.white.opacity(theme == .day ? 0.10 : 0.06), .clear],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.25), .white.opacity(0.04)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.5)
            }
            .padding(.leading, coverWidth + 12)
            .background(alignment: .leading) {
                GeometryReader { geometry in
                    LocalArtwork(url: cover).frame(width: coverWidth, height: geometry.size.height)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .accessibilityHidden(true)
                }
            }
        .padding(12)
        .background { CollectionHeaderTint() }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(theme == .day ? 0.08 : 0.18), radius: 10, y: 4)
        .overlay {
            RoundedRectangle(cornerRadius: 24).strokeBorder(theme.palette.accent.opacity(theme == .day ? 0.22 : 0.35), lineWidth: 0.5)
        }
    }
}

struct CollectionPlaybackActions: View {
    let play: () -> Void
    let shuffle: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Button(action: play) {
                Label("播放", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(theme.palette.surface)
                    .background(LinearGradient(colors: [theme.palette.accent.opacity(0.85), theme.palette.accent],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 16))
            }
            Button(action: shuffle) {
                Label("随机播放", systemImage: "shuffle")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(theme.palette.primaryText)
                    .homeGlass(radius: 16, showsFlowers: false)
            }
        }.buttonStyle(.plain)
    }
}

struct CollectionWorkRow: View {
    let work: Work
    let information: LibraryWorkInfo?
    let trackID: UUID?
    var review: String = ""
    var showsPlayButton = true
    var onAddToList: (() -> Void)? = nil
    var onEditReview: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil
    let play: () -> Void
    @Environment(\.appTheme) private var theme
    @State private var reviewExpanded = false
    @State private var reviewOverflows = false

    var body: some View {
        CollectionMediaCard(cover: information?.cover, trackID: trackID, play: play,
                            showsPlayButton: showsPlayButton, growsWithContent: !review.isEmpty) {
            NavigationLink(value: LibraryRoute.work(work.id)) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(work.displayTitle).workNamePrivacy()
                        .font(.system(.caption, design: .serif).weight(.semibold))
                        .foregroundStyle(theme.palette.primaryText).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(information?.actors ?? "声优未填写").font(.caption2)
                        .foregroundStyle(theme.palette.accent).lineLimit(1)
                    if !review.isEmpty {
                        CollectionReviewText(text: review, expanded: $reviewExpanded, overflows: $reviewOverflows)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .contextMenu {
                    if !review.isEmpty { workActions }
                }
            if review.isEmpty {
                if onAddToList != nil, onEditReview != nil, onRemove != nil {
                    Menu {
                        workActions
                    } label: { RosterToolIcon(symbol: "ellipsis", subdued: true) }
                        .menuOrder(.fixed)
                        .accessibilityLabel("作品选项")
                        .accessibilityIdentifier("collection.work.options." + work.id.uuidString)
                } else {
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.palette.secondaryText)
                }
            }
        }
    }

    @ViewBuilder
    private var workActions: some View {
        if let onAddToList, let onEditReview, let onRemove {
            Button("添加到收藏夹", systemImage: "folder.badge.plus", action: onAddToList)
            Button("编辑短评", systemImage: "pencil", action: onEditReview)
            if !review.isEmpty && reviewOverflows {
                Button(reviewExpanded ? "收起短评" : "展开短评",
                       systemImage: reviewExpanded ? "chevron.up" : "chevron.down") { reviewExpanded.toggle() }
            }
            Button("移出当前列表", systemImage: "minus.circle", role: .destructive, action: onRemove)
        }
    }
}

nonisolated enum CollectionListeningPeriod: String, CaseIterable, Identifiable {
    case all, week, month
    var id: Self { self }
    var title: String { switch self { case .all: "累计"; case .week: "近7天"; case .month: "近30天" } }
    var sortTitle: String { switch self { case .all: "累计收听"; case .week: "7天累计收听"; case .month: "30天累计收听" } }
    var days: Int? { switch self { case .all: nil; case .week: 7; case .month: 30 } }
}

/// 时长来自原统计，不用最近播放时间猜测一段时期内的收听量。
struct CollectionListeningSummary {
    let seconds: Double
    let lastListened: Date?

    init(tracks: [Track], period: CollectionListeningPeriod = .all) {
        var seen = Set<UUID>()
        let tracks = WorkVisibility.visibleTracks(tracks).filter { seen.insert($0.id).inserted }
        lastListened = tracks.compactMap(\.lastListenedAt).max()
        let calendar = ListeningHistory.calendar
        let today = calendar.startOfDay(for: Date())
        let interval: DateInterval?
        if let days = period.days,
           let start = calendar.date(byAdding: .day, value: 1 - days, to: today),
           let end = calendar.date(byAdding: .day, value: 1, to: today) {
            interval = DateInterval(start: start, end: end)
        } else { interval = nil }
        seconds = tracks.reduce(0) { total, track in
            if let interval {
                return total + ListeningHistory.decode(track.listeningDays)
                    .filter { $0.seconds.isFinite && $0.seconds > 0 && ListeningHistory.contains($0, in: interval) }
                    .reduce(0) { $0 + $1.seconds }
            }
            return total + (track.playbackSeconds.isFinite ? max(0, track.playbackSeconds) : 0)
        }
    }
}

nonisolated enum CollectionMemberSort: String, Identifiable {
    case listOrder, title, imported, duration, random
    var id: Self { self }
    var title: String { switch self { case .listOrder: "自定义顺序"; case .title: "名称"; case .imported: "导入时间"; case .duration: "时长"; case .random: "随机" } }

    static func randomized<Item: Identifiable>(_ items: [Item], seed: UInt64) -> [Item] where Item.ID == UUID {
        let ranked = items.map { item in
            (item: item, rank: LibrarySort.randomRank(item.id.uuidString, seed: seed))
        }
        return ranked.sorted { lhs, rhs in
            lhs.rank == rhs.rank ? lhs.item.id.uuidString < rhs.item.id.uuidString : lhs.rank < rhs.rank
        }.map { $0.item }
    }
}

/// 成员排序与正倒序分开，收听统计排序仍只放在总览。
struct CollectionMemberControls: View {
    let count: String
    let options: [CollectionMemberSort]
    @Binding var sort: CollectionMemberSort
    @Binding var descending: Bool
    let reshuffle: () -> Void
    var adjustOrder: () -> Void = {}
    var showReviews: Binding<Bool>? = nil
    var showContentElements: Binding<Bool>? = nil
    @Environment(\.appTheme) private var theme
    @State private var showingSort = false
    @State private var pendingAdjustment = false

    var body: some View {
        RosterControlsRow(keepsSingleLine: true) {
            Text(count + " · " + sort.title).font(.caption).foregroundStyle(theme.palette.secondaryText)
                .modifier(RosterSummaryFrame())
        } tools: {
            HStack(spacing: 0) {
                if let showReviews {
                    Button { showReviews.wrappedValue.toggle() } label: {
                        RosterToolIcon(symbol: showReviews.wrappedValue ? "quote.bubble.fill" : "quote.bubble",
                                       active: showReviews.wrappedValue, subdued: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("短评")
                    .accessibilityValue(showReviews.wrappedValue ? "显示" : "隐藏")
                    .accessibilityHint("轻点切换短评显示")
                }
                if let showContentElements {
                    TrackContentElementsButton(isOn: showContentElements)
                }
                if sort == .random {
                    Button(action: reshuffle) { RosterToolIcon(symbol: "shuffle", subdued: true) }
                        .buttonStyle(.plain).accessibilityLabel("随机换一批")
                }
                Button { showingSort.toggle() } label: {
                    RosterToolIcon(symbol: "arrow.up.arrow.down", subdued: true)
                }
                .popover(isPresented: $showingSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                    CompactOptionPopover(rowCount: options.count + 1, dividerCount: 1) {
                        ForEach(options) { option in
                            CompactOptionRow(title: option.title, selected: sort == option) {
                                sort = option
                                if option == .listOrder { descending = true }
                                showingSort = false
                            }
                        }
                        CompactOptionDivider()
                        CompactOptionRow(title: "调整自定义顺序") { pendingAdjustment = true; showingSort = false }
                    }
                    .onDisappear { if pendingAdjustment { pendingAdjustment = false; adjustOrder() } }
                }
                .accessibilityLabel("成员排序：\(sort.title)")
                if sort != .random {
                    Button { descending.toggle() } label: {
                        RosterToolIcon(symbol: descending ? "arrow.down" : "arrow.up", subdued: true)
                    }.buttonStyle(.plain).disabled(sort == .listOrder)
                        .accessibilityLabel(descending ? "切换升序" : "切换降序")
                }
            }
        }
    }
}

/// 紧凑作品与音轨卡，封面贴边渐隐，播放和文字操作分开。
struct CollectionMediaCard<Content: View>: View {
    let cover: URL?
    let trackID: UUID?
    let play: () -> Void
    var showsPlayButton = true
    var growsWithContent = false
    @ViewBuilder let content: () -> Content
    @ScaledMetric(relativeTo: .caption) private var cardHeight: CGFloat = 88

    var body: some View {
        HStack(spacing: 6) { content() }
            .padding(.leading, 100).padding(.trailing, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: cardHeight, maxHeight: growsWithContent ? nil : cardHeight)
            .background {
                GeometryReader { geometry in
                    LocalArtwork(url: cover).frame(width: 108, height: geometry.size.height)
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
            .homeGlass(radius: 22, showsFlowers: false)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(alignment: .leading) {
                if showsPlayButton {
                    CollectionPlayButton(trackID: trackID, play: play, expandsHitArea: true)
                }
            }
    }
}

/// 各种展示方式共用原有播放按钮，切换布局不减少播放操作。
struct CollectionPlayButton: View {
    let trackID: UUID?
    let play: () -> Void
    var expandsHitArea = false
    @Environment(PlaybackStore.self) private var player
    var body: some View {
        let playing = trackID != nil && player.currentTrack?.id == trackID && player.isPlaying
        Button { if playing { player.pause() } else { play() } } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(.black.opacity(0.4), in: Circle())
                .frame(width: expandsHitArea ? 76 : nil).frame(maxHeight: expandsHitArea ? .infinity : nil).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(playing ? "暂停" : "播放")
    }
}

/// 收藏详情页已有的日间粉色／夜间灰紫渐变，供轻薄玻璃透出同一配色。
struct CollectionHeaderTint: View {
    @Environment(\.appTheme) private var theme
    var body: some View {
        LinearGradient(colors: theme == .day
                       ? [Color(red: 0.89, green: 0.79, blue: 0.83), Color(red: 0.86, green: 0.75, blue: 0.80)]
                       : [Color(red: 0.25, green: 0.24, blue: 0.35), Color(red: 0.23, green: 0.22, blue: 0.33)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct CollectionWorkLabel: View {
    let title: String
    let cover: URL?
    var actors = ""
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            LocalArtwork(url: cover).frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).workNamePrivacy()
                    .font(.system(.caption, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText).lineLimit(2)
                if !actors.isEmpty {
                    Text(actors).font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct CollectionSelectionMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
    }
}

extension View {
    func collectionManagementStyle(_ theme: AppTheme) -> some View {
        font(.subheadline).textCase(nil).listSectionSpacing(16)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
    }
}

extension Array {
    /// 将匹配项放到前面，两个部分都沿用各自原有的顺序。
    func movingToFront(where isPreferred: (Element) -> Bool) -> [Element] {
        var preferred: [Element] = []
        var remaining: [Element] = []
        for element in self {
            if isPreferred(element) { preferred.append(element) }
            else { remaining.append(element) }
        }
        return preferred + remaining
    }
}
