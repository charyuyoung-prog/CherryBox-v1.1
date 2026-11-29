import SwiftUI
import SwiftData

nonisolated enum RecentPlaybackWindow {
    static func contains(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let date, let cutoff = calendar.date(byAdding: .day, value: -7, to: now) else { return false }
        return date >= cutoff && date <= now
    }
}

private enum RecentPlaybackSection: String, CaseIterable, Identifiable {
    case works, tracks
    var id: Self { self }
    var title: String { self == .works ? "作品" : "音轨" }
}

private enum RecentPlaybackProgress: String, CaseIterable, Identifiable {
    case all, unfinished, finished
    var id: Self { self }
    var title: String { switch self { case .all: "全部进度"; case .unfinished: "未听完"; case .finished: "已听完" } }
}

/// 仅从现有收听时间展示近期记录，不创建历史副本、不清除统计。
struct RecentPlaybackView: View {
    let query: String
    var onPageChange: () -> Void = {}
    @Query(filter: #Predicate<Track> { $0.lastListenedAt != nil }, sort: \Track.lastListenedAt, order: .reverse)
    private var tracks: [Track]
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackStore.self) private var player
    @AppStorage("collections.recentSection") private var section: RecentPlaybackSection = .works
    @AppStorage("collections.recentProgress") private var progress: RecentPlaybackProgress = .all
    @AppStorage("collections.recentDescending") private var descending = true
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var destinationTrack: Track?
    @State private var message: String?
    @State private var feedback: String?
    @State private var working = false
    @State private var operation: Task<Void, Never>?
    @State private var showingSort = false
    @State private var showingFilters = false

    @State private var currentPage = 1
    var body: some View {
        let recent = RecentPlaybackRecords(tracks: tracks)
        let recentTracks = recent.tracks
        let recentWorks = recent.works
        let matchingTracks = recentTracks.filter {
            matchesProgress([$0]) && (query.isEmpty || $0.relativePath.localizedStandardContains(query)
                || ($0.work?.displayTitle.localizedStandardContains(query) ?? false))
        }
        let matchingWorks = recentWorks.filter {
            (progress == .all || matchesProgress(WorkVisibility.visibleTracks(in: $0)))
                && (query.isEmpty || $0.displayTitle.localizedStandardContains(query))
        }
        let visibleTracks = descending ? matchingTracks : Array(matchingTracks.reversed())
        let visibleWorks = descending ? matchingWorks : Array(matchingWorks.reversed())
        let workPage = BrowsePage(visibleWorks, page: currentPage, size: itemsPerPage)
        let trackPage = BrowsePage(visibleTracks, page: currentPage, size: itemsPerPage)
        let pageCount = section == .works ? workPage.count : trackPage.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ForEach(RecentPlaybackSection.allCases) { option in
                    Button { section = option } label: {
                        Text(option.title).font(.subheadline.weight(section == option ? .semibold : .regular))
                            .foregroundStyle(section == option ? theme.palette.accent : theme.palette.secondaryText)
                            .frame(maxWidth: .infinity).frame(height: AppLayout.secondaryCategoryHeight)
                            .background {
                                if section == option { Capsule().fill(theme.palette.accent.opacity(0.12)) }
                            }
                            .frame(minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
                    }.buttonStyle(.plain).frame(maxWidth: .infinity)
                        .accessibilityAddTraits(section == option ? .isSelected : [])
                }
            }.padding(.horizontal, 4)
                .padding(.bottom, AppLayout.browserSecondaryToControlsSpacing)
            RosterControlsRow(enlarged: true) {
                summary(workCount: visibleWorks.count, trackCount: visibleTracks.count)
            } tools: {
                recentTools
            }.padding(.bottom, AppLayout.browserControlsSpacing)
            if let feedback {
                Text(feedback).font(.caption).foregroundStyle(theme.palette.accent).padding(.bottom, 6)
            }
            if (section == .works && visibleWorks.isEmpty) || (section == .tracks && visibleTracks.isEmpty) {
                ContentUnavailableView("没有匹配的播放记录", systemImage: "clock",
                    description: Text("可调整筛选条件，或播放后再查看。"))
            } else {
                LazyVStack(spacing: AppLayout.listSpacing) {
                    if section == .works {
                        ForEach(workPage.items) { work in
                            CollectionWorkRow(work: work, information: information[work.id],
                                              trackID: recent.latestByWork[work.id]?.id) {
                                if let track = recent.latestByWork[work.id] {
                                    play(track, resumesWork: true)
                                }
                            }.disabled(working)
                        }
                    } else {
                        ForEach(trackPage.items) { track in
                            CollectionMediaCard(cover: track.work.flatMap { information[$0.id]?.cover },
                                                trackID: track.id, play: { play(track) }) {
                                CollectionTrackLabel(track: track, showsArtwork: false)
                                Menu {
                                    Button("添加到播放列表", systemImage: "music.note.list") { destinationTrack = track }
                                    Button("添加到稍后再听", systemImage: "text.badge.plus") { enqueue(track) }
                                    if let work = track.work {
                                        NavigationLink(value: LibraryRoute.work(work.id)) { Label("前往作品", systemImage: "square.stack") }
                                    }
                                } label: { RosterToolIcon(symbol: "ellipsis", subdued: true) }
                                    .disabled(working).accessibilityLabel("音轨选项")
                            }.disabled(working)
                        }
                    }
                }
                BrowsePager(page: $currentPage, count: pageCount)
            }
        }
        .browsePageTransition(page: currentPage, returnToTop: onPageChange)
        .onChange(of: section) { currentPage = 1 }
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .onChange(of: query) { currentPage = 1 }
        .onChange(of: progress) { currentPage = 1 }
        .onChange(of: descending) { currentPage = 1 }
        .onChange(of: visibleWorks.map(\.id)) { currentPage = min(currentPage, pageCount) }
        .onChange(of: visibleTracks.map(\.id)) { currentPage = min(currentPage, pageCount) }
        .task(id: HomeGreetingCatalog.Snapshot.unique(recentWorks)) {
            let loaded = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(recentWorks),
                                                               includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            information = loaded.information
        }
        .sheet(item: $destinationTrack) { TrackDestinationPicker(track: $0) }
        .alert("最近播放", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
        .onDisappear { operation?.cancel() }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(2)); feedback = nil } catch { }
        }
    }

    private func matchesProgress(_ tracks: [Track]) -> Bool {
        guard progress != .all else { return true }
        let completed = ListeningProgress.value(for: tracks, player: player) >= 0.99
        switch progress {
        case .all: return true
        case .unfinished: return !completed
        case .finished: return completed
        }
    }

    private func summary(workCount: Int, trackCount: Int) -> some View {
        HStack(spacing: 4) {
            Text(section == .works ? "\(workCount) 部作品" : "\(trackCount) 轨")
            Text("·").accessibilityHidden(true)
            Text("最近7天")
            Image(systemName: descending ? "arrow.down" : "arrow.up").font(.caption2)
        }.font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
            .fixedSize(horizontal: true, vertical: false).modifier(RosterSummaryFrame(enlarged: true))
    }

    private var recentTools: some View {
        HStack(spacing: 4) {
            filterMenu
            Button { showingSort.toggle() } label: {
                RosterToolIcon(symbol: "arrow.up.arrow.down", subdued: true, enlarged: true)
            }
            .popover(isPresented: $showingSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                CompactOptionPopover(rowCount: 2) {
                    ForEach([true, false], id: \.self) { reversed in
                        CompactOptionRow(title: reversed ? "最近优先" : "较早优先",
                                         symbol: reversed ? "arrow.down" : "arrow.up", selected: descending == reversed) {
                            descending = reversed
                            showingSort = false
                        }
                    }
                }
            }
            .accessibilityLabel(descending ? "排序方式：最近优先" : "排序方式：较早优先")
        }
    }

    private var filterMenu: some View {
        Button { showingFilters.toggle() } label: {
            RosterToolIcon(symbol: "line.3.horizontal.decrease", active: progress != .all, subdued: true, enlarged: true)
        }
        .popover(isPresented: $showingFilters, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
            CompactOptionPopover(rowCount: RecentPlaybackProgress.allCases.count) {
                ForEach(RecentPlaybackProgress.allCases) { option in
                    CompactOptionRow(title: option.title, selected: progress == option) {
                        progress = option
                        showingFilters = false
                    }
                }
            }
        }
        .accessibilityLabel("筛选最近播放")
        .accessibilityValue("最近7天，\(progress.title)，\(descending ? "最近优先" : "较早优先")")
    }

    private func play(_ track: Track, resumesWork: Bool = false) {
        guard !working else { return }
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                let items: [PlaybackQueueItem]
                if resumesWork, let work = track.work {
                    let presentation = try await TrackStore.loadPresentation(for: work, context: context)
                    items = PlaybackQueueItem.items(for: work, presentation: presentation)
                } else {
                    items = try await PlaybackQueueItem.items(for: [track], context: context)
                }
                try Task.checkCancellation()
                // 已从作品清单移出的近期音轨仍能以单轨续播。
                var selected = items.first(where: { $0.id == track.id })
                if selected == nil {
                    selected = try await PlaybackQueueItem.items(for: [track], context: context).first
                }
                try Task.checkCancellation()
                guard let selected else { message = "这条音轨暂时不能播放。"; return }
                if !player.play(track: track, cover: selected.cover, subtitle: selected.subtitle,
                                queue: items.contains(where: { $0.id == track.id }) ? items : [selected]) {
                    message = player.error
                }
            } catch is CancellationError { }
            catch { message = error.localizedDescription }
        }
    }

    private func enqueue(_ track: Track) {
        guard !working else { return }
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                let items = try await PlaybackQueueItem.items(for: [track], context: context)
                try Task.checkCancellation()
                guard let item = items.first else { message = "这条音轨暂时不能添加。"; return }
                if player.enqueueLater(item) { feedback = "已添加到稍后再听" }
                else { message = player.error ?? "这条音轨已在稍后再听中。" }
            } catch is CancellationError { }
            catch { message = error.localizedDescription }
        }
    }
}

/// 每次页面构建只准备一次近期顺序及作品索引，多个行和分页共用。
@MainActor struct RecentPlaybackRecords {
    let tracks: [Track]
    let works: [Work]
    let latestByWork: [UUID: Track]

    init(tracks: [Track], now: Date = Date()) {
        var rules: [UUID: WorkVisibility.AudioRules] = [:]
        let recent = tracks.filter { track in
            guard !track.isDeleted, let work = track.work, !work.isDeleted,
                  !work.isHidden, work.trashedAt == nil,
                  RecentPlaybackWindow.contains(track.lastListenedAt, now: now) else { return false }
            if rules[work.id] == nil { rules[work.id] = WorkVisibility.AudioRules(work) }
            return rules[work.id]!.allows(path: track.relativePath)
        }.sorted {
            if $0.lastListenedAt == $1.lastListenedAt { return $0.id.uuidString < $1.id.uuidString }
            return $0.lastListenedAt! > $1.lastListenedAt!
        }
        var latest: [UUID: Track] = [:], orderedWorks: [Work] = []
        for track in recent {
            guard let work = track.work, latest[work.id] == nil else { continue }
            latest[work.id] = track; orderedWorks.append(work)
        }
        self.tracks = recent; works = orderedWorks; latestByWork = latest
    }
}
