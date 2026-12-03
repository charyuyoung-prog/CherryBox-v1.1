import SwiftUI
import SwiftData

struct LibraryView: View {
    @Binding var importedWork: Work?
    var categoryFilter: LibraryCategoryFilter? = nil
    var openRosterRequest: Int = 0
    var openRosterCategory: LibraryTab = .characters
    @State private var preparedPeople = PreparedPeople()
    @State private var preparedListening = PreparedListening()
    @State private var navigation = LibraryNavigation()
    @State private var category: LibraryTab = .works
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumesPlayback = true
    @State private var quickPlaybackChoices: [PickQuickPlayback.WorkChoice] = []
    @State private var quickPlaybackTask: Task<Void, Never>?
    @State private var quickPlaybackError: String?
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @AppStorage("roster.displayMode") private var rosterMode: LibraryDisplayMode = .grid
    @AppStorage("roster.favoritesOnly") private var rosterFavoritesOnly = false
    @AppStorage(LibraryAudioFilter.selectionKey) private var audioFilter: LibraryAudioFilter = .all
    @AppStorage(LibraryAudioFilter.defaultHideWithoutAudioKey) private var defaultHideWithoutAudio = false
    @State private var appliedAudioDefault = false
    @State private var rosterTags: [PickTagCategory: Set<String>] = [:]
    @AppStorage("roster.sort") private var rosterSort: PickRosterSort = .random
    @AppStorage("roster.descending") private var rosterDescending = true
    @AppStorage("roster.randomSeed") private var rosterRandomSeedText = "42"
    private var librarySection: LibraryCategory { category == .circles ? .circles : .actors }
    @Query private var profiles: [PickProfile]
    @State private var sources: [PickSource] = []
    @State private var automaticPeople: [PickEntry] = []
    @AppStorage("library.randomSeed") private var libraryRandomSeedText = "42"
    @AppStorage("library.index.sort") private var indexSort: LibrarySort = .title
    @AppStorage("library.index.descending") private var indexDescending = false
    @AppStorage("library.displayMode") private var mode: LibraryDisplayMode = .compact
    @AppStorage("library.sort") private var sort: LibrarySort = .imported
    @AppStorage("library.descending") private var descending = true
    @SceneStorage private var currentPage: Int
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var informationLoaded = false
    @State private var peopleLoaded = false
    @State private var loadedMetadataSnapshots: [HomeGreetingCatalog.Snapshot]? = nil
    @State private var showingAuthorStatistics = true
    @State private var showingAuthorSpending = false
    @State private var unreadableSources = 0
    @State private var showingFileImporter = false
    @State private var showingSearch = false
    @State private var query = ""
    @State private var showingSort = false
    @State private var showingFilters = false
    @State private var showingTagLibrary = false
    @State private var showingCategoryCover = false
    @State private var showingBatchContributors = false
    @State private var showingPageJump = false
    @State private var pageInput = ""
    @State private var jumpError: String?
    @FocusState private var searchFocused: Bool
    private var pageSize: Int { BrowsePageSettings.normalized(itemsPerPage) }

    init(importedWork: Binding<Work?>, categoryFilter: LibraryCategoryFilter? = nil, openRosterRequest: Int = 0, openRosterCategory: LibraryTab = .characters, navigation: LibraryNavigation? = nil) {
        _importedWork = importedWork
        self.categoryFilter = categoryFilter
        self.openRosterRequest = openRosterRequest
        self.openRosterCategory = openRosterCategory
        if let navigation { _navigation = State(initialValue: navigation) }
        let pageKey = categoryFilter.map { "library.page.\($0.category.rawValue).\($0.coverName)" } ?? "library.page"
        _currentPage = SceneStorage(wrappedValue: 1, pageKey)
    }

    var body: some View {
        Group {
            if categoryFilter == nil {
                LibraryNavigationStack(navigation: navigation) {
                    browserContent
                }
                .id(openRosterRequest)
            } else {
                browserContent
            }
        }
    }

    private func browserNavigation(eligible: [Work], page: BrowsePage<Work>, countText: String) -> some View {
        ZStack {
            HomeAtmosphere()
            libraryScrollView(eligible: eligible, page: page, countText: countText)
                .allowsHitTesting(quickPlaybackChoices.isEmpty)
                .accessibilityHidden(!quickPlaybackChoices.isEmpty)
        }
        .overlay {
            if !quickPlaybackChoices.isEmpty {
                RosterQuickPlaybackPicker(choices: quickPlaybackChoices, information: information,
                                          dismiss: dismissQuickPlaybackPicker, select: startQuickPlayback)
            }
        }
        .alert("无法播放", isPresented: Binding(
            get: { quickPlaybackError != nil }, set: { if !$0 { quickPlaybackError = nil } }
        )) { Button("好", role: .cancel) { quickPlaybackError = nil } }
        message: { Text(quickPlaybackError ?? "") }
        .onDisappear { cancelQuickPlayback() }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(categoryFilter == nil ? .hidden : .visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .tint(theme.palette.primaryText)
        .toolbar {
            if let filter = categoryFilter {
                ToolbarItem(placement: .principal) {
                    Text(filter.name).font(.system(.title2, design: .serif).weight(.semibold))
                        .foregroundStyle(theme.palette.primaryText)
                        .lineLimit(1).truncationMode(.tail)
                        .accessibilityAddTraits(.isHeader)
                }
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarTrailing) { categoryToolbarButtons }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) { categoryToolbarButtons }
                }
            }
        }
        .sheet(isPresented: $showingCategoryCover) {
            if let filter = categoryFilter { CategoryCoverPicker(filter: filter, works: authorWorks, information: information) }
        }
    }

    private var categoryToolbarButtons: some View {
        HStack(spacing: 8) {
            Menu {
                Button { showingBatchContributors = true } label: {
                    Label("批量填写" + (categoryFilter?.category == .circles ? "社团" : "CV"), systemImage: "plus")
                }.disabled(!informationLoaded)
                Button { showingCategoryCover = true } label: {
                    Label("更换封面", systemImage: "photo")
                }.disabled(!informationLoaded)
            } label: {
                categoryToolIcon("ellipsis")
            }.accessibilityLabel("更多操作")
            Button { mode = mode.next } label: {
                categoryToolIcon(mode.symbol)
            }
            .accessibilityLabel("展示方式：\(mode.title)")
            .accessibilityHint("切换为\(mode.next.title)")
        }.buttonStyle(.plain).fixedSize()
    }

    @ViewBuilder private func categoryToolIcon(_ symbol: String) -> some View {
        if #available(iOS 26.0, *) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .foregroundStyle(theme.palette.primaryText)
                .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .foregroundStyle(theme.palette.primaryText)
                .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
        }
    }

    private struct MetadataRequest: Equatable {
        let snapshots: [HomeGreetingCatalog.Snapshot]
        let needsPeople: Bool
    }

    private func browserUpdates(eligible: [Work], page: BrowsePage<Work>, countText: String, favoriteIDs: Set<UUID>) -> some View {
        let request = MetadataRequest(snapshots: works.map(HomeGreetingCatalog.Snapshot.init),
                                      needsPeople: rosterFavoritesOnly || filtersWithoutCharacters || (categoryFilter == nil
                                        && (category == .characters || showingTagLibrary || (category == .works && showingSearch))))
        return browserNavigation(eligible: eligible, page: page, countText: countText)
        .onAppear {
            if indexSort == .released { indexSort = .title }
            if !supportsRoleSearch && audioFilter == .withoutCharacters { audioFilter = .all }
            // 每次 App 会话首次打开主花名册时应用默认值；之后仍允许临时切换来源筛选。
            if categoryFilter == nil, !appliedAudioDefault {
                appliedAudioDefault = true
                if defaultHideWithoutAudio { audioFilter = .nonArchive }
            }
        }
        .task(id: request) {
            let sameSources = loadedMetadataSnapshots == request.snapshots
            // 分类／底栏切回不清空已完成的结果；只有资料变化或缺少所需结果才加载。
            guard !sameSources || !informationLoaded || (request.needsPeople && !peopleLoaded) else { return }
            let trace = PerformanceTrace.begin(.rosterLoad, count: request.snapshots.count)
            defer { trace.end() }
            if !sameSources { informationLoaded = false }
            let loaded = await HomeGreetingCatalog.shared.load(request.snapshots,
                includingPeople: request.needsPeople, includingInformation: true)
            guard !Task.isCancelled else { return }
            if request.needsPeople {
                sources = loaded.sources
                automaticPeople = loaded.automatic
            } else if !sameSources {
                sources = []
                automaticPeople = []
            }
            unreadableSources = loaded.unreadableSources
            information = loaded.information
            peopleLoaded = request.needsPeople || (sameSources && peopleLoaded)
            loadedMetadataSnapshots = request.snapshots
            informationLoaded = true
            clampPage()
        }
        .prepareListening(preparedListening, works: sort == .totalListening || sort == .listened ? works : [])
        .preparePeople(preparedPeople, automatic: automaticPeople, sources: sources, profiles: profiles)
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .onChange(of: query) { currentPage = 1 }
        .onChange(of: sort) { currentPage = 1 }
        .onChange(of: rosterFavoritesOnly) { currentPage = 1 }
        .onChange(of: audioFilter) { currentPage = 1 }
        // 未开启最爱筛选时，无需为页码校正合并整个人物名册。
        .onChange(of: favoriteIDs) { clampPage() }
        .onChange(of: preparedPeople.associatedWorkIDs) {
            if filtersWithoutCharacters { clampPage() }
        }
        .onChange(of: libraryRandomSeedText) { currentPage = 1 }
        .onChange(of: descending) { currentPage = 1 }
        .onChange(of: works.count) { clampPage() }
        .onChange(of: importedWork?.id, initial: true) {
            if let id = importedWork?.id {
                currentPage = 1; navigation.path.append(LibraryRoute.work(id)); importedWork = nil
            }
        }
        .onChange(of: category) {
            if category != .works && audioFilter == .withoutCharacters { audioFilter = .all }
            cancelQuickPlayback()
            query = ""; currentPage = 1
        }
        .onChange(of: rosterSort) { rosterDescending = rosterSort.defaultDescending }
        .onChange(of: openRosterRequest, initial: true) {
            guard categoryFilter == nil, openRosterRequest > 0 else { return }
            navigation.popToRoot()
            category = openRosterCategory
            query = ""; showingSearch = false
            rosterTags.removeAll(); currentPage = 1
        }
        .sheet(isPresented: $showingBatchContributors) {
            let kind: ContributorRenameStore.Kind = (categoryFilter?.category ?? librarySection) == .circles ? .circle : .cv
            let name = categoryFilter?.batchContributorName ?? ""
            LibraryNavigationStack {
                WorkStatisticsBatchEditor(contributorKind: kind,
                                          membershipName: name.isEmpty ? nil : name,
                                          memberIDs: Set(authorWorks.map(\.id)))
            }
        }
        .sheet(isPresented: $showingTagLibrary) {
            PickTagLibraryView(entries: preparedPeople.entries)
        }
        .onAppear {
            clampPage()
            if let stored = UserDefaults.standard.string(forKey: "roster.sort"), PickRosterSort(rawValue: stored) == nil {
                rosterSort = .random
            }
            if UserDefaults.standard.object(forKey: "roster.descending") == nil {
                rosterDescending = rosterSort.defaultDescending
            }
        }
    }

    private var browserContent: some View {
        let needsWorks = categoryFilter != nil || category != .characters
        let favoriteIDs = activeFavoriteWorkIDs
        // 列表、数量和分页共用筛选结果；不为计数再筛选／排序一次。
        let eligible = needsWorks ? eligibleWorks(favoriteIDs: favoriteIDs) : works
        let ordered = showingWorks ? orderedWorks(from: eligible) : []
        let page = BrowsePage(ordered, page: currentPage, size: pageSize)
        let countText = needsWorks ? resultCountText(eligible: eligible, orderedCount: ordered.count) : ""
        return browserUpdates(eligible: eligible, page: page, countText: countText, favoriteIDs: favoriteIDs)
        .workImportFlow(isPresented: $showingFileImporter) { work in
            category = .works
            query = ""
            currentPage = 1
            importedWork = work
        }
        .alert("跳转到指定页", isPresented: $showingPageJump) {
            TextField("页数", text: $pageInput).keyboardType(.numberPad)
            Button("取消", role: .cancel) { }
            Button("前往") {
                guard let targetPage = Int(pageInput.trimmingCharacters(in: .whitespaces)),
                      (1...page.count).contains(targetPage) else {
                    jumpError = "请输入 1 到 \(page.count) 之间的整数。"
                    return
                }
                currentPage = targetPage
            }
        } message: { Text("共 \(page.count) 页") }
        .alert("页数不正确", isPresented: Binding(
            get: { jumpError != nil }, set: { if !$0 { jumpError = nil } }
        )) { Button("好", role: .cancel) { jumpError = nil } }
        message: { Text(jumpError ?? "") }
    }

    private func libraryScrollView(eligible: [Work], page: BrowsePage<Work>, countText: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if categoryFilter == nil {
                        heading
                        categories.padding(.top, AppLayout.browserRowSpacing)
                    }

                    if categoryFilter != nil && informationLoaded {
                        authorStatistics.padding(.bottom, 16)
                    }
                    if categoryFilter == nil && showingSearch { searchField.padding(.top, 8) }
                    Color.clear.frame(height: 0).id("libraryTop")
                    if categoryFilter == nil && category != .characters {
                        controls(countText: countText).padding(.vertical, AppLayout.browserControlsSpacing)
                    } else if categoryFilter != nil || category != .characters {
                        controls(countText: countText).padding(.bottom, 10)
                    }
                    if categoryFilter == nil && category == .characters {
                        PickCatalogView(preparedCatalog: PreparedPickCatalog(entries: automaticPeople, sources: sources,
                                                                             loading: !informationLoaded || !peopleLoaded, unreadable: unreadableSources),
                                        sharedPeople: preparedPeople, onQuickPlay: beginQuickPlayback, query: query,
                                        rosterMode: rosterMode,
                                        favoritesOnly: rosterFavoritesOnly,
                                        favoriteFilter: $rosterFavoritesOnly,
                                        rosterTags: $rosterTags, rosterSort: $rosterSort, rosterDescending: $rosterDescending,
                                        randomSeed: rosterRandomSeed, audioFilter: audioFilter,
                                        audioMatchingWorkIDs: audioFilter == .all ? nil : Set(works.filter { audioFilter.matches(audioCount: $0.audioCount, fileCount: $0.fileCount, hasOpenListSource: $0.openListSource != nil) }.map(\.id)),
                                        onPageChange: { proxy.scrollTo("libraryTop", anchor: .top) })
                            .padding(.top, AppLayout.browserControlsSpacing)
                    } else if works.isEmpty {
                        ContentUnavailableView {
                            Label("还没有作品", systemImage: "square.grid.2x2")
                                .foregroundStyle(theme.palette.primaryText)
                        } description: {
                            Text(categoryFilter == nil && category == .works
                                 ? "点击右上角加号添加作品。"
                                 : "前往「作品」页或「设定 → 数据存储与备份 → 添加作品」。")
                                .foregroundStyle(theme.palette.secondaryText)
                        }
                    } else if !informationLoaded || (supportsRoleSearch && !peopleLoaded && !query.isEmpty)
                        || (filtersWithoutCharacters && (!peopleLoaded || !preparedPeople.ready)) {
                        ProgressView("正在读取本地资料…").frame(maxWidth: .infinity).padding(.vertical, 32)
                    } else if eligible.isEmpty && (rosterFavoritesOnly || audioFilter != .all) {
                        ContentUnavailableView("没有符合条件的作品", systemImage: "line.3.horizontal.decrease",
                            description: Text("试试调整作品或最爱人物筛选。"))
                    } else if !showingWorks {
                        LibraryCategoryBrowser(category: librarySection, works: eligible, information: information,
                                               query: query, mode: mode, sort: indexSort, descending: indexDescending,
                                               randomSeed: libraryRandomSeed,
                                               onPageChange: { proxy.scrollTo("libraryTop", anchor: .top) })
                            .padding(.top, 0)
                    } else if page.items.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        workPage(page.items)
                        pager(page)
                    }
                }
                .padding(.horizontal, 20).padding(.top, categoryFilter == nil ? 16 : 8).padding(.bottom, 24)
                .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
            }
            .browsePageTransition(page: currentPage) { proxy.scrollTo("libraryTop", anchor: .top) }
        }
    }

    private func dismissQuickPlaybackPicker() {
        quickPlaybackChoices = []
    }

    private func cancelQuickPlayback() {
        dismissQuickPlaybackPicker()
        quickPlaybackTask?.cancel()
        quickPlaybackTask = nil
        quickPlaybackError = nil
    }

    private func beginQuickPlayback(_ workIDs: [UUID]) {
        cancelQuickPlayback()
        do {
            let candidates = try PickQuickPlayback.candidates(for: workIDs, context: context)
            switch candidates.count {
            case 0: quickPlaybackError = "这个角色没有可选的关联作品。"
            case 1: startQuickPlayback(candidates[0].id)
            default: quickPlaybackChoices = candidates
            }
        } catch {
            quickPlaybackError = "未能读取关联作品，请重试。"
        }
    }

    private func startQuickPlayback(_ workID: UUID) {
        dismissQuickPlaybackPicker()
        quickPlaybackTask?.cancel()
        quickPlaybackTask = Task { @MainActor in
            let failure = await PickQuickPlayback.play(workID, resumes: resumesPlayback, player: player, context: context)
            guard !Task.isCancelled else { return }
            quickPlaybackError = failure
        }
    }

    private var showingWorks: Bool { categoryFilter != nil || category == .works }
    private var filtersWithoutCharacters: Bool { supportsRoleSearch && audioFilter == .withoutCharacters }
    private var supportsRoleSearch: Bool { categoryFilter == nil && category == .works }
    private var libraryRandomSeed: UInt64 { UInt64(libraryRandomSeedText) ?? 42 }
    private var favoriteWorkIDs: Set<UUID> {
        preparedPeople.favoriteWorkIDs
    }
    private var activeFavoriteWorkIDs: Set<UUID> {
        rosterFavoritesOnly && (categoryFilter != nil || category != .characters) ? favoriteWorkIDs : []
    }
    private func eligibleWorks(favoriteIDs: Set<UUID>) -> [Work] {
        if filtersWithoutCharacters && (!informationLoaded || !peopleLoaded || !preparedPeople.ready) { return [] }
        let associatedIDs = preparedPeople.associatedWorkIDs
        guard audioFilter != .all || rosterFavoritesOnly else { return works }
        return works.filter {
            !$0.isDeleted && audioFilter.matches(audioCount: $0.audioCount, fileCount: $0.fileCount, hasOpenListSource: $0.openListSource != nil,
                                                    hasCharacters: associatedIDs.contains($0.id))
                && (!rosterFavoritesOnly || favoriteIDs.contains($0.id))
        }
    }
    private var activeSort: Binding<LibrarySort> { showingWorks ? $sort : $indexSort }
    private var activeDescending: Binding<Bool> { showingWorks ? $descending : $indexDescending }

    private var heading: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("花名册")
                .font(.system(size: 36, weight: .regular, design: .rounded))
                .tracking(3)
                .padding(.vertical, 8)
                .foregroundStyle(theme.palette.primaryText)
                .shadow(color: theme.palette.primaryText.opacity(0.9), radius: 0, x: 0.6)
                .shadow(color: theme.palette.primaryText.opacity(0.9), radius: 0, x: -0.6)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if category == .works {
                Button { showingFileImporter = true } label: {
                    RosterToolIcon(symbol: "plus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加作品")
                .accessibilityHint("从文件添加，或先建一个档案")
            }
            if category == .actors || category == .circles {
                Button { showingBatchContributors = true } label: { RosterToolIcon(symbol: "plus") }
                    .buttonStyle(.plain).disabled(!informationLoaded)
                    .accessibilityLabel("批量填写" + (category == .actors ? "CV" : "社团"))
            }
            if categoryFilter == nil && category == .characters {
                Button { showingTagLibrary = true } label: {
                    RosterToolIcon(symbol: "tag")
                }.buttonStyle(.plain).disabled(!informationLoaded)
                    .accessibilityLabel("管理标签库")
            }
            Button {
                showingSearch.toggle()
                if showingSearch { searchFocused = true } else { query = "" }
            } label: {
                RosterToolIcon(symbol: showingSearch ? "xmark" : "magnifyingglass", active: showingSearch)
            }.buttonStyle(.plain).foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel(showingSearch ? "关闭搜索" : "搜索\(searchDescription)")
            Button { headingMode.wrappedValue = headingMode.wrappedValue.next } label: {
                RosterToolIcon(symbol: headingMode.wrappedValue.symbol)
            }.buttonStyle(.plain)
                .foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel("展示方式：\(headingMode.wrappedValue.title)")
                .accessibilityHint("切换为\(headingMode.wrappedValue.next.title)")
        }
        .background(alignment: .topLeading) {
            Image("RosterCornerBotanical")
                .resizable().renderingMode(.template).scaledToFit()
                .foregroundStyle(theme == .day ? theme.palette.accent : theme.palette.primaryText)
                .frame(width: 300, height: 200)
                .opacity(theme == .day ? 0.22 : 0.25)
                .mask {
                    LinearGradient(colors: [.white, .white, .clear], startPoint: .leading, endPoint: .trailing)
                        .mask(LinearGradient(colors: [.white, .white, .clear], startPoint: .top, endPoint: .bottom))
                }
                .offset(x: -35, y: -58)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var rosterRandomSeed: Binding<UInt64> {
        Binding(get: { UInt64(rosterRandomSeedText) ?? 42 }, set: { rosterRandomSeedText = String($0) })
    }

    private var headingMode: Binding<LibraryDisplayMode> {
        category == .characters ? $rosterMode : $mode
    }

    @ViewBuilder
    private var categories: some View {
        if theme == .night {
            primaryCategories.padding(4)
                .background {
                    NightReferenceGlass(radius: 28)
                        .overlay { Capsule().fill(theme.palette.backgroundBottom.opacity(0.22)) }
                }
        } else {
            primaryCategories.padding(4).homeGlass(radius: 28, showsFlowers: false)
        }
    }

    private var primaryCategories: some View {
        HStack(spacing: 4) {
            ForEach(LibraryTab.allCases) { option in
                Button { category = option } label: {
                    Text(option.title)
                        .font(.system(.headline, design: .serif).weight(category == option ? .semibold : .medium))
                        .foregroundStyle(category == option ? theme.palette.surface : theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background {
                            if category == option {
                                Capsule()
                                    .fill(LinearGradient(colors: [theme.palette.accent.opacity(0.85), theme.palette.accent],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .shadow(color: theme.palette.surface.opacity(0.18), radius: 5, y: 2)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category == option ? "\(option.title)，当前分类" : option.title)
                .accessibilityAddTraits(category == option ? .isSelected : [])
            }
        }
    }

    private func resultCountText(eligible: [Work], orderedCount: Int) -> String {
        guard informationLoaded else { return "正在整理…" }
        if showingWorks { return "\(orderedCount) 部作品" }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = Set(eligible.flatMap { information[$0.id]?.categoryFilters(for: librarySection) ?? [] })
            .filter { needle.isEmpty || $0.name.localizedStandardContains(needle) }
        return "\(names.count) \(librarySection == .actors ? "位 CV" : "个社团")"
    }
    private var sortDescription: String {
        activeSort.wrappedValue == .title && !showingWorks ? "名称" : activeSort.wrappedValue.title
    }

    private var searchDescription: String {
        if categoryFilter != nil || category != .characters {
            if supportsRoleSearch { return "作品、CV、社团、角色" }
            return showingWorks ? "作品、CV、社团" : librarySection.title
        }
        return "角色"
    }

    private var searchField: some View {
        HStack {
            TextField("搜索\(searchDescription)", text: $query)
                .focused($searchFocused).textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("清除搜索")
            }
        }
        .padding(14).homeGlass(radius: 18, showsFlowers: false)
    }

    private func controls(countText: String) -> some View {
        RosterControlsRow(enlarged: true, keepsSingleLine: true) {
            librarySummary(countText: countText)
        } tools: {
            libraryTools
        }.buttonStyle(.plain)
    }

    private func librarySummary(countText: String) -> some View {
        HStack(spacing: 4) {
            Text(countText)
            Text("·").accessibilityHidden(true)
            Text(sortDescription)
            if activeSort.wrappedValue != .random {
                Image(systemName: activeDescending.wrappedValue ? "arrow.down" : "arrow.up").font(.caption2)
            }
        }.font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .modifier(RosterSummaryFrame(enlarged: true))
    }

    private var libraryTools: some View {
        HStack(spacing: 4) {
            if activeSort.wrappedValue == .random {
                Button { libraryRandomSeedText = String(UInt64.random(in: 0...UInt64.max)) } label: {
                    RosterToolIcon(symbol: "shuffle", subdued: true, enlarged: true)
                }.accessibilityLabel("随机换一批")
            }
            Button { rosterFavoritesOnly.toggle() } label: {
                RosterToolIcon(symbol: rosterFavoritesOnly ? "heart.fill" : "heart",
                               active: rosterFavoritesOnly, subdued: true, enlarged: true)
            }
            .accessibilityLabel("最爱人物筛选")
            .accessibilityValue(rosterFavoritesOnly ? "已开启" : "已关闭")
            .accessibilityAddTraits(rosterFavoritesOnly ? .isSelected : [])
            if categoryFilter == nil && category == .works {
                Button { showingFilters.toggle() } label: {
                    RosterToolIcon(symbol: "line.3.horizontal.decrease",
                                   active: audioFilter != .all,
                                   subdued: true, enlarged: true)
                }
                .accessibilityLabel("作品筛选")
                .accessibilityValue(audioFilter.title)
                .popover(isPresented: $showingFilters, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                    CompactOptionPopover(rowCount: LibraryAudioFilter.workCases.count, width: 180) {
                        ForEach(LibraryAudioFilter.workCases) { option in
                            CompactOptionRow(title: option.title, selected: audioFilter == option) {
                                audioFilter = option; showingFilters = false
                            }
                        }

                    }
                }
            }
            Button { showingSort.toggle() } label: {
                RosterToolIcon(symbol: "arrow.up.arrow.down", subdued: true, enlarged: true)
            }
            .popover(isPresented: $showingSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                sortingPanel.presentationCompactAdaptation(.popover)
            }
            .accessibilityLabel("排序方式：\(sortDescription)")
        }.fixedSize(horizontal: true, vertical: false)
    }

    private var sortingPanel: some View {
        CompactOptionPopover(rowCount: LibrarySort.allCases.count - (showingWorks ? 0 : 1) + (activeSort.wrappedValue == .random ? 0 : 2),
                             dividerCount: activeSort.wrappedValue == .random ? 1 : 2) {
            ForEach(LibrarySort.allCases.filter { $0 != .totalListening && $0 != .totalSpending && (showingWorks || $0 != .released) }) { option in
                sortingOption(option)
            }
            CompactOptionDivider()
            sortingOption(.totalListening)
            sortingOption(.totalSpending)
            if activeSort.wrappedValue != .random {
                CompactOptionDivider()
                ForEach([false, true], id: \.self) { reversed in
                    CompactOptionRow(title: reversed ? "降序" : "升序",
                                     symbol: reversed ? "arrow.down" : "arrow.up",
                                     selected: activeDescending.wrappedValue == reversed) {
                        activeDescending.wrappedValue = reversed
                        showingSort = false
                    }
                }
            }
        }
    }

    private func sortingOption(_ option: LibrarySort) -> some View {
        CompactOptionRow(title: option == .title && !showingWorks ? "名称" : option.title,
                         selected: activeSort.wrappedValue == option) {
            activeSort.wrappedValue = option
            if option == .totalListening || option == .totalSpending { activeDescending.wrappedValue = true }
            showingSort = false
        }
    }

    private func workPage(_ items: [Work]) -> some View {
        Group {
            if mode == .list {
                LazyVStack(spacing: AppLayout.workListSpacing) {
                    ForEach(items) { work in
                        workLink(work)
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                                         count: mode == .compact ? 3 : 2),
                          alignment: .leading, spacing: 16) {
                    ForEach(items) { workLink($0) }
                }
            }
        }
    }

    private func workLink(_ work: Work) -> some View {
        NavigationLink(value: LibraryRoute.work(work.id)) {
            WorkLibraryCard(work: work, mode: mode, info: information[work.id], statistics: workStatistics(work),
                            spendingLine: sort == .totalSpending ? purchaseUnit.amountLine(information[work.id]?.price, prefix: "消费 ") : nil)
        }.buttonStyle(.plain)
    }

    private func workStatistics(_ work: Work) -> [String] {
        if sort == .totalListening {
            return ["收听 \(ListeningStatistics.time((preparedListening.values[work.id]?.seconds ?? 0)))"]
        }
        return []
    }

    private func pager(_ page: BrowsePage<Work>) -> some View {
        BrowsePager(page: $currentPage, count: page.count, jump: {
            pageInput = String(page.number); showingPageJump = true
        })
    }

    private var authorWorks: [Work] {
        guard let categoryFilter else { return [] }
        return works.filter {
            !$0.isDeleted && categoryFilter.matches(information[$0.id])
        }
    }

    private var authorStatistics: some View {
        LibraryAuthorStatistics(works: authorWorks, information: information,
                                showingAuthorStatistics: $showingAuthorStatistics,
                                showingAuthorSpending: $showingAuthorSpending)
    }

    private func orderedWorks(from eligible: [Work]) -> [Work] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let roleMatches = supportsRoleSearch && !needle.isEmpty
            ? matchingRoleWorkIDs(needle) : []
        let matching = eligible.filter { work in
            if let categoryFilter,
               !categoryFilter.matches(information[work.id]) {
                return false
            }
            return needle.isEmpty || work.displayTitle.localizedStandardContains(needle)
                || (information[work.id]?.actors.localizedStandardContains(needle) ?? false)
                || (information[work.id]?.circle.localizedStandardContains(needle) ?? false)
                || roleMatches.contains(work.id)
        }
        let listening = sort == .totalListening ? preparedListening.values.mapValues(\.seconds) : [:]
        return matching.sorted { left, right in
            let comparison: ComparisonResult
            if sort == .random {
                let lhs = LibrarySort.randomRank(left.id.uuidString, seed: libraryRandomSeed)
                let rhs = LibrarySort.randomRank(right.id.uuidString, seed: libraryRandomSeed)
                return lhs == rhs ? left.id.uuidString < right.id.uuidString : lhs < rhs
            } else if sort == .totalListening {
                let lhs = listening[left.id] ?? 0, rhs = listening[right.id] ?? 0
                comparison = lhs == rhs ? .orderedSame : (lhs < rhs ? .orderedAscending : .orderedDescending)
            } else if sort == .totalSpending {
                let lhs = information[left.id]?.price, rhs = information[right.id]?.price
                if (lhs != nil) != (rhs != nil) { return lhs != nil }
                comparison = lhs == rhs ? .orderedSame : (lhs! < rhs! ? .orderedAscending : .orderedDescending)
            } else if sort == .title {
                comparison = left.displayTitle.localizedStandardCompare(right.displayTitle)
            } else {
                let lhs = sortDate(left), rhs = sortDate(right)
                if lhs == nil && rhs != nil { return false }
                if lhs != nil && rhs == nil { return true }
                comparison = lhs == rhs ? .orderedSame : (lhs! < rhs! ? .orderedAscending : .orderedDescending)
            }
            if comparison == .orderedSame { return left.id.uuidString < right.id.uuidString }
            return comparison == (descending ? .orderedDescending : .orderedAscending)
        }
    }

    private func matchingRoleWorkIDs(_ needle: String) -> Set<UUID> {
        var workIDs = Set<UUID>()
        for role in preparedPeople.entries {
            if role.name.localizedStandardContains(needle) {
                workIDs.formUnion(role.workIDs)
            } else {
                for source in role.sources where source.name.localizedStandardContains(needle) {
                    workIDs.insert(source.id)
                }
            }
        }
        return workIDs
    }
    private func sortDate(_ work: Work) -> Date? {
        switch sort {
        case .listened: preparedListening.values[work.id]?.lastListened
        case .released: information[work.id]?.released
        case .purchased: information[work.id]?.purchased
        default: work.importedAt
        }
    }
    private func clampPage() {
        guard showingWorks else { return }
        currentPage = BrowsePage(orderedWorks(from: eligibleWorks(favoriteIDs: activeFavoriteWorkIDs)), page: currentPage, size: pageSize).number
    }
}

/// 作品、角色、CV 与社团各自保留独立入口。
enum LibraryTab: String, CaseIterable, Identifiable {
    case works, characters, actors, circles
    var id: String { rawValue }
    var title: String {
        switch self {
        case .works: "作品"
        case .characters: "角色"
        case .actors: "CV"
        case .circles: "社团"
        }
    }
}

private struct RosterQuickPlaybackPicker: View {
    let choices: [PickQuickPlayback.WorkChoice]
    let information: [UUID: LibraryWorkInfo]
    let dismiss: () -> Void
    let select: (UUID) -> Void
    @AppStorage(WorkNamePrivacy.key) private var hidesWorkNames = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture(perform: dismiss)
                .accessibilityHidden(true)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        Button { select(choice.id) } label: {
                            CollectionWorkLabel(title: choice.title, cover: information[choice.id]?.cover)
                                .frame(minHeight: 64)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(hidesWorkNames ? "播放作品 \(index + 1)" : "播放 \(choice.title)")
                    }
                }
            }
            .buttonStyle(.plain)
            .frame(height: min(CGFloat(choices.count) * 68, 340))
            .padding(12)
            .frame(maxWidth: 340)
            .appGlass()
            .padding(.horizontal, 24)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("选择播放作品")
            .accessibilityAction(.escape, dismiss)
        }
    }
}
