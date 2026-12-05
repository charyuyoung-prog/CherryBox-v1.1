import SwiftUI
import SwiftData
import UIKit

/// 首页组合本地资料、共享播放器和统一的玻璃板块。
struct HomeView: View {
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @Environment(PlaybackStore.self) private var player
    @Environment(\.showPlayer) private var showPlayer
    @Environment(\.showPick) private var showPick
    @Environment(\.showWorks) private var showWorks
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @AppStorage("home.ranking.spending") private var spendingRanking = false
    @AppStorage(HomeGreetingPreferences.key) private var greetingSettings = ""
    @State private var preparedPeople = PreparedPeople()
    @State private var greetingRandomID = ""
    @State private var isHomeVisible = false
    @AppStorage(HomeGreetingPreferences.landscapeKey) private var landscapeGreetingSettings = ""
    @AppStorage(HomeModulePreferences.key) private var moduleOrder = ""
    @AppStorage(HomeModulePreferences.hiddenKey) private var hiddenModules = ""
    @State private var picks: [PickEntry] = []
    @State private var pickSources: [PickSource] = []
    @State private var peopleLoaded = false
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var purchases: PurchaseRankingView.PreparedRecords?
    @State private var tagCategory: PickTagCategory = .identity
    @ScaledMetric(relativeTo: .caption) private var invitationHeight: CGFloat = 220
    @State private var dutyPickIDs: [String] = []
    @AppStorage(HomeDutySelection.key) private var savedDutySelection = ""
    @AppStorage(HomeDutySelection.reunionKey) private var savedReunionSelection = ""
    @State private var reunionWorkID: UUID?
    @State private var reunionLastListened: Date?
    @State private var dutyClockRevision = 0
    @State private var showingMonthlySummary = false
    @AppStorage(HomeHeaderPreferences.titleKey) private var headerTitle = "Cherry"
    @AppStorage(HomeHeaderPreferences.enabledKey) private var headerEnabled = true
    @AppStorage(HomeHeaderPreferences.greetingKey) private var headerGreeting = "欢迎回来。"
    @AppStorage(HomeHeaderPreferences.invitationKey) private var headerInvitation = "今天...想见谁呢？"
    private let recentLimit = 5
    private let dutyLimit = 5

    private var purchaseFailures: Int { purchases?.failedIDs.count ?? 0 }

    private var visiblePicks: [PickEntry] {
        let ids = Set(works.map(\.id))
        return preparedPeople.entries.filter { $0.workIDs.contains(where: ids.contains) }
    }
    private func dutyPicks(from visiblePicks: [PickEntry]) -> [PickEntry] {
        let entries = Dictionary(uniqueKeysWithValues: visiblePicks.map { ($0.id, $0) })
        return Array(dutyPickIDs.compactMap { entries[$0] }.prefix(dutyLimit))
    }
    private func refreshDutyPicks(entries: [PickEntry], force: Bool = false) {
        guard peopleLoaded, !HomeModulePreferences.hidden(hiddenModules).contains(.duty),
              Set(works.map(\.id)) == Set(pickSources.map(\.id)) else { return }
        let current = HomeDutySelection.read(savedDutySelection)
        let next = current.updated(availableIDs: entries.map(\.id), force: force)
        if dutyPickIDs != next.ids { dutyPickIDs = next.ids }
        // 按实际名单／时段比较，避免相同JSON的键顺序差异也触发偏好写入。
        if !entries.isEmpty, next != current { savedDutySelection = next.encoded }
    }
    private func refreshHomeSelections(entries: [PickEntry]) {
        refreshDutyPicks(entries: entries)
        guard peopleLoaded, !HomeModulePreferences.hidden(hiddenModules).contains(.reunion),
              Set(works.map(\.id)) == Set(pickSources.map(\.id)) else { return }

        let now = Date.now
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        let linkedIDs = Set(entries.flatMap(\.workIDs))
        var candidates: [String] = []
        var dates: [String: Date] = [:]
        for work in works where linkedIDs.contains(work.id) {
            let lastPlayback = WorkVisibility.visibleTracks(in: work).compactMap(\.lastListenedAt).max()
            let restored = WorkListeningRecord.read(work.restoredListening)?.history.lastListened
            guard let date = [lastPlayback, restored].compactMap({ $0 }).max(), date <= cutoff else { continue }
            let id = work.id.uuidString
            candidates.append(id)
            dates[id] = date
        }
        let current = HomeDutySelection.read(savedReunionSelection)
        let next = current.updated(availableIDs: candidates, at: now, limit: 1)
        let selectedID = next.ids.first
        let selectedDate = selectedID.flatMap { dates[$0] }
        reunionWorkID = selectedDate == nil ? nil : selectedID.flatMap { UUID(uuidString: $0) }
        reunionLastListened = selectedDate
        if next != current { savedReunionSelection = next.encoded }
    }
    private func displayName(_ work: Work, entries visiblePicks: [PickEntry]) -> String {
        visiblePicks.first(where: { $0.workIDs.contains(work.id) })?.name ?? (hideWorkNames ? "" : work.displayTitle)
    }

    var body: some View {
        // 各模块共用本次合并结果，不在每个卡片与标题里重复整理全体人物。
        let visiblePicks = self.visiblePicks
        let modules = HomeModulePreferences.read(moduleOrder).filter {
            !HomeModulePreferences.hidden(hiddenModules).contains($0)
                && ($0 != .greeting || hasGreeting(entries: visiblePicks))
        }
        let showsHeader = HomeModulePreferences.headerEnabled(headerEnabled, legacyHidden: hiddenModules)
        LibraryNavigationStack {
            ZStack {
                HomeAtmosphere()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if showsHeader { welcomeBanner }
                        ForEach(modules) { module in
                            homeModule(module, entries: visiblePicks)
                                .padding(.horizontal, 20)
                                .frame(maxWidth: 760).frame(maxWidth: .infinity)
                        }
                        toolsShelf
                            .padding(.horizontal, 20)
                            .frame(maxWidth: 760).frame(maxWidth: .infinity)
                    }
                    .padding(.bottom, 24).playbackContentPadding()
                    .padding(.top, showsHeader ? 0 : 20)

                }
                .coordinateSpace(name: "homeScroll")
                .ignoresSafeArea(.container, edges: showsHeader ? .top : [])
            }
            .onAppear {
                guard !isHomeVisible else { return }
                isHomeVisible = true
                refreshGreetingSelection(entries: visiblePicks, refresh: true)
                refreshHomeSelections(entries: visiblePicks)
            }
            .onDisappear { isHomeVisible = false }
            .foregroundStyle(theme.palette.primaryText)
            .overlay {
                if showingMonthlySummary {
                    MonthlyListeningSummary { showingMonthlySummary = false }
                        .zIndex(1)
                }
            }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .onChange(of: visiblePicks.map(\.id), initial: true) {
                refreshHomeSelections(entries: visiblePicks)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, isHomeVisible { refreshHomeSelections(entries: visiblePicks) }
            }
            .onChange(of: hiddenModules) { if isHomeVisible { refreshHomeSelections(entries: visiblePicks) } }
            .onChange(of: peopleLoaded) { if peopleLoaded { refreshHomeSelections(entries: visiblePicks) } }
            .task(id: "\(isHomeVisible && scenePhase == .active)-\(dutyClockRevision)") {
                guard isHomeVisible, scenePhase == .active else { return }
                // 只等待下一次08:30／18:30，不轮询人物资料或反复随机。
                while !Task.isCancelled {
                    guard let next = HomeDutySelection.nextRefresh(after: .now) else { return }
                    do { try await Task.sleep(for: .seconds(max(0.1, next.timeIntervalSinceNow))) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    refreshHomeSelections(entries: self.visiblePicks)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                dutyClockRevision &+= 1
                if isHomeVisible { refreshHomeSelections(entries: visiblePicks) }
            }
            .onChange(of: visiblePicks.map(\.id), initial: true) { refreshGreetingSelection(entries: visiblePicks) }
            .onChange(of: greetingSettings) { refreshGreetingSelection(entries: visiblePicks) }
            .onChange(of: landscapeGreetingSettings) { refreshGreetingSelection(entries: visiblePicks) }
            .preparePeople(preparedPeople, automatic: picks, sources: pickSources, profiles: profiles)
            .task(id: works.map { HomeGreetingCatalog.Snapshot($0) }) {
                let trace = PerformanceTrace.begin(.homeLoad, count: works.count)
                defer { trace.end() }
                let entries = works.map { HomeGreetingCatalog.Snapshot($0) }
                // 与问候设置共享来源和自动人物，不再单独解析全库音轨标签。
                let result = await HomeGreetingCatalog.shared.load(entries, includingInformation: true)
                guard !Task.isCancelled else { return }
                let worker = Task.detached(priority: .userInitiated) {
                    let trace = PerformanceTrace.begin(.homePrepare, count: result.sources.count)
                    defer { trace.end() }
                    var info: [UUID: LibraryWorkInfo] = [:]
                    var purchases: [PurchaseRecord] = []
                    for source in result.sources {
                        if Task.isCancelled { break }
                        let purchase = PurchaseRecord(id: source.id, overview: source.overview,
                            customCV: source.customCV, customCVAliases: source.customCVAliases,
                            preparedInformation: result.information[source.id])
                        // 列表／首页共享摘要，避免跨入口再算相同CV与日期。
                        info[source.id] = purchase.info
                        purchases.append(purchase)
                    }
                    return (info, purchases)
                }
                let loaded = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: { worker.cancel() }
                guard !Task.isCancelled else { return }
                information = loaded.0; picks = result.automatic
                purchases = .init(sources: entries, records: loaded.1, failedIDs: result.unreadableIDs)
                pickSources = result.sources
                peopleLoaded = true
            }
        }
    }

    @ViewBuilder private func homeModule(_ module: HomeModulePreferences.Module, entries: [PickEntry]) -> some View {
        switch module {
        case .header: EmptyView()
        case .greeting: greetingCard(entries: entries)
        case .continuing: continueShelf(entries: entries)
        case .duty: pickShelf(entries: entries)
        case .invitation: invitationShelf(entries: entries)
        case .newcomer: newcomerShelf
        case .ranking: designationShelf(entries: entries)
        case .reunion: reunionShelf(entries: entries)
        case .later: laterShelf(entries: entries)
        }
    }

    private var welcomeBanner: some View {
        HomeWelcomeBanner(title: headerTitle, greeting: headerGreeting, invitation: headerInvitation)
    }

    private var greetingPreferences: HomeGreetingPreferences {
        .readForHome(greetingSettings, legacy: landscapeGreetingSettings)
    }
    private func refreshGreetingSelection(entries: [PickEntry], refresh: Bool = false) {
        let ids = Set(entries.map(\.id))
        greetingRandomID = greetingPreferences.randomID(in: ids, retaining: greetingRandomID, refresh: refresh)
    }
    private func hasGreeting(entries visiblePicks: [PickEntry]) -> Bool {
        let preferences = greetingPreferences
        let id = preferences.source == .random ? greetingRandomID : preferences.fixedPersonID
        return preferences.enabled && preferences.available(in: Set(visiblePicks.map(\.id))).contains { $0.id == id }
    }
    @ViewBuilder private func greetingCard(entries visiblePicks: [PickEntry]) -> some View {
        let preferences = greetingPreferences
        let id = preferences.source == .random ? greetingRandomID : preferences.fixedPersonID
        if preferences.enabled,
           let entry = preferences.available(in: Set(visiblePicks.map(\.id))).first(where: { $0.id == id }),
           let person = visiblePicks.first(where: { $0.id == entry.personID }) {
            HomeGreetingCard(person: person, message: entry.message, layout: preferences.layout, image: entry.image, fontSize: entry.resolvedFontSize, position: entry.resolvedPosition, messageAlignment: entry.resolvedAlignment, cornerRadius: 22)
        }
    }

    private func continueShelf(entries visiblePicks: [PickEntry]) -> some View {
        HomeContinueShelf(entries: visiblePicks, peopleLoaded: peopleLoaded && Set(works.map(\.id)) == Set(pickSources.map(\.id)))
    }

    private func pickShelf(entries visiblePicks: [PickEntry]) -> some View {
        HomeSection(title: "本日出勤", accessory: {
            Button { refreshDutyPicks(entries: visiblePicks, force: true) } label: {
                sectionActionLabel("换一批")
            }.buttonStyle(.plain).disabled(visiblePicks.count < 2)
                .accessibilityIdentifier("home.duty.refresh")
                .accessibilityHint("随机刷新本日出勤角色")
        }) {
            if visiblePicks.isEmpty { emptyShelf("角色资料齐全的作品会出现在这里。") }
            else {
                pickCards(dutyPicks(from: visiblePicks), tagSuggestions: PickTags.unique(visiblePicks.flatMap(\.tags)))
            }
        }
    }

    private func invitationShelf(entries: [PickEntry]) -> some View {
        let tagOptions = PickTags.options(entries, category: tagCategory)
        return HomeSection(title: "今天想见", accessory: {
            Button { showPick() } label: {
                sectionActionLabel("查看名册")
            }.buttonStyle(.plain)
        }) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("标签分类", selection: $tagCategory) {
                    ForEach(PickTagCategory.allCases) { Text(categoryTexts.title($0)).tag($0) }
                }.pickerStyle(.segmented)
                if tagOptions.isEmpty {
                    emptyShelf("还没有\(categoryTexts.title(tagCategory))标签，可以到人物名片里添加。")
                } else {
                    let catalog = PreparedPickCatalog(entries: picks, sources: pickSources,
                        loading: !peopleLoaded || Set(works.map(\.id)) != Set(pickSources.map(\.id)),
                        unreadable: purchaseFailures)
                    ScrollView(.vertical) {
                        PickTagLayout(alignment: .center) {
                            ForEach(tagOptions) { tag in
                                TagNavigationLink(tag: tag, catalog: catalog) {
                                    PickTagBadge(tag: tag, style: .invitation)
                                        .padding(.vertical, 2)
                                        .contentShape(Rectangle())
                                        .padding(.vertical, -2)
                                }.buttonStyle(.plain)
                                    .accessibilityLabel("查看\(tag.name)人物合集")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .frame(height: invitationHeight)
                    .scrollBounceBehavior(.basedOnSize)
                    .id(tagCategory)
                }
            }
        }
    }

    private func pickCards(_ entries: [PickEntry], tagSuggestions: [PickTag]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(entries) { entry in
                    PersonNavigationLink(entry: entry, tagSuggestions: tagSuggestions) {
                        homePickCard(entry)
                            .contentShape(.interaction, RoundedRectangle(cornerRadius: 23))
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("home.duty.person." + entry.id)
                }
            }
        }
    }
    private func homePickCard(_ entry: PickEntry) -> some View {
        ZStack(alignment: .bottomLeading) {
            PickPortrait(cover: entry.cover, silhouette: entry.silhouette, photo: entry.photo, photoURL: entry.photoURL, builtinAdjustment: entry.builtinAdjustment)
            PortraitGlassFade()
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.name).font(.system(.headline, design: .serif).weight(.semibold))
                    .tracking(0.4).lineLimit(2)
                if !entry.actor.isEmpty { Text("CV · \(entry.actor)").font(.caption2).lineLimit(1) }
            }.foregroundStyle(theme.palette.primaryText)
                .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 12)
        }
        .frame(width: typeSize.isAccessibilitySize ? 230 : 150, height: typeSize.isAccessibilitySize ? 310 : 218)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .padding(5).homeGlass(radius: 23, artwork: true, showsFlowers: false)
        .accessibilityElement(children: .combine).accessibilityHint("打开人物名片")
    }

    private var newcomerShelf: some View {
        HomeSection(title: "最近加入", accessory: { EmptyView() }) {
            if works.isEmpty { emptyShelf("下一位让你心动的他，正在等你带回家。") }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(works.prefix(recentLimit))) { work in
                            NavigationLink(value: LibraryRoute.work(work.id)) {
                                WorkLibraryCard(work: work, mode: .grid, info: information[work.id]).frame(width: 140)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func designationShelf(entries: [PickEntry]) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let interval = ListeningHistory.interval(.week, at: context.date)
            HomeSection(title: "我的指名榜", accessory: {
                Group {
                    if spendingRanking {
                        NavigationLink { [purchases] in
                            PurchaseRankingView(period: .all, sort: .spending, category: .actors, prepared: purchases)
                        } label: {
                            sectionActionLabel("查看更多")
                        }.accessibilityLabel("查看更多消费排行")
                    } else {
                        NavigationLink { ListeningStatisticsView() } label: {
                            sectionActionLabel("查看更多")
                        }.accessibilityLabel("查看更多收听排行")
                    }
                }.buttonStyle(.plain)
            }) {
                VStack(alignment: .leading, spacing: HomeSectionMetrics.spacing) {
                    Picker("指名榜依据", selection: $spendingRanking) {
                        Text("本周收听").tag(false)
                        Text("累计消费").tag(true)
                    }.pickerStyle(.segmented)
                    designationRanks(during: interval, entries: entries)
                }
            }
        }
    }
    private func designationRanks(during interval: DateInterval?, entries: [PickEntry]) -> some View {
        HomeListeningRanking(works: works, information: information, interval: interval,
                             showsSpending: spendingRanking, spending: { purchaseRanks() }) { index, rank, work in
            NavigationLink(value: LibraryRoute.work(work.id)) {
                rankRow(index, name: displayName(work, entries: entries), cover: rank.cover,
                        value: ListeningStatistics.time(rank.seconds))
            }.buttonStyle(.plain)
        }
    }
    private func purchaseRanks() -> some View {
        let ids = Set(works.map(\.id))
        let records = PurchaseStatistics.records((purchases?.records ?? []).filter { ids.contains($0.id) }, during: nil)
            .filter { $0.price != nil }
        let ranks = Array(PurchaseStatistics.ranking(records, category: .actors, sort: .spending).prefix(3))
        return VStack(alignment: .leading, spacing: 12) {
            if ranks.isEmpty { emptyShelf("填写声优与购入金额后，累计消费会显示在这里。") }
            ForEach(Array(ranks.enumerated()), id: \.element.id) { index, rank in
                NavigationLink(value: LibraryRoute.category(LibraryCategoryFilter(category: .actors, name: rank.name))) {
                    rankRow(index + 1, name: "CV · \(rank.name)", cover: rank.cover, value: purchaseUnit.money(rank.total))
                }.buttonStyle(.plain)
            }
            if purchaseFailures > 0 {
                Text("\(purchaseFailures) 部作品的购买资料暂未读取。").font(.caption2).foregroundStyle(theme.palette.secondaryText)
            }
        }
    }
    private func rankRow(_ position: Int, name: String, cover: URL?, value: String) -> some View {
        HStack(spacing: 12) {
            HomeRankNumber(position: position)
            LocalArtwork(url: cover).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 6) {
                if !name.isEmpty { Text(name).font(.subheadline.weight(.semibold)).lineLimit(2) }
                Text(value).font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.palette.secondaryText)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reunionShelf(entries: [PickEntry]) -> some View {
        let workID = reunionWorkID
        return HomeSection(title: "好久不见", accessory: { EmptyView() }) {
            if let workID, let entry = entries.first(where: { $0.workIDs.contains(workID) }) {
                PersonNavigationLink(entry: entry, tagSuggestions: PickTags.unique(entries.flatMap(\.tags))) {
                    HomeArtworkCard(cover: information[workID]?.cover, minimumHeight: 140, leadingFraction: 0.55) {
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.name).font(.headline).lineLimit(2)
                                Text(entry.actor.isEmpty ? "声优未填写" : "CV · \(entry.actor)").font(.caption.weight(.medium))
                                    .foregroundStyle(theme.palette.primaryText.opacity(0.85)).lineLimit(2)
                            }
                            if let date = reunionLastListened {
                                Text("上次相见 · \(date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption2).foregroundStyle(theme.palette.secondaryText.opacity(0.8))
                            }
                            Text("再次见面").font(.caption.weight(.semibold))
                                .foregroundStyle(theme == .day ? theme.palette.primaryText : Color(red: 0.17, green: 0.20, blue: 0.32))
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(Color.white.opacity(0.75), in: Capsule())
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay { Capsule().strokeBorder(.white.opacity(0.85), lineWidth: 1) }
                        }
                    }
                }.buttonStyle(.plain).frame(maxWidth: .infinity)
                    .accessibilityHint("打开人物名片")
            } else { emptyShelf("暂时没有满 30 天没听的作品。") }
        }
    }

    private func laterShelf(entries: [PickEntry]) -> some View {
        let items = player.laterItems
        return HomeSection(title: "稍后再听", accessory: {
            if !items.isEmpty {
                Text("\(items.count) 轨").font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }) {
            if items.isEmpty { emptyShelf("在播放列表音轨的「…」中选择「稍后再听」。") }
            else {
                // 首页外层已有惰性布局，栏内使用普通栈，确保整列高度包含所有待听项。
                VStack(spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        HomeLaterListeningRow(item: item, position: index + 1,
                            subtitle: item.track.work.map { displayName($0, entries: entries) } ?? item.groupTitle,
                            play: { _ = player.playQueueItem(id: item.id) },
                            remove: { player.removeLater(id: item.id) })
                        if index < items.count - 1 {
                            Divider().overlay(theme.palette.border.opacity(0.4)).padding(.leading, 90)
                        }
                    }
                }
            }
        }
    }
    private var toolsShelf: some View {
        HomeSection(title: "工具栏", accessory: { EmptyView() }) {
            summaryButton("月度总结", icon: "calendar") { showingMonthlySummary = true }
        }
    }

    private func summaryButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(theme.palette.accent)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.medium))
                Spacer(minLength: 12)
                Image(systemName: "chevron.right")
                    .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: AppLayout.interactionHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionActionLabel(_ title: String, reservesHitArea: Bool = false) -> some View {
        Text(title).font(.caption2.weight(.medium))
            .foregroundStyle(theme.palette.secondaryText)
            .padding(.horizontal, 10).frame(minHeight: 26)
            .homeGlass(radius: 13, showsFlowers: false, softEdges: true)
            // 扩大点击范围后抵消布局留白，角标不会把题头撑成44点高。
            .padding(.vertical, (AppLayout.interactionHeight - 26) / 2)
            .contentShape(Rectangle())
            .padding(.vertical, reservesHitArea ? 0 : -(AppLayout.interactionHeight - 26) / 2)
    }

    private func emptyShelf(_ message: String) -> some View {
        Text(message).font(.footnote).foregroundStyle(theme.palette.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
    }
    private func actorLabel(for work: Work?) -> String {
        guard let work, let actors = information[work.id]?.actors, !actors.isEmpty else { return "声优未填写" }
        return "CV · \(actors)"
    }
}
