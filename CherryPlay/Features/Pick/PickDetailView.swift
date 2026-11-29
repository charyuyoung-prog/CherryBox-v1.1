import SwiftUI
import SwiftData

/// 人物名片引用作品摘录和用户修改，关联作品仍进入原作品详情。
struct PickDetailView: View {
    let entry: PickEntry
    var showsMiniPlayer = false
    var tagSuggestions: [PickTag] = []
    @ScaledMetric(relativeTo: .title) private var nameTitleSize: CGFloat = 24
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var preparedPeople = PreparedPeople()
    @State private var preparedListening = PreparedListening()
    @State private var preparedWorks = PreparedRelatedWorks()
    @State private var confirmsTrash = false
    @Environment(\.showPlayer) private var showPlayer
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumesPlayback = true
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var sources: [PickSource] = []
    @State private var automaticEntries: [PickEntry] = []
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var unreadable = 0
    @State private var purchases: [PurchaseRecord] = []
    @State private var favoriteError: String?
    @State private var editing = false
    @State private var editingTags = false
    @State private var editingPhoto = false
    @State private var merging = false
    @State private var choosingRelatedWork = false
    @State private var quickPlaybackTask: Task<Void, Never>?
    @State private var quickPlaybackError: String?
    @State private var panel: Panel = .introduction

    private enum Panel { case works, introduction }

    private var profile: PickProfile? { profiles.first { $0.catalogID == entry.id } }
    private var selected: [Work] { preparedWorks.works }
    // body只读准备好的值；不能在导航／布局更新中重新遍历人物库。
    private var current: PickEntry { preparedPeople.entries.first { $0.id == entry.id } ?? entry }

    init(entry: PickEntry, showsMiniPlayer: Bool = false, tagSuggestions: [PickTag] = []) {
        self.entry = entry
        self.showsMiniPlayer = showsMiniPlayer
        self.tagSuggestions = tagSuggestions
        let id = entry.id
        let legacy = entry.legacyIDs
        let workIDs = entry.workIDs
        // 自动来源及后续手动关联／归并都在查询中覆盖，不为单人物查询整库作品。
        _works = Query(filter: #Predicate<Work> { work in
            !work.isHidden && work.trashedAt == nil &&
                (workIDs.contains(work.id) || work.characterProfiles.contains { profile in
                    profile.catalogID == id || profile.mergedIntoCatalogID == id
                })
        }, sort: \Work.importedAt, order: .reverse)
        _profiles = Query(filter: #Predicate<PickProfile> {
            $0.catalogID == id || $0.mergedIntoCatalogID == id || legacy.contains($0.catalogID)
        })
    }

    private var base: PickEntry {
        // 传给编辑器的来源快照不含自定义字段，便于准确保留未编辑资料的跟随状态。
        let visible = current
        var base = visible
        if let source = visible.sources.first { base.name = source.name; base.actor = source.actor }
        base.silhouette = nil
        return base.usingSource(profile?.sourceWorkID)
    }

    private var page: some View {
        let person = current
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                identityCard(person)
                DetailCategoryBar(options: [Panel.introduction, .works], selection: $panel) {
                    $0 == .introduction ? "人物介绍" : "相关作品"
                }.accessibilityLabel("人物名片内容")
                if panel == .introduction {
                    introductionPanel(person)
                } else {
                    relatedWorksPanel(person)
                }
                if unreadable > 0 {
                    Text("\(unreadable) 部作品的资料暂时无法读取。").font(.footnote).foregroundStyle(theme.palette.secondaryText)
                }
            }.padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 750, alignment: .leading).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .safeAreaInset(edge: .bottom) { if showsMiniPlayer { MiniPlayerView { showPlayer() } } }
        .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { profileToolbar }
    }

    var body: some View {
        let person = current
        return page
        .onChange(of: profile?.trashedAt) { if profile?.trashedAt != nil { dismiss() } }
        .onChange(of: profile?.mergedIntoCatalogID) { if profile?.mergedIntoCatalogID != nil { dismiss() } }
        .alert("移入角色回收站？", isPresented: $confirmsTrash) {
            Button("取消", role: .cancel) { }
            Button("移入回收站", role: .destructive) {
                do { try PickTrashStore.move(person, in: context); dismiss() }
                catch { favoriteError = error.localizedDescription }
            }
        } message: {
            Text("角色暂时从花名册和首页移除，作品、音轨及作品统计保留。30天内可从「设定 → 回收站 → 角色」恢复；到期后永久清除角色整理资料。")
        }
        .alert("无法保存最爱", isPresented: Binding(
            get: { favoriteError != nil }, set: { if !$0 { favoriteError = nil } }
        )) {
            Button("好", role: .cancel) { favoriteError = nil }
        } message: { Text(favoriteError ?? "") }
        .sheet(isPresented: $choosingRelatedWork) {
            LibraryNavigationStack {
                ScrollView {
                    relatedWorkList(person).padding(20).frame(maxWidth: 750).frame(maxWidth: .infinity)
                }.background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText)
                    .navigationTitle("选择相关作品").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { choosingRelatedWork = false } } }
            }
        }
        .sheet(isPresented: $editing) { PickProfileEditor(entry: base, profile: profile, works: selected) }
        .sheet(isPresented: $merging) { PickMergeSheet(source: person) }
        .sheet(isPresented: $editingPhoto) { PickPhotoEditor(entry: person, works: selected, profile: profile) }
        .sheet(isPresented: $editingTags) { PickTagEditor(entry: person, suggestions: tagSuggestions) }
        .task(id: HomeGreetingCatalog.Snapshot.unique(selected)) {
            await loadSources()
        }
        .prepareListening(preparedListening, works: selected)
        .prepareRelatedWorks(preparedWorks, entry: entry, works: works, profiles: profiles)
        .preparePeople(preparedPeople, automatic: automaticEntries.isEmpty ? [entry] : automaticEntries, sources: sources, profiles: profiles)

    }

    @ToolbarContentBuilder private var profileToolbar: some ToolbarContent {
            ToolbarItem(placement: .principal) {
                Text("Profile").font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                    .foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("编辑人物资料", systemImage: "pencil") { editing = true }
                    Button("更换人物照片", systemImage: "photo") { editingPhoto = true }
                    Button("标签管理", systemImage: "tag") { editingTags = true }
                    Button("归并到已有名片", systemImage: "person.2") { merging = true }
                    if profiles.contains(where: { $0.mergedIntoCatalogID == entry.id }) {
                        NavigationLink { [targetID = entry.id] in PickMergeRecordsView(targetID: targetID) } label: { Label("归并记录", systemImage: "doc.text") }
                    }
                    Button("移入角色回收站", systemImage: "trash", role: .destructive) { confirmsTrash = true }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("人物名片选项")
            }
    }

    private func loadSources() async {
        let loaded = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(selected), includingInformation: true)
        guard !Task.isCancelled else { return }
        let worker = Task.detached(priority: .userInitiated) {
            loaded.sources.compactMap { source -> PurchaseRecord? in
                guard !Task.isCancelled else { return nil }
                return PurchaseRecord(id: source.id, overview: source.overview, customCV: source.customCV,
                    customCVAliases: source.customCVAliases, preparedInformation: loaded.information[source.id])
            }
        }
        let records = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled else { return }
        sources = loaded.sources; information = loaded.information; unreadable = loaded.unreadableSources
        purchases = records; automaticEntries = loaded.automatic
    }

    private func introductionPanel(_ person: PickEntry) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            let sections = person.detailLayout.sections.filter { $0 != .keywords || !person.tags.isEmpty }
            ForEach(sections, id: \.self) { section in
                VStack(alignment: .leading, spacing: 12) {
                    switch section {
                    case .information:
                        basicInformation(person)
                    case .keywords:
                        profileSectionHeader("关键词", showsManagement: true)
                        tagsContent(person)
                    case .introduction:
                        profileSectionHeader("个人简介")
                        if person.introduction.isEmpty {
                            Text("暂无个人简介")
                                .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                        } else {
                            Text(notes(person.introduction)).font(.subheadline).lineSpacing(5).textSelection(.enabled)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16).appGlass()
            }
        }
    }

    @ViewBuilder private func basicInformation(_ person: PickEntry) -> some View {
        profileSectionHeader("基本信息")
        if person.fields.isEmpty {
            Text("暂无基本信息")
                .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
        }
        let fields = person.detailLayout.displayFields(person.fields)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16),
                                 count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 12) {
            ForEach(fields.indices, id: \.self) { index in
                let field = fields[index]
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(field.label).font(.caption)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(theme.palette.secondaryText)
                    .frame(width: typeSize.isAccessibilitySize ? 72 : 28)
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(field.value.isEmpty ? "未填写" : field.value).font(.subheadline)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// 三张资料卡共用标题行高度和分隔线，避免按钮改变标题的位置。
    private func profileSectionHeader(_ title: String, showsManagement: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 12) {
                Text(title).font(.system(.headline, design: .rounded).weight(.semibold))
                    .foregroundStyle(theme.palette.accent)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background {
                        Capsule()
                            .fill(LinearGradient(colors: [theme.palette.accent.opacity(theme == .day ? 0.12 : 0.16), theme.palette.accent.opacity(theme == .day ? 0.035 : 0.06)],
                                                 startPoint: .leading, endPoint: .trailing))
                    }
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if showsManagement {
                    Button("管理", systemImage: "slider.horizontal.3") { editingTags = true }
                        .font(.subheadline).frame(minHeight: 36)
                        .accessibilityLabel("标签管理")
                }
            }.frame(minHeight: 36, alignment: .center)
            Rectangle().fill(theme.palette.accent.opacity(theme == .day ? 0.16 : 0.24)).frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private func relatedWorksPanel(_ person: PickEntry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if selected.isEmpty { ContentUnavailableView("暂时没有可见作品", systemImage: "eye.slash") }
            if selected.count > 1 {
                Button { choosingRelatedWork = true } label: {
                    RelatedItemsSummaryCard(title: "相关作品", countText: "\(selected.count) 部作品", hint: "打开相关作品列表")
                }.buttonStyle(.plain)
            } else {
                relatedWorkList(person)
            }
            statisticsCard
            ListeningCheckInCalendar(works: selected)
        }
    }
    private func relatedWorkList(_ person: PickEntry) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(selected) { work in
                PickRelatedWorkCard(work: work, info: information[work.id], showsMiniPlayer: showsMiniPlayer,
                                    roleActor: person.actor(in: work.id) ?? "", onQuickPlay: startQuickPlayback)
            }
        }
        .alert("无法播放", isPresented: Binding(
            get: { quickPlaybackError != nil }, set: { if !$0 { quickPlaybackError = nil } }
        )) { Button("好", role: .cancel) { quickPlaybackError = nil } }
        message: { Text(quickPlaybackError ?? "") }
        .onDisappear {
            quickPlaybackTask?.cancel()
            quickPlaybackTask = nil
            quickPlaybackError = nil
        }
    }

    private func startQuickPlayback(_ workID: UUID) {
        quickPlaybackTask?.cancel()
        quickPlaybackError = nil
        quickPlaybackTask = Task { @MainActor in
            let failure = await PickQuickPlayback.play(workID, resumes: resumesPlayback, player: player, context: context)
            guard !Task.isCancelled else { return }
            quickPlaybackError = failure
        }
    }

    private func identityCard(_ person: PickEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PickPortrait(cover: person.cover, silhouette: person.silhouette, photo: person.photo, photoURL: person.photoURL, builtinAdjustment: person.builtinAdjustment)
                .frame(height: typeSize.isAccessibilitySize ? 280 : 320)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(alignment: .topTrailing) {
                    favoriteButton(person).padding(6)
                }
            ZStack(alignment: .bottomTrailing) {
                VStack(alignment: .center, spacing: 6) {
                    Text(person.name).font(.system(size: nameTitleSize, weight: .semibold, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                    if !person.creditedActors.isEmpty {
                        Text("CV · \(person.creditedActors.joined(separator: "、"))").font(.body)
                            .foregroundStyle(theme.palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.multilineTextAlignment(.center)
                    .padding(.horizontal, 64)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .center)
                    .accessibilityElement(children: .combine)
                HomeFloralEtching(theme: theme, showsWholeFlower: true)
                    .frame(width: 76, height: 64).opacity(1.5).offset(x: 8, y: 8)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).appGlass()
    }

    private func favoriteButton(_ person: PickEntry) -> some View {
        return Button {
            do { try PickProfileStore.setFavorite(!person.isFavorite, for: [person], in: context) }
            catch { favoriteError = error.localizedDescription }
        } label: {
            Image(systemName: person.isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle((person.isFavorite ? theme.palette.accent : theme.palette.primaryText).opacity(0.85))
                .frame(width: 34, height: 34)
                .background(theme.palette.surface.opacity(0.3), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(person.isFavorite ? "取消最爱" : "添加到最爱")：\(person.name)")
        .accessibilityValue(person.isFavorite ? "已添加" : "未添加")
    }

    private var statisticsCard: some View {
        let ids = Set(selected.map(\.id))
        let prices = purchases.filter { ids.contains($0.id) }.compactMap(\.price)
        let loaded = !sources.isEmpty || selected.isEmpty
        let seconds = preparedListening.values.values.reduce(0) { $0 + $1.seconds }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 16) {
            metric("累计收听") {
                Text(ListeningHistory.hoursMinutes(seconds)).fixedSize(horizontal: false, vertical: true)
            }
            metric("累计消费") {
                purchaseUnit.amountLine(loaded && !prices.isEmpty ? prices.reduce(Decimal.zero, +) : nil,
                                        missing: loaded ? "未填写" : "—")
            }
        }
    }

    private func metric<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(theme.palette.secondaryText)
            value().font(.system(.title2, design: .rounded).weight(.medium)).monospacedDigit()
        }.frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .padding(16).appGlass()
    }

    private func tagsContent(_ person: PickEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(PickTagCategory.allCases) { category in
                let tags = person.tags.filter { $0.category == category }
                if !tags.isEmpty {
                    tagCategoryCell(category, tags: tags)
                }
            }
        }
    }

    private func tagCategoryCell(_ category: PickTagCategory, tags: [PickTag]) -> some View {
        PickTagLayout(spacing: 6) {
            ForEach(tags) { tag in
                TagNavigationLink(tag: tag) {
                    PickTagBadge(tag: tag)
                }.buttonStyle(.plain)
                    .accessibilityLabel("查看\(tag.name)人物合集")
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(12)
            .background(theme.palette.accent.opacity(theme == .day ? 0.045 : 0.075), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(categoryTexts.title(category))
    }

    private func notes(_ text: String) -> AttributedString {
        let clean = text.replacingOccurrences(of: #"(?m)^#{1,6}\s+"#, with: "", options: .regularExpression)
        return (try? AttributedString(markdown: clean, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(clean)
    }
}
