import SwiftUI
import SwiftData

/// 花名册已有作品索引时直接复用；独立标签页面仍可自行加载。
struct PreparedPickCatalog {
    let entries: [PickEntry]
    let sources: [PickSource]
    let loading: Bool
    let unreadable: Int
}

struct PickCatalogView: View {
    var preparedCatalog: PreparedPickCatalog? = nil
    var sharedPeople: PreparedPeople? = nil
    var onQuickPlay: (([UUID]) -> Void)? = nil
    var query = ""
    var rosterMode: LibraryDisplayMode? = nil
    var favoritesOnly = false
    var favoriteFilter: Binding<Bool>? = nil
    var rosterTags: Binding<[PickTagCategory: Set<String>]> = .constant([:])
    var rosterSort: Binding<PickRosterSort> = .constant(.random)
    var rosterDescending: Binding<Bool> = .constant(true)
    var randomSeed: Binding<UInt64> = .constant(0)
    var audioFilter: LibraryAudioFilter = .all
    var audioMatchingWorkIDs: Set<UUID>? = nil
    var onPageChange: () -> Void = {}
    var tag: PickTag?
    var onCountChange: ((Int?) -> Void)?
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.modelContext) private var context
    @State private var preparedPeople = PreparedPeople()
    @State private var preparedListening = PreparedListening()
    @State private var favoriteError: String?
    @State private var currentPage = 1
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var loadedEntries: [PickEntry] = []
    @State private var loadedSources: [PickSource] = []
    @State private var showingTagMembers = false
    @State private var isLoading = true
    @State private var failedSources = 0
    private var entries: [PickEntry] { preparedCatalog?.entries ?? loadedEntries }
    private var sources: [PickSource] { preparedCatalog?.sources ?? loadedSources }
    private var loading: Bool { preparedCatalog?.loading ?? isLoading }
    private var unreadable: Int { preparedCatalog?.unreadable ?? failedSources }
    private var sourceRequest: [HomeGreetingCatalog.Snapshot]? {
        preparedCatalog == nil ? HomeGreetingCatalog.Snapshot.unique(works) : nil
    }
    private var visibleEntries: [PickEntry] {
        (sharedPeople ?? preparedPeople).entries
    }
    private func metrics(for visibleEntries: [PickEntry]) -> [String: PickRosterMetric] {
        let sort = rosterSort.wrappedValue
        let prices = sort == .price ? Dictionary(sources.compactMap { source -> (UUID, Decimal)? in
            guard let price = PurchaseStatistics.price(source.overview.effectiveFields["购入价"]) else { return nil }
            return (source.id, price)
        }, uniquingKeysWith: { first, _ in first }) : [:]
        let seconds = sort == .listening ? preparedListening.values.mapValues(\.seconds) : [:]
        let imported = sort == .imported ? Dictionary(works.map { ($0.id, $0.importedAt) }, uniquingKeysWith: { first, _ in first }) : [:]
        let listened = sort == .lastListened ? preparedListening.values.compactMapValues(\.lastListened) : [:]
        return Dictionary(visibleEntries.map { ($0.id, PickRosterBrowsing.metric(workIDs: $0.workIDs, prices: prices, seconds: seconds,
            imported: imported, listened: listened)) }, uniquingKeysWith: { first, _ in first })
    }
    private func filteredEntries(from visibleEntries: [PickEntry], metrics: [String: PickRosterMetric]) -> [PickEntry] {
        let entries = tag.map { PickTags.matching(visibleEntries, tag: $0) } ?? visibleEntries
        let matching = entries.filter {
            PickRosterBrowsing.matches($0, query: query, selections: rosterTags.wrappedValue, favoritesOnly: favoritesOnly)
        }
        guard rosterMode != nil else { return matching }
        let sort = rosterSort.wrappedValue
        return PickRosterBrowsing.ordered(matching, sort: sort, seed: randomSeed.wrappedValue,
            metrics: sort.requiresMetrics ? metrics : [:], descending: rosterDescending.wrappedValue)
    }
    var body: some View {
        // 同一次构建只合并人物、汇总指标和排序一次；下一次数据更新仍实时计算。
        let visibleEntries = self.visibleEntries
        let scopedEntries = audioMatchingWorkIDs.map { ids in visibleEntries.filter { !ids.isDisjoint(with: $0.workIDs) } } ?? visibleEntries
        let needsMetrics = rosterMode != nil && rosterSort.wrappedValue.requiresMetrics
        let metrics = needsMetrics ? metrics(for: scopedEntries) : [:]
        let filtered = filteredEntries(from: scopedEntries, metrics: metrics)
        let page = BrowsePage(filtered, page: currentPage, size: itemsPerPage)
        let displayed = rosterMode == nil ? filtered : page.items
        let tagSuggestions = PickTags.unique(visibleEntries.flatMap(\.tags))
        let displayMetrics = rosterMode != nil && (rosterSort.wrappedValue == .price || rosterSort.wrappedValue == .listening) ? metrics : [:]
        VStack(spacing: rosterMode == nil ? 16 : AppLayout.browserControlsSpacing) {
            if rosterMode != nil {
                PickRosterControls(entries: scopedEntries, selections: rosterTags, sort: rosterSort,
                    descending: rosterDescending, randomSeed: randomSeed, count: loading ? nil : filtered.count,
                    favoritesOnly: favoritesOnly, toggleFavorites: favoriteFilter.map { binding in { binding.wrappedValue.toggle() } },
                    query: query, audioFilter: audioFilter)
                    .zIndex(1)
            }

            if loading && visibleEntries.isEmpty { ProgressView("正在整理人物…") }
            else if visibleEntries.isEmpty && query.isEmpty && !favoritesOnly && rosterTags.wrappedValue.isEmpty && tag == nil {
                ContentUnavailableView("还没有可识别的角色", systemImage: "person.crop.rectangle",
                    description: Text("作品里的角色资料会自动出现在这里。也可以进入作品详情，点「管理角色」补充或关联角色。"))
            } else if filtered.isEmpty {
                if favoritesOnly && !visibleEntries.contains(where: \.isFavorite) {
                    ContentUnavailableView("还没有最爱人物", systemImage: "heart", description: Text("在「角色」点击人物的爱心，或关闭爱心筛选查看全部角色。"))
                } else if !rosterTags.wrappedValue.isEmpty || audioFilter != .all {
                    ContentUnavailableView("没有符合条件的人物", systemImage: "line.3.horizontal.decrease",
                        description: Text("试试清除筛选或调整检索内容。"))
                } else if tag != nil {
                    ContentUnavailableView("暂无对应人物", systemImage: "tag", description: Text("使用这个关键词的人物会显示在这里。"))
                } else { ContentUnavailableView.search(text: query) }
            }
            else {
                if rosterMode == .list {
                    LazyVStack(spacing: 12) {
                        ForEach(displayed) { entry in rosterEntry(entry, metric: displayMetrics[entry.id], tagSuggestions: tagSuggestions) }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: rosterMode == nil ? 16 : 12, alignment: .top),
                                             count: rosterMode == .compact ? 3 : 2), spacing: rosterMode == nil ? 20 : 16) {
                        ForEach(displayed) { entry in rosterEntry(entry, metric: displayMetrics[entry.id], tagSuggestions: tagSuggestions) }
                    }
                }
            }
            if rosterMode != nil { BrowsePager(page: $currentPage, count: page.count, topSpacing: 2) }
            if unreadable > 0 {
                Text("\(unreadable) 部作品的资料暂时无法读取。")
                    .font(.footnote).foregroundStyle(theme.palette.secondaryText)
            }
        }
        .browsePageTransition(page: currentPage, returnToTop: onPageChange)
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .onChange(of: query) { currentPage = 1 }
        .onChange(of: favoritesOnly) { currentPage = 1 }
        .onChange(of: audioFilter) { currentPage = 1 }
        .onChange(of: rosterTags.wrappedValue) { currentPage = 1 }
        .onChange(of: rosterSort.wrappedValue) { currentPage = 1 }
        .onChange(of: rosterDescending.wrappedValue) { currentPage = 1 }
        .onChange(of: randomSeed.wrappedValue) { currentPage = 1 }
        .onChange(of: filtered.map(\.id)) { currentPage = min(currentPage, page.count) }
        .prepareListening(preparedListening, works: rosterSort.wrappedValue == .listening || rosterSort.wrappedValue == .lastListened ? works : [])
        .preparePeople(sharedPeople == nil ? preparedPeople : nil, automatic: entries, sources: sources, profiles: profiles)
        .task(id: sourceRequest) {
            guard preparedCatalog == nil else { return }
            await load()
        }
        .onChange(of: loading ? nil : filtered.count, initial: true) { _, count in
            onCountChange?(count)
        }
        .alert("无法保存最爱", isPresented: Binding(
            get: { favoriteError != nil }, set: { if !$0 { favoriteError = nil } }
        )) { Button("好", role: .cancel) { favoriteError = nil } }
        message: { Text(favoriteError ?? "") }
        .toolbar {
            if tag != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingTagMembers = true } label: {
                        Label("管理人物", systemImage: "person.crop.rectangle.stack")
                    }
                    .disabled(loading)
                }
            }
        }
        .sheet(isPresented: $showingTagMembers) {
            if let tag {
                PickTagMembershipEditor(tag: tag, entries: visibleEntries)
            }
        }
    }
    private func rosterEntry(_ entry: PickEntry, metric: PickRosterMetric?, tagSuggestions: [PickTag]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            characterLink(entry, tagSuggestions: tagSuggestions)
            if let metric {
                if rosterSort.wrappedValue == .price {
                    purchaseUnit.amountLine(metric.spending, prefix: "消费 ")
                        .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    if metric.missingPrices > 0 && metric.spending != nil {
                        Text("另有 \(metric.missingPrices) 部未填价")
                            .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    }
                } else {
                    Text("收听 \(ListeningStatistics.time(metric.seconds))")
                        .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                }
            }
        }
    }

    private func characterLink(_ entry: PickEntry, tagSuggestions: [PickTag]) -> some View {
        PersonNavigationLink(entry: entry, tagSuggestions: tagSuggestions) {
            // 使用实体布局容器承载命中边界；Group不形成独立的布局区域。
            VStack(spacing: 0) {
                if let rosterMode {
                    RosterCharacterCard(entry: entry, mode: rosterMode, reservesFavoriteSpace: true)
                } else {
                    PickCard(entry: entry).padding(12).appGlass()
                }
            }
            // 图片及玻璃装饰可能越界绘制，导航只响应此卡片布局矩形。
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .highPriorityGesture(
            LongPressGesture().onEnded { [workIDs = entry.workIDs] _ in onQuickPlay?(workIDs) },
            including: onQuickPlay == nil ? .none : .all
        )
        .accessibilityActions {
            if let onQuickPlay {
                Button("快速播放") { [workIDs = entry.workIDs] in onQuickPlay(workIDs) }
            }
        }
        .overlay(alignment: .topTrailing) {
            if let rosterMode {
                Button {
                    do { try PickProfileStore.setFavorite(!entry.isFavorite, for: [entry], in: context) }
                    catch { favoriteError = error.localizedDescription }
                } label: {
                    Image(systemName: entry.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: rosterMode == .compact ? 12 : 14, weight: .medium))
                        .foregroundStyle((entry.isFavorite ? theme.palette.accent : theme.palette.primaryText).opacity(0.85))
                        .frame(width: 30, height: 30)
                        .background(theme.palette.surface.opacity(0.3), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(2)
                .accessibilityLabel("\(entry.isFavorite ? "取消最爱" : "添加到最爱")：\(entry.name)")
                .accessibilityValue(entry.isFavorite ? "已添加" : "未添加")
            }
        }
        // 覆盖卡片右上角收藏按钮后，再限制整个复合控件的命中边界。
        .contentShape(Rectangle())
    }

    private func load() async {
        isLoading = true
        let loaded = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(works))
        guard !Task.isCancelled else { return }
        loadedEntries = loaded.automatic; failedSources = loaded.unreadableSources
        loadedSources = loaded.sources; isLoading = false
    }
}

@MainActor enum PickQuickPlayback {
    struct WorkChoice: Identifiable {
        let id: UUID
        let title: String
    }

    static func candidates(for workIDs: [UUID], context: ModelContext) throws -> [WorkChoice] {
        guard !workIDs.isEmpty else { return [] }
        let request = FetchDescriptor<Work>(
            predicate: #Predicate { workIDs.contains($0.id) && !$0.isHidden && $0.trashedAt == nil },
            sortBy: [SortDescriptor(\Work.importedAt, order: .reverse), SortDescriptor(\Work.id)])
        return try context.fetch(request).filter { !$0.isDeleted }
            .map { WorkChoice(id: $0.id, title: $0.displayTitle) }
    }

    static func play(_ workID: UUID, resumes: Bool, player: PlaybackStore, context: ModelContext) async -> String? {
        do {
            let queue = try await queue(for: workID, context: context)
            try Task.checkCancellation()
            guard let first = startItem(in: queue, resumes: resumes) else {
                return "这部作品没有可播放音轨。"
            }
            guard player.play(track: first.track, cover: first.cover, subtitle: first.subtitle, queue: queue) else {
                return player.error ?? "未能播放这部作品。"
            }
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return Task.isCancelled ? nil : "未能读取这部作品的音轨，请重试。"
        }
    }

    static func queue(for workID: UUID, context: ModelContext) async throws -> [PlaybackQueueItem] {
        try Task.checkCancellation()
        var request = FetchDescriptor<Work>(predicate: #Predicate {
            $0.id == workID && !$0.isHidden && $0.trashedAt == nil
        })
        request.fetchLimit = 1
        guard let work = try context.fetch(request).first, !work.isDeleted else { return [] }
        let version = MediaContentChanges.shared.version(for: workID).presentation
        let online = work.usesOpenList
        let source = work.openListSource
        let items = try await PlaybackQueueItem.items(for: [work], context: context)
        try Task.checkCancellation()
        guard !work.isDeleted, !work.isHidden, work.trashedAt == nil else { return [] }
        guard online == work.usesOpenList, source == work.openListSource,
              version == MediaContentChanges.shared.version(for: workID).presentation else {
            throw CancellationError()
        }
        return items
    }

    static func startItem(in queue: [PlaybackQueueItem], resumes: Bool) -> PlaybackQueueItem? {
        guard resumes else { return queue.first }
        return queue.filter { $0.track.lastListenedAt != nil }.max {
            ($0.track.lastListenedAt ?? .distantPast) < ($1.track.lastListenedAt ?? .distantPast)
        } ?? queue.first
    }
}

struct PickCard: View {
    let entry: PickEntry
    @Environment(\.appTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            PickPortrait(cover: entry.cover, silhouette: entry.silhouette, photo: entry.photo, photoURL: entry.photoURL, builtinAdjustment: entry.builtinAdjustment).aspectRatio(4 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(entry.name).font(.subheadline.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top) {
                if !entry.actor.isEmpty { Text(entry.actor).lineLimit(2) }
                Spacer(minLength: 0)
                Text("\(entry.workIDs.count) 部").fixedSize()
            }.font(.caption).foregroundStyle(theme.palette.secondaryText)
        }.foregroundStyle(theme.palette.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}
