import SwiftUI
import SwiftData

private enum WorkListPanel: String, Identifiable {
    case edit, addWorks, members
    var id: Self { self }
}

struct WorkListDetailView: View {
    let list: WorkList
    @AppStorage("collections.hideWorkPlayButtons") private var hidesPlayButtons = false
    @AppStorage("collections.showWorkReviews") private var showsReviews = true
    @AppStorage("collections.workMemberDisplayMode") private var mode: LibraryDisplayMode = .list
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsDelete = false
    @State private var deleteError: String?
    @Environment(\.appTheme) private var theme
    @AppStorage("collections.workMemberSort") private var memberSort: CollectionMemberSort = .listOrder
    @AppStorage("collections.workMemberDescending") private var memberDescending = true
    @State private var randomSeed: UInt64 = .random(in: 0...UInt64.max)
    @State private var showingOptions = false
    @State private var pendingOptionsPanel: WorkListPanel?
    @State private var panel: WorkListPanel?
    @State private var reviewing: WorkListItem?
    @State private var addingWorkToList: Work?
    @State private var removesItem: WorkListItem?
    @State private var confirmsRemove = false
    @Environment(PlaybackStore.self) private var player
    @State private var working = false
    @State private var operation: Task<Void, Never>?
    @State private var playbackError: String?
    @State private var information: [UUID: LibraryWorkInfo] = [:]

    private var entries: [WorkListItem] { list.visibleItems }

    @State private var currentPage = 1
    private var memberPage: BrowsePage<WorkListItem> { BrowsePage(orderedEntries, page: currentPage, size: itemsPerPage) }
    var body: some View {
        ScrollViewReader { proxy in
            memberContent
                .browsePageTransition(page: currentPage) { proxy.scrollTo("membersTop", anchor: .top) }
        }
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .onChange(of: memberSort) { currentPage = 1 }
        .onChange(of: memberDescending) { currentPage = 1 }
        .onChange(of: randomSeed) { currentPage = 1 }
        .onChange(of: orderedEntries.map(\.id)) { currentPage = min(currentPage, memberPage.count) }
        .background { AppAtmosphere() }
        .foregroundStyle(theme.palette.primaryText)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Collection").font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
            }
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) { toolbarButtons }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) { toolbarButtons }
            }
        }
        .sheet(item: $panel) { panel in
            switch panel {
            case .edit: WorkListEditor(list: list, information: information)
            case .addWorks: WorkListWorkPicker(list: list)
            case .members: WorkListMembersEditor(list: list, information: information) { memberSort = .listOrder; memberDescending = true }
            }
        }
        .sheet(item: $reviewing) { WorkListReviewEditor(item: $0) }
        .sheet(item: $addingWorkToList) { work in
            WorkAddToListSheet(work: work, excludingListID: list.id)
        }
        .confirmationDialog("从当前收藏夹移出这部作品？", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("移出作品", role: .destructive) {
                guard let item = removesItem else { return }
                removesItem = nil
                do {
                    let remaining = list.orderedItems.filter { $0.id != item.id }.map(\.id)
                    try CollectionStore.editMembers(list, ids: remaining, customOrder: list.usesCustomOrder, context: context)
                } catch { deleteError = "未能移出作品，请重试。\n\(error.localizedDescription)" }
            }
        } message: { Text("此操作会移除这部作品及其在此收藏夹中的短评。资料库里的作品和文件会保留。") }
        .onDisappear { operation?.cancel() }
        .alert("未能播放", isPresented: Binding(get: { playbackError != nil }, set: { if !$0 { playbackError = nil } })) {
            Button("好", role: .cancel) { playbackError = nil }
        } message: { Text(playbackError ?? "") }

        .alert("未能完成操作", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("好", role: .cancel) { deleteError = nil }
        } message: { Text(deleteError ?? "") }
        .task(id: HomeGreetingCatalog.Snapshot.unique(entries.compactMap(\.work))) {
            let loaded = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(entries.compactMap(\.work)),
                                                               includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            information = loaded.information
        }
    }
    private var memberContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CollectionDetailHeader(title: list.name, detail: list.detail,
                                       cover: list.coverWork.flatMap { information[$0.id]?.cover })
                CollectionPlaybackActions(play: { startPlayback(shuffled: false) },
                                          shuffle: { startPlayback(shuffled: true) })
                    .disabled(working || entries.isEmpty).padding(.top, AppLayout.rowSpacing)
                CollectionMemberControls(count: "\(entries.count) 部作品", options: [.listOrder, .title, .imported, .random], sort: $memberSort, descending: $memberDescending, reshuffle: { randomSeed = .random(in: 0...UInt64.max) }, adjustOrder: { panel = .members }, showReviews: mode == .list ? $showsReviews : nil).padding(.top, AppLayout.controlsRowSpacing)
                Color.clear.frame(height: 0).id("membersTop")
                if entries.isEmpty {
                    ContentUnavailableView("收藏夹还没有作品", systemImage: "folder",
                        description: Text("从右上角菜单添加作品。"))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: mode == .list ? 1 : (mode == .compact ? 3 : 2)), alignment: .leading, spacing: mode == .list ? AppLayout.listSpacing : 16) {
                    ForEach(memberPage.items) { entry in
                        if let work = entry.work {
                            Group {
                                if mode == .list {
                                    CollectionWorkRow(work: work, information: information[work.id],
                                                      trackID: hidesPlayButtons ? nil : resumeTrack(work)?.id,
                                                      review: showsReviews ? entry.review : "", showsPlayButton: !hidesPlayButtons,
                                                      onAddToList: { addingWorkToList = work },
                                                      onEditReview: { reviewing = entry },
                                                      onRemove: { removesItem = entry; confirmsRemove = true }) { play(work) }
                                } else {
                                    NavigationLink(value: LibraryRoute.work(work.id)) {
                                        WorkLibraryCard(work: work, mode: mode, info: information[work.id])
                                    }.buttonStyle(.plain)
                                        .overlay(alignment: .topLeading) {
                                            if !hidesPlayButtons {
                                                CollectionPlayButton(trackID: resumeTrack(work)?.id) { play(work) }.padding(8)
                                            }
                                        }
                                }
                            }.disabled(working)
                        }
                    }
                }.padding(.top, AppLayout.controlsRowSpacing)
                BrowsePager(page: $currentPage, count: memberPage.count)
            }.padding(.horizontal, AppLayout.pageHorizontalInset).padding(.top, 16).padding(.bottom, 24)
                .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
        }
    }

    private var toolbarButtons: some View {
        HStack(spacing: 8) {
                Button { mode = mode.next } label: { RosterToolIcon(symbol: mode.symbol) }
                    .accessibilityLabel("展示方式：\(mode.title)").accessibilityHint("切换为\(mode.next.title)")
                    .accessibilityIdentifier("collection.work.displayMode")
                Button { showingOptions = true } label: { RosterToolIcon(symbol: "ellipsis") }
                    .accessibilityLabel("收藏夹设置")
                    .popover(isPresented: $showingOptions) {
                        CompactOptionPopover(rowCount: 5, dividerCount: 1, width: 180) {
                            CompactOptionRow(title: "编辑收藏夹", symbol: "pencil") { openFromOptions(.edit) }
                            CompactOptionRow(title: "添加作品", symbol: "plus") { openFromOptions(.addWorks) }
                            CompactOptionRow(title: "批量编辑", symbol: "checklist") { openFromOptions(.members) }.disabled(entries.isEmpty)
                            CompactOptionRow(title: "隐藏播放按钮", symbol: "eye.slash", selected: hidesPlayButtons) {
                                hidesPlayButtons.toggle()
                                showingOptions = false
                            }.accessibilityIdentifier("collection.work.hidePlayButtons")
                            CompactOptionDivider()
                            CompactOptionRow(title: "删除收藏夹", symbol: "trash") { confirmsDelete = true }.foregroundStyle(.red)
                        }
                        .onDisappear {
                            guard let pendingOptionsPanel else { return }
                            self.pendingOptionsPanel = nil
                            panel = pendingOptionsPanel
                        }
                        .confirmationDialog("删除这个收藏夹？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("删除收藏夹", role: .destructive) {
                                do { try CollectionStore.deleteWorkList(list, context: context); dismiss() }
                                catch { deleteError = "未能删除收藏夹，请重试。\n\(error.localizedDescription)" }
                            }
                        } message: { Text("只删除收藏夹及其成员引用，资料库中的作品、音轨和媒体文件会保留。") }
                    }
        }.buttonStyle(.plain).fixedSize()
    }

    private func openFromOptions(_ selection: WorkListPanel) {
        pendingOptionsPanel = selection
        showingOptions = false
    }

    private var orderedEntries: [WorkListItem] {
        let ranked: [WorkListItem]
        switch memberSort {
        case .random: return CollectionMemberSort.randomized(entries, seed: randomSeed)
        case .title:
            ranked = entries.sorted {
                let left = $0.work?.displayTitle ?? ""
                let right = $1.work?.displayTitle ?? ""
                return left == right ? $0.position < $1.position : left.localizedStandardCompare(right) == .orderedDescending
            }
        case .imported:
            ranked = entries.sorted {
                let left = $0.work?.importedAt ?? .distantPast
                let right = $1.work?.importedAt ?? .distantPast
                return left == right ? $0.position < $1.position : left > right
            }
        case .listOrder, .duration: ranked = entries
        }
        return memberSort == .listOrder || memberDescending ? ranked : Array(ranked.reversed())
    }

    private func resumeTrack(_ work: Work) -> Track? {
        let excluded = WorkAudioManagementStore.excludedPaths(for: work)
        let tracks = work.tracks.filter { WorkVisibility.allows($0) && !excluded.contains($0.relativePath) }
        if let current = tracks.first(where: { $0.id == player.currentTrack?.id }) { return current }
        return tracks.filter { $0.lastListenedAt != nil }.max { $0.lastListenedAt! < $1.lastListenedAt! }
            ?? tracks.min { $0.defaultOrder < $1.defaultOrder }
    }

    private func startPlayback(shuffled: Bool) {
        guard !working else { return }
        let works = orderedEntries.compactMap(\.work)
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                var items = try await PlaybackQueueItem.items(for: works, context: context)
                guard !Task.isCancelled, !list.isDeleted else { return }
                let memberIDs = Set(list.visibleItems.compactMap { $0.work?.id })
                items = items.filter { item in
                    guard WorkVisibility.allows(item.track), let workID = item.track.work?.id else { return false }
                    return memberIDs.contains(workID)
                }
                if shuffled { items.shuffle() }
                guard let first = items.first else {
                    playbackError = "这个收藏夹没有可播放音轨。"
                    return
                }
                if !player.play(track: first.track, cover: first.cover, subtitle: first.subtitle,
                                queue: items, queueName: list.name) {
                    playbackError = player.error ?? "未能播放这个收藏夹。"
                }
            } catch is CancellationError { }
            catch { playbackError = error.localizedDescription }
        }
    }

    private func play(_ work: Work) {
        guard !working, let track = resumeTrack(work) else { playbackError = "这部作品没有可播放音轨。"; return }
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                let presentation = try await TrackStore.loadPresentation(for: work, context: context)
                let items = PlaybackQueueItem.items(for: work, presentation: presentation)
                try Task.checkCancellation()
                guard let selected = items.first(where: { $0.id == track.id }) else {
                    playbackError = "这条音轨暂时不能播放。"; return
                }
                if !player.play(track: track, cover: selected.cover, subtitle: selected.subtitle, queue: items) {
                    playbackError = player.error
                }
            } catch is CancellationError { }
            catch { playbackError = error.localizedDescription }
        }
    }

}
