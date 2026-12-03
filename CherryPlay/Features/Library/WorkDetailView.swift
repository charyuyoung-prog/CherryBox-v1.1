import SwiftUI
import SwiftData
import QuickLook

struct WorkDetailView: View {
    let work: Work
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryNavigation.self) private var navigation
    @State private var createdRole: PickEntry?
    @State private var relatedPeople = PreparedPeople()
    @Environment(PlaybackStore.self) private var player
    @Environment(\.showPlayer) private var showPlayer
    @Environment(\.appTheme) private var theme
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumePlayback = true
    @State private var content: WorkPresentation?
    @State private var loadError: String?
    // 同一详情页只由一个 sheet 呈现管理页面，菜单不再充当呈现控制器。
    @State private var destination: DetailDestination?
    private enum DetailDestination: Identifiable {
        case openList, rescan, associateFolder, panel(WorkDetailPanel), files, mergeMetadata, order, addToList, documents, playlist, track(PresentedTrack)
        var id: String {
            switch self {
            case .openList: "openList"
            case .rescan: "rescan"
            case .associateFolder: "associateFolder"
            case .panel(let panel): "panel:" + panel.id
            case .files: "files"
            case .mergeMetadata: "mergeMetadata"
            case .order: "order"
            case .addToList: "addToList"
            case .documents: "documents"
            case .playlist: "playlist"
            case .track(let track): "track:" + track.id.uuidString
            }
        }
    }
    @State private var section = DetailSection.audio
    private enum DetailSection: String, CaseIterable { case audio = "音频", documents = "文档", related = "相关" }
    @State private var actionError: String?
    @State private var documentFilter = "全部"
    @State private var showingDocumentFilter = false
    @State private var showingAudioOptions = false
    @State private var confirmsTrash = false
    @State private var trashAfterMerge = false
    @ScaledMetric(relativeTo: .subheadline) private var itemTitleSize: CGFloat = 13
    @State private var refresh = 0
    @State private var syncingFiles = false
    @AppStorage("detail.groupTracks") private var groupTracks = true
    @AppStorage("detail.showContentElements") private var showContentElements = true

    private struct PresentationRequest: Equatable {
        let revision: UInt64
        let online: Bool
        let source: Data?
        let directory: String
        let archive: Data?
        let fileCount: Int
        let refresh: Int
        let excluded: Data?
        let onlineExcluded: Data?
    }
    private var presentationRequest: PresentationRequest {
        PresentationRequest(revision: MediaContentChanges.shared.version(for: work.id).presentation,
                            online: work.usesOpenList, source: work.openListSource, directory: work.mediaDirectory,
                            archive: work.overviewArchive, fileCount: work.fileCount, refresh: refresh,
                            excluded: work.excludedAudioPaths, onlineExcluded: work.openListExcludedPaths)
    }

    var body: some View {
        ZStack {
            AppAtmosphere()
            if let content {
                let documents = section == .documents ? visibleDocuments(in: content) : []
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        hero(content)
                        VStack(alignment: .leading, spacing: section == .related ? 16 : 6) {
                            audioControls(documentCount: documents.count)
                            detailContent(content, documents: documents)
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 24).playbackContentPadding()
                    .frame(maxWidth: 750).frame(maxWidth: .infinity)
                }
            } else if let loadError {
                ContentUnavailableView("未能读取作品", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else { ProgressView("正在整理作品…") }
        }
        .foregroundStyle(theme.palette.primaryText)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Story").font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
            }
            ToolbarItem(placement: .topBarTrailing) {
                detailMenu
            }
        }
        .task(id: presentationRequest) {
            let trace = PerformanceTrace.begin(.workDetailLoad)
            defer { trace.end() }
            loadError = nil
            do {
                let loaded = try await TrackStore.loadPresentation(for: work, context: modelContext)
                guard !Task.isCancelled else { return }
                content = loaded
            } catch is CancellationError { }
            catch { loadError = error.localizedDescription }
        }
        .sheet(item: $destination, onDismiss: {
            if trashAfterMerge {
                trashAfterMerge = false
                trashStory()
            }
            if let createdRole { navigation.openPerson(createdRole); self.createdRole = nil }
        }) { destination in
            destinationView(destination)
        }
        .alert("移入故事回收站？", isPresented: $confirmsTrash) {
            Button("取消", role: .cancel) { }
            Button("移入故事回收站", role: .destructive) { trashStory() }
        } message: {
            Text("作品会从日常列表和统计中暂时移除，文件与记录保留。30 天内可从「设定 → 回收站」恢复。")
        }
        .alert("未能完成操作", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "") }
        .onChange(of: work.tracks.count) { refresh += 1 }
        .onChange(of: section) { showingAudioOptions = false }
        .onChange(of: work.trashedAt) { if work.trashedAt != nil { dismiss() } }
    }

    private func trashStory() {
        guard let content else { return }
        do {
            try player.releaseMedia(for: work.id, message: "作品已移入回收站")
            try WorkTrashStore.move(work, overview: content.overview, in: modelContext)
            player.applyVisibility()
        } catch { actionError = error.localizedDescription }
    }

    @ViewBuilder private func destinationView(_ destination: DetailDestination) -> some View {
            switch destination {
            case .openList:
                LibraryNavigationStack {
                    if let connection = try? OpenListConnectionStore.load() {
                        OpenListBrowserView(connection: connection, path: Array((OpenListSource.read(work.openListSource)?.folder ?? []).dropLast()), targetWork: work,
                            onAssociated: { _ in self.destination = nil; refresh += 1 }, selectedFolder: OpenListSource.read(work.openListSource)?.folder)
                    } else { OpenListConnectionView(targetWork: work) { _ in self.destination = nil; refresh += 1 } }
                }
            case .rescan:
                LibraryNavigationStack {
                    LibraryInventoryView(targetWork: work, presentedAsSheet: true)
                }
            case .associateFolder:
                LibraryNavigationStack {
                    WorkFolderAssociationSheet(work: work) { refresh += 1 }
                }
            case .panel(let panel):
                if let content {
                    WorkDetailSheet(work: work, panel: panel, overview: content.overview) { createdRole = $0 }
                        .presentationDetents(panel == .information ? [.medium, .large] : [.large])
                }
            case .files:
                WorkResourcesSheet(work: work) { refresh += 1 }
            case .mergeMetadata:
                WorkMetadataMergeSheet(sourceID: work.id) { trashAfterMerge = true }
            case .order:
                if let content {
                    WorkTrackOrderEditor(work: work, content: content, grouped: groupTracks) { ids in
                        self.content = content.applyingOrder(ids)
                        refresh += 1
                    }
                }
            case .addToList: WorkAddToListSheet(work: work)
            case .documents:
                if let content { WorkDocumentEditor(work: work, presentation: content) { refresh += 1 } }
            case .playlist:
                WorkAudioPicker(work: work) { refresh += 1 }
            case .track(let track):
                WorkTrackOptionsSheet(work: work, track: track, presentation: content) { refresh += 1 }
                    .presentationDragIndicator(.visible)
            }
    }

    private var detailMenu: some View {
                Menu {
                    Button("作品资料", systemImage: "info.circle") { destination = .panel(.information) }
                    Button("添加到收藏夹", systemImage: "folder.badge.plus") { destination = .addToList }
                    Divider()
                    Button("资料编辑", systemImage: "pencil") { destination = .panel(.management) }
                    Button("资源管理", systemImage: "folder") { destination = .files }
                    Button("归并作品", systemImage: "arrow.triangle.merge") { destination = .mergeMetadata }
                    Button(work.isHidden ? "取消隐藏" : "隐藏作品", systemImage: work.isHidden ? "eye" : "eye.slash") {
                        do {
                            try LibraryStore.setHidden(!work.isHidden, for: work, in: modelContext)
                            player.applyVisibility()
                        } catch { actionError = error.localizedDescription }
                    }
                    Button("移入回收站", systemImage: "trash", role: .destructive) { confirmsTrash = true }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }.menuOrder(.fixed).accessibilityLabel("作品详情菜单").disabled(content == nil)
    }

    @ViewBuilder private func detailContent(_ content: WorkPresentation, documents: [URL]) -> some View {
        switch section {
        case .audio: audio(WorkVisibility.presentation(content, for: work, availableOnly: true))
        case .documents: WorkDocumentRows(documents: documents, filter: documentFilter, titleSize: itemTitleSize)
        case .related: WorkDetailPeople(work: work, overview: content.overview, preparedPeople: relatedPeople)
        }
    }

    private var detailCategories: some View {
        DetailCategoryBar(options: DetailSection.allCases, selection: $section) { $0.rawValue }
    }

    private func hero(_ content: WorkPresentation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { destination = .panel(.information) } label: {
                LocalArtwork(url: content.overview.cover)
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain).accessibilityLabel("打开作品资料")
            WorkDetailTitle(text: work.displayTitle, fontSize: 18).workNamePrivacy()
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                metadataTags("CV", values: WorkCV.names(overview: content.overview, customCV: work.customCV, customCVAliases: work.customCVAliases), color: theme == .day ? PickTagColor.rose.ink(for: theme) : PickTagColor.lavender.ink(for: theme))
                metadataTags("社团", values: LibraryWorkInfo.circleNames(in: content.overview), color: PickTagColor.blue.ink(for: theme))
            }
            if content.missingTrackCount > 0 {
                Text("\(content.missingTrackCount) 轨媒体缺失").font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).appGlass()
    }

    private func metadataTags(_ title: String, values: [String], color: Color) -> some View {
        PickTagLayout(spacing: 6) {
            ForEach(values.isEmpty ? ["未填写"] : values, id: \.self) { value in
                Text(value).font(.caption.weight(.medium)).foregroundStyle(color)
                    .accessibilityLabel("\(title)：\(value)")
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(color.opacity(theme == .day ? 0.12 : 0.18), in: Capsule())
                    .overlay {
                        if theme == .night { Capsule().strokeBorder(color.opacity(0.22), lineWidth: 0.5) }
                    }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func audio(_ content: WorkPresentation) -> some View {
        if content.groups.isEmpty {
            WorkDetailCard(title: "音频", contentSpacing: 6, inset: 12) {
                Text(work.audioCount == 0 ? "暂无音频" : "暂无显示的音频").font(.subheadline).foregroundStyle(theme.palette.secondaryText)
            }
        } else if groupTracks {
            ForEach(content.groups) { group in
                WorkDetailCard(title: group.path.isEmpty ? "音频" : group.title, contentSpacing: 6, inset: 12) { tracks(group.tracks) }
            }
        } else { WorkDetailCard(title: "音频", contentSpacing: 6, inset: 12) { tracks(orderedTracks(content)) } }
    }

    private func tracks(_ tracks: [PresentedTrack]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(tracks) { track in
                HStack(alignment: .top, spacing: 4) {
                    Button { play(track) } label: {
                        Image(systemName: player.preparingTrackID == track.id ? "hourglass" : player.currentTrack?.id == track.id && player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14)).frame(width: 44, height: 44)
                    }.buttonStyle(.plain).disabled(work.isHidden)
                        .padding(.horizontal, -6)
                        .accessibilityLabel("播放或暂停：\(track.title)")
                    trackRow(track)
                    Button { destination = .track(track) } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 44, height: 44)
                    }.buttonStyle(.plain)
                        .accessibilityLabel("音轨选项：\(track.title)")
                }
                if track.id != tracks.last?.id { Divider().overlay(theme.palette.border.opacity(0.4)) }
            }
        }
    }

    private func play(_ track: PresentedTrack) {
        if player.currentTrack?.id == track.id { player.togglePlayback(); return }
        guard let record = work.tracks.first(where: { $0.id == track.id }), let content else { return }
        _ = player.play(track: record, cover: content.overview.cover, subtitle: track.subtitle,
                        queue: PlaybackQueueItem.items(for: work, presentation: content))
    }

    private func trackRow(_ track: PresentedTrack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(track.title).font(.system(size: itemTitleSize, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if !track.isAvailable { Text("媒体缺失") }
                Text((track.relativePath as NSString).pathExtension.uppercased())
                Image(systemName: !track.hasSubtitle ? "captions.bubble" : "captions.bubble.fill")
                    .foregroundStyle(!track.hasSubtitle ? Color.red.opacity(theme == .day ? 0.7 : 0.9) : theme.subtitleGreen)
                    .accessibilityLabel(!track.hasSubtitle ? "无字幕" : "有字幕")
                Text(track.duration.map(WorkPresentation.timeLabel) ?? "—").monospacedDigit()
                ListeningProgressView(tracks: work.tracks.filter { $0.id == track.id })
            }.font(.caption2).foregroundStyle(theme.palette.secondaryText)
            if showContentElements && !track.tags.isEmpty {
                TrackContentElementsLabel(text: track.tags.joined(separator: "／"))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
    }

    /// 只在可见、已加入清单且媒体存在的音轨中选择；失效记录回退到首轨。
    private var audioStart: (track: PresentedTrack, resumes: Bool)? {
        guard let content, !work.isHidden else { return nil }
        let records = Dictionary(uniqueKeysWithValues: work.tracks.map { ($0.id, $0) })
        let excluded = WorkAudioManagementStore.excludedPaths(for: work)
        let playable = orderedTracks(content).filter {
            guard let record = records[$0.id] else { return false }
            return $0.isAvailable && WorkVisibility.allows(record) && !excluded.contains($0.relativePath)
        }
        if resumePlayback, let latest = playable.filter({ records[$0.id]?.lastListenedAt != nil }).max(by: {
            let left = records[$0.id]!.lastListenedAt!
            let right = records[$1.id]!.lastListenedAt!
            return left == right ? $0.id.uuidString < $1.id.uuidString : left < right
        }) { return (latest, true) }
        return playable.first.map { ($0, false) }
    }

    private var sourceMenu: some View {
                Menu {
                    Button { changeSource(false) } label: { Label("本地", systemImage: work.usesOpenList ? "internaldrive" : "checkmark") }
                    if work.openListSource != nil {
                        Button { changeSource(true) } label: { Label("OpenList", systemImage: work.usesOpenList ? "checkmark" : "network") }
                    }
                    if work.openListSource != nil {
                        Button("更新在线目录", systemImage: "arrow.clockwise") { destination = .rescan }
                    }
                    Button(work.openListSource == nil ? "关联在线目录" : "更换在线目录", systemImage: "link") { destination = .openList }
                } label: {
                    if let content { audioSummary(content) }
                }.accessibilityIdentifier("work.audio.source")

    }

    private func audioControls(documentCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            detailCategories
            if section == .audio, content != nil {
                RosterControlsRow(keepsSingleLine: true) {
                    sourceMenu
                } tools: {
                    audioTools
                }
                if showingAudioOptions { audioOptions }
            } else if section == .documents {
                RosterControlsRow {
                    Text("\(documentCount) 个文档").font(.caption).foregroundStyle(theme.palette.secondaryText).modifier(RosterSummaryFrame())
                } tools: {
                    HStack(spacing: 0) {
                        Button { showingDocumentFilter = true } label: {
                            RosterToolIcon(symbol: "line.3.horizontal.decrease", subdued: true)
                        }.accessibilityLabel("筛选文档类型")
                            .popover(isPresented: $showingDocumentFilter) {
                                CompactOptionPopover(rowCount: 4, width: 128) {
                                    ForEach(["全部", "图片", "PDF", "TXT"], id: \.self) { kind in
                                        CompactOptionRow(title: kind, selected: documentFilter == kind) {
                                            documentFilter = kind; showingDocumentFilter = false
                                        }
                                    }
                                }
                            }
                        Button { destination = .documents } label: { RosterToolIcon(symbol: "pencil", subdued: true) }.accessibilityLabel("编辑文档清单")
                    }
                }.buttonStyle(.plain)
            }
        }.tint(theme.palette.accent)
    }

    private func audioSummary(_ content: WorkPresentation) -> some View {
        let visible = WorkVisibility.presentation(content, for: work, availableOnly: true)
        let durations = visible.groups.flatMap(\.tracks).compactMap(\.duration).filter { $0.isFinite && $0 >= 0 }
        let totalSeconds = durations.reduce(0, +)
        let incomplete = durations.count < visible.trackCount
        let canShowTotal = !durations.isEmpty && totalSeconds < Double(Int.max) && (!work.usesOpenList || !incomplete)
        let total = canShowTotal ? " · " + WorkPresentation.timeLabel(totalSeconds) + (incomplete ? "+" : "") : ""
        return HStack(spacing: 6) {
            Text("\(work.usesOpenList ? "OpenList" : "本地") · \(visible.trackCount) 轨\(total)")
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
        }.font(.caption).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: true, vertical: false).modifier(RosterSummaryFrame())
    }

    private var audioTools: some View {
        HStack(spacing: 0) {
            let start = audioStart
            Button {
                guard let start else { return }
                play(start.track)
            } label: { RosterToolIcon(symbol: "play.fill", subdued: true) }
                .disabled(start == nil)
                .accessibilityLabel(start?.resumes == true ? "继续收听" : "从第一首开始播放")
            TrackContentElementsButton(isOn: $showContentElements)
            Button { Task { await syncCurrentFiles() } } label: {
                if syncingFiles {
                    ProgressView().controlSize(.small).frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
                } else {
                    RosterToolIcon(symbol: "arrow.clockwise", subdued: true)
                }
            }.accessibilityLabel("同步最新文件").disabled(syncingFiles)
            Button { showingAudioOptions.toggle() } label: {
                RosterToolIcon(symbol: showingAudioOptions ? "minus" : "plus", active: showingAudioOptions, subdued: true)
            }
                .accessibilityLabel("音轨与显示选项")
                .accessibilityValue(showingAudioOptions ? "已展开" : "已收起")
        }.buttonStyle(.plain)
    }

    private var audioOptions: some View {
        VStack(spacing: 0) {
            CompactOptionRow(title: "编辑清单与顺序", symbol: "pencil") { openAudioOption(.order) }
            CompactOptionRow(title: "加入播放列表", symbol: "music.note.list") { openAudioOption(.playlist) }
                .disabled(content?.trackCount == 0 || work.isHidden)
            CompactOptionDivider()
            CompactOptionRow(title: "匹配历史记录", symbol: "arrow.triangle.2.circlepath") { openAudioOption(.rescan) }
            CompactOptionRow(title: "重新关联文件夹", symbol: "folder.badge.plus") {
                openAudioOption(work.usesOpenList ? .openList : .associateFolder)
            }
        }
        .padding(6)
        .font(.subheadline)
        .buttonStyle(.plain)
        .appGlass()
    }

    @MainActor private func syncCurrentFiles() async {
        guard !syncingFiles else { return }
        syncingFiles = true
        defer { syncingFiles = false }
        do {
            let result = if work.usesOpenList {
                try await OpenListAssociation.scanInventory(work, mode: .all, context: modelContext)
            } else {
                try await LibraryInventoryScan.update(work, mode: .all, context: modelContext,
                                                      requiringLocalSelection: true, separatesRecords: true,
                                                      refreshesSourceMetadata: true)
            }
            refresh += 1
            if let message = result.message { actionError = message }
        } catch is CancellationError { }
        catch { actionError = error.localizedDescription }
    }

    private func openAudioOption(_ option: DetailDestination) {
        showingAudioOptions = false
        destination = option
    }

    private func changeSource(_ remote: Bool) {
        do { try OpenListAssociation.select(openList: remote, for: work, context: modelContext); refresh += 1 }
        catch { actionError = error.localizedDescription }
    }

    private func orderedTracks(_ content: WorkPresentation) -> [PresentedTrack] {
        let positions = Dictionary(uniqueKeysWithValues: work.tracks.map { ($0.id, $0.defaultOrder) })
        return content.groups.flatMap(\.tracks).sorted {
            let left = positions[$0.id] ?? 0, right = positions[$1.id] ?? 0
            if left != right { return left < right }
            if $0.relativePath != $1.relativePath { return $0.relativePath < $1.relativePath }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func visibleDocuments(in content: WorkPresentation) -> [URL] {
        WorkDocumentOrganization.read(work.documentOrganization)
            .visible(content.documents, root: work.mediaDirectory, archived: content.archivedDocumentPaths)
            .filter { documentFilter == "全部" || WorkDocumentOrganization.kind($0) == documentFilter }
    }
}

private struct WorkDocumentRows: View {
    let documents: [URL]
    let filter: String
    let titleSize: CGFloat
    @Environment(\.appTheme) private var theme
    @State private var previewDocument: URL?
    @State private var previewDocuments: [URL] = []

    var body: some View {
        WorkDetailCard(title: nil, contentSpacing: 6, inset: 12) {
            if documents.isEmpty {
                Text("暂无\(filter == "全部" ? "文档" : filter)").font(.subheadline).foregroundStyle(theme.palette.secondaryText)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(documents, id: \.self) { url in
                        let kind = WorkDocumentOrganization.kind(url)
                        Button {
                            previewDocuments = filter == "全部"
                                ? documents.filter { WorkDocumentOrganization.kind($0) == kind } : documents
                            previewDocument = url
                        } label: {
                            HStack(alignment: .top, spacing: 4) {
                                if kind == "图片" {
                                    LocalArtwork(url: url).frame(width: 32, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
                                        .frame(width: 44, height: 44)
                                } else {
                                    Image(systemName: kind == "PDF" ? "doc.richtext" : "doc.text")
                                        .font(.system(size: 14)).frame(width: 44, height: 44)
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(url.lastPathComponent).font(.system(size: titleSize, weight: .medium))
                                        .lineLimit(1).truncationMode(.tail)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(kind).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                                Image(systemName: "chevron.right").font(.caption2).frame(width: 44, height: 44)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(url.lastPathComponent)
                        if url != documents.last { Divider().overlay(theme.palette.border.opacity(0.4)) }
                    }
                }
            }
        }
        .quickLookPreview($previewDocument, in: previewDocuments)
    }
}

struct TrackContentElementsButton: View {
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            RosterToolIcon(symbol: isOn ? "text.bubble.fill" : "text.bubble", active: isOn, subdued: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("内容要素")
        .accessibilityValue(isOn ? "显示" : "隐藏")
        .accessibilityHint("轻点切换内容要素显示")
    }
}

struct TrackContentElementsLabel: View {
    let text: String
    @Environment(\.appTheme) private var theme

    var body: some View {
        WorkDetailTitle(text: text, fontSize: 11, serif: false, secondary: true)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.palette.accent.opacity(theme == .day ? 0.07 : 0.14),
                        in: RoundedRectangle(cornerRadius: 6))
    }
}
