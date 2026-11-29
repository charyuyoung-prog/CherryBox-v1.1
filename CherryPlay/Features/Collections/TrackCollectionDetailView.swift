import SwiftUI
import SwiftData

private enum TrackCollectionPanel: String, Identifiable {
    case edit, tracks, members
    var id: Self { self }
}

struct TrackCollectionDetailView: View {
    let list: TrackCollection
    @AppStorage("collections.trackMemberDisplayMode") private var mode: LibraryDisplayMode = .list
    @AppStorage("collections.showTrackContentElements") private var showContentElements = true
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.appTheme) private var theme
    private var visibleItems: [TrackCollectionItem] {
        return list.visibleItems
    }
    @AppStorage("collections.trackMemberSort") private var memberSort: CollectionMemberSort = .listOrder
    @AppStorage("collections.trackMemberDescending") private var memberDescending = true
    @State private var randomSeed: UInt64 = .random(in: 0...UInt64.max)
    @State private var showingOptions = false
    @State private var pendingOptionsPanel: TrackCollectionPanel?
    @State private var panel: TrackCollectionPanel?
    @State private var contentElements: [UUID: String] = [:]
    @State private var covers: [UUID: URL] = [:]
    @State private var destinationTrack: Track?
    @State private var removesItem: TrackCollectionItem?
    @State private var confirmsRemove = false
    @State private var confirmsDelete = false
    @State private var message: String?
    @State private var laterFeedback: String?
    @State private var working = false
    @State private var operation: Task<Void, Never>?
    @Environment(PlaybackStore.self) private var player
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var currentPage = 1
    private struct ContentRequest: Equatable {
        let trackID: UUID
        let workID: UUID
        let path: String
        let archive: Data?
        let revision: UInt64
    }

    private var memberPage: BrowsePage<TrackCollectionItem> { BrowsePage(orderedItems, page: currentPage, size: itemsPerPage) }
    private var pageContent: some View {
        ScrollViewReader { proxy in
            memberContent
                .browsePageTransition(page: currentPage) { proxy.scrollTo("membersTop", anchor: .top) }
        }
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .onChange(of: memberSort) { currentPage = 1 }
        .onChange(of: memberDescending) { currentPage = 1 }
        .onChange(of: randomSeed) { currentPage = 1 }
        .onChange(of: orderedItems.map(\.id)) { currentPage = min(currentPage, memberPage.count) }
        .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Playlist").font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
            }
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) { toolbarButtons }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) { toolbarButtons }
            }
        }

    }

    private var toolbarButtons: some View {
        HStack(spacing: 8) {
                Button { mode = mode.next } label: { RosterToolIcon(symbol: mode.symbol) }
                    .accessibilityLabel("展示方式：\(mode.title)").accessibilityHint("切换为\(mode.next.title)")
                    .accessibilityIdentifier("collection.track.displayMode")
                Button { showingOptions = true } label: { RosterToolIcon(symbol: "ellipsis") }
                    .accessibilityLabel("播放列表设置")
                    .popover(isPresented: $showingOptions) {
                        CompactOptionPopover(rowCount: 4, dividerCount: 1, width: 180) {
                            CompactOptionRow(title: "编辑播放列表", symbol: "pencil") { openFromOptions(.edit) }
                            CompactOptionRow(title: "添加音轨", symbol: "plus") { openFromOptions(.tracks) }
                            CompactOptionRow(title: "批量编辑", symbol: "checklist") { openFromOptions(.members) }.disabled(visibleItems.isEmpty)
                            CompactOptionDivider()
                            CompactOptionRow(title: "删除播放列表", symbol: "trash") { confirmsDelete = true }.foregroundStyle(.red)
                        }
                        .onDisappear {
                            guard let pendingOptionsPanel else { return }
                            self.pendingOptionsPanel = nil
                            panel = pendingOptionsPanel
                        }
                        .confirmationDialog("删除这个播放列表？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("删除播放列表", role: .destructive) {
                                do { try CollectionStore.deleteTrackCollection(list, context: context); dismiss() }
                                catch { message = "未能删除。\n\(error.localizedDescription)" }
                            }
                        } message: { Text("资料库中的作品、音轨和媒体文件会保留。") }
                    }
        }.buttonStyle(.plain).fixedSize()
    }

    private func openFromOptions(_ selection: TrackCollectionPanel) {
        pendingOptionsPanel = selection
        showingOptions = false
    }

    var body: some View {
        pageContent
        .sheet(item: $panel) { panel in
            switch panel {
            case .edit: TrackCollectionEditor(list: list, covers: covers)
            case .tracks: TrackCollectionTrackPicker(list: list)
            case .members: TrackCollectionMembersEditor(list: list, covers: covers) { memberSort = .listOrder; memberDescending = true }
            }
        }
        .sheet(item: $destinationTrack) { TrackDestinationPicker(track: $0) }

        .confirmationDialog("从当前播放列表移出这条音轨？", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("移出音轨", role: .destructive) {
                guard let item = removesItem else { return }
                do { try CollectionStore.editTrackMembers(list, ids: list.orderedItems.filter { $0.id != item.id }.map(\.id), context: context) }
                catch { message = "未能移出音轨。\n\(error.localizedDescription)" }
                removesItem = nil
            }
        } message: { Text("仅从此播放列表移除，资料库中的音轨会保留。") }
        .alert("播放列表", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
        .task(id: coverRequests) {
            let loaded = await loadCollectionCovers(coverRequests)
            guard !Task.isCancelled else { return }
            covers = loaded
        }
        .onDisappear { operation?.cancel() }
        .task(id: laterFeedback) {
            guard laterFeedback != nil else { return }
            do {
                try await Task.sleep(for: .seconds(2))
                laterFeedback = nil
            } catch { }
        }
    }

    private var memberContent: some View {
        let page = memberPage
        let pageTracks = mode == .list && showContentElements ? page.items.compactMap(\.track) : []
        let requests = pageTracks.compactMap { track -> ContentRequest? in
            guard let work = track.work else { return nil }
            return ContentRequest(trackID: track.id, workID: work.id, path: track.relativePath,
                                  archive: work.overviewArchive,
                                  revision: MediaContentChanges.shared.version(for: work.id).presentation)
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CollectionDetailHeader(title: list.name, detail: list.detail,
                                       cover: list.coverWork.flatMap { covers[$0.id] })
                CollectionPlaybackActions(play: { startPlayback(shuffled: false) },
                                          shuffle: { startPlayback(shuffled: true) })
                    .disabled(working || visibleItems.isEmpty).padding(.top, AppLayout.rowSpacing)
                CollectionMemberControls(count: "\(visibleItems.count) 轨", options: [.listOrder, .title, .duration, .random], sort: $memberSort, descending: $memberDescending, reshuffle: { randomSeed = .random(in: 0...UInt64.max) }, adjustOrder: { panel = .members }, showContentElements: mode == .list ? $showContentElements : nil)
                    .padding(.top, AppLayout.controlsRowSpacing)
                Color.clear.frame(height: 0).id("membersTop")
                if let laterFeedback {
                    Text(laterFeedback).font(.caption).foregroundStyle(theme.palette.accent)
                }
                if visibleItems.isEmpty {
                    ContentUnavailableView("播放列表还没有音轨", systemImage: "music.note.list",
                        description: Text("从右上角菜单添加音轨。"))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: mode == .list ? 1 : (mode == .compact ? 3 : 2)), alignment: .leading, spacing: mode == .list ? AppLayout.listSpacing : 16) {
                    ForEach(page.items) { item in
                        if let track = item.track, let work = track.work {
                            Group {
                                if mode == .list {
                                    let elements = showContentElements ? contentElements[track.id] : nil
                                    CollectionMediaCard(cover: covers[work.id], trackID: track.id, play: {
                                        startPlayback(shuffled: false, startID: track.id)
                                    }, growsWithContent: elements != nil) {
                                        CollectionTrackLabel(track: track, showsArtwork: false, contentElements: elements)
                                            .contentShape(Rectangle())
                                            .contextMenu {
                                                if elements != nil { trackActions(item, track: track, work: work) }
                                            }
                                        if elements == nil { trackOptions(item, track: track, work: work) }
                                    }
                                } else {
                                    Button { startPlayback(shuffled: false, startID: track.id) } label: {
                                        LibrarySeparatedCard(cover: covers[work.id], title: track.displayTitle, subtitle: work.displayTitle,
                                                             subtitleIsWorkName: true, compact: mode == .compact, statistics: [track.duration.map(WorkPresentation.timeLabel) ?? "—"])
                                    }.buttonStyle(.plain)
                                        .overlay(alignment: .topLeading) {
                                            CollectionPlayButton(trackID: track.id) { startPlayback(shuffled: false, startID: track.id) }.padding(8)
                                        }
                                        .overlay(alignment: .topTrailing) {
                                            trackOptions(item, track: track, work: work)
                                        }
                                }
                            }.disabled(working)
                        }
                    }
                }.padding(.top, AppLayout.controlsRowSpacing)
                BrowsePager(page: $currentPage, count: page.count)
            }.padding(.horizontal, AppLayout.pageHorizontalInset).padding(.top, 16).padding(.bottom, 24)
                .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .task(id: requests) { await loadContentElements(for: pageTracks) }
    }

    private func loadContentElements(for tracks: [Track]) async {
        let byWork = Dictionary(grouping: tracks) { $0.work?.id }
        var elements: [UUID: String] = [:]
        for tracks in byWork.values {
            guard !Task.isCancelled else { return }
            guard let work = tracks.first?.work,
                  let presentation = try? await TrackStore.loadPresentation(for: work, context: context,
                                                                           includingRemoved: true, selectedTracks: tracks) else { continue }
            for track in presentation.groups.flatMap(\.tracks) where !track.tags.isEmpty {
                elements[track.id] = track.tags.joined(separator: "／")
            }
        }
        guard !Task.isCancelled, elements != contentElements else { return }
        contentElements = elements
    }

    private func trackOptions(_ item: TrackCollectionItem, track: Track, work: Work) -> some View {
        Menu {
            trackActions(item, track: track, work: work)
        } label: { RosterToolIcon(symbol: "ellipsis", subdued: true) }
            .menuOrder(.fixed).disabled(working)
            .accessibilityLabel("音轨选项")
    }

    @ViewBuilder
    private func trackActions(_ item: TrackCollectionItem, track: Track, work: Work) -> some View {
        Button("添加到稍后再听", systemImage: "text.badge.plus") { enqueueLater(track) }
        Button("添加到播放列表", systemImage: "music.note.list") { destinationTrack = track }
        NavigationLink(value: LibraryRoute.work(work.id)) { Label("前往作品", systemImage: "square.stack") }
        Button("移出当前列表", systemImage: "minus.circle", role: .destructive) { removesItem = item; confirmsRemove = true }
    }

    private var coverRequests: [HomeGreetingCatalog.Snapshot] {
        HomeGreetingCatalog.Snapshot.unique(list.orderedItems.compactMap { $0.track?.work })
    }

    private var orderedItems: [TrackCollectionItem] {
        let ranked: [TrackCollectionItem]
        switch memberSort {
        case .random: return CollectionMemberSort.randomized(visibleItems, seed: randomSeed)
        case .title:
            ranked = visibleItems.sorted {
                let left = $0.track?.displayTitle ?? ""
                let right = $1.track?.displayTitle ?? ""
                return left == right ? $0.position < $1.position : left.localizedStandardCompare(right) == .orderedDescending
            }
        case .duration:
            ranked = visibleItems.sorted {
                let left = $0.track?.duration ?? 0
                let right = $1.track?.duration ?? 0
                return left == right ? $0.position < $1.position : left > right
            }
        case .listOrder, .imported: ranked = visibleItems
        }
        return memberSort == .listOrder || memberDescending ? ranked : Array(ranked.reversed())
    }

    private func startPlayback(shuffled: Bool, startID: UUID? = nil) {
        guard !working else { return }
        let tracks = orderedItems.compactMap(\.track)
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                var items = try await PlaybackQueueItem.items(for: tracks, context: context)
                if shuffled { items.shuffle() }
                guard !Task.isCancelled, !list.isDeleted else { return }
                if !player.playCollection(list, items: items, startID: startID) { message = player.error }
            } catch is CancellationError { }
            catch { message = "未能读取播放列表。\n\(error.localizedDescription)" }
        }
    }

    private func enqueueLater(_ track: Track) {
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                guard let item = try await PlaybackQueueItem.items(for: [track], context: context).first else { return }
                if player.enqueueLater(item) {
                    laterFeedback = "已加入待听 · 共 \(player.laterItems.count) 轨"
                } else if player.laterItems.contains(where: { $0.id == item.id }) {
                    laterFeedback = "已在稍后再听中"
                } else if let error = player.error {
                    message = error
                } else {
                    message = "这条音轨已隐藏，暂时不能加入稍后再听。"
                }
            } catch is CancellationError { }
            catch { message = "未能添加到稍后再听。\n\(error.localizedDescription)" }
        }
    }
}

struct CollectionTrackLabel: View {
    let track: Track
    var cover: URL? = nil
    var showsArtwork = true
    var contentElements: String? = nil
    @Environment(\.appTheme) private var theme
    var body: some View {
        HStack(spacing: 6) {
            if showsArtwork {
                LocalArtwork(url: cover).frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityLabel("音轨所属作品封面")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(track.displayTitle)
                    .font(.system(.caption, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(track.work?.displayTitle ?? "作品已不存在").workNamePrivacy()
                    .font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                HStack(spacing: 9) {
                    Text(track.duration.map(WorkPresentation.timeLabel) ?? "—")
                        .font(.caption2).monospacedDigit().foregroundStyle(theme.palette.secondaryText)
                    ListeningProgressView(tracks: [track])
                }
                if let contentElements { TrackContentElementsLabel(text: contentElements) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 与其他入口共用作品来源；重复作品只处理一次，不建立人物目录或日期摘要。
func loadCollectionCovers(_ snapshots: [HomeGreetingCatalog.Snapshot]) async -> [UUID: URL] {
    let loaded = await HomeGreetingCatalog.shared.load(snapshots, includingPeople: false)
    guard !Task.isCancelled else { return [:] }
    return Dictionary(loaded.sources.compactMap { source in
        source.overview.cover.map { (source.id, $0) }
    }, uniquingKeysWith: { first, _ in first })
}
