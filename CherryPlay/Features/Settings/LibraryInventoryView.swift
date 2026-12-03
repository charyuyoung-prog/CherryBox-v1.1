import SwiftUI
import SwiftData

struct LibraryInventoryView: View {
    var targetWork: Work? = nil
    var presentedAsSheet = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackStore.self) private var player
    @State private var mode = InventoryScanMode.all
    @State private var scannedMode = InventoryScanMode.all
    @State private var section: InventorySection
    @State private var results: [InventoryWorkResult] = []
    @State private var busy = false
    @State private var status = ""
    @State private var operation: Task<Void, Never>?
    @State private var error: String?
    @State private var feedback: String?
    @State private var review: FileReviewRequest?
    @State private var association: AssociationRequest?
    @State private var refreshAfterAssociation: AssociationRequest?
    @State private var deletions: [UUID: Work] = [:]
    @State private var matchWorks: [Work] = []
    @State private var matchRecords: [UUID: [UUID: TrackRecordDisplay]] = [:]
    @State private var matchingID: UUID?
    @State private var matchOptions: MatchOptions?
    @State private var matchChoice: String?
    @State private var matchInheritance: TrackRecordInheritance = .inherit
    @State private var expandedWorks: Set<UUID> = []
    @State private var matchSearch = ""
    @State private var matchError: String?
    @State private var drafts: [MatchDraft] = []
    @State private var confirmsMatches = false

    private struct MatchDraft {
        let work: Work
        let trackID: UUID
        let options: MatchOptions
        let path: String
        let absorbedID: UUID?
        let recordMode: TrackRecordInheritance
    }

    private enum MatchFolder: Equatable {
        case local(URL)
        case online(OpenListSource)
    }

    private enum InventorySection: String, CaseIterable {
        case files = "同步文件", records = "同步记录"
    }

    init(targetWork: Work? = nil, presentedAsSheet: Bool = false) {
        self.targetWork = targetWork
        self.presentedAsSheet = presentedAsSheet
        _section = State(initialValue: targetWork == nil ? .files : .records)
    }

    private struct FileReviewRequest: Identifiable {
        let id = UUID()
        let work: Work
        let stamp: LibraryInventoryScan.Stamp
    }

    private struct AssociationRequest: Identifiable {
        let id = UUID()
        let work: Work
        let source: URL?
    }

    private enum MatchOptions {
        case local(WorkFolderAssociation.Preview)
        case online(OpenListSource, LibraryInventoryScan.MissingFile, [String], Set<String>, currentPath: String?)

        var folder: MatchFolder {
            switch self {
            case .local(let preview): .local(preview.canonical)
            case .online(let source, _, _, _, _): .online(source)
            }
        }

        var paths: [String] {
            switch self {
            case .local(let preview): preview.audio
            case .online(_, _, let paths, _, _): paths
            }
        }
        var currentPath: String? {
            switch self {
            case .local(let preview): preview.rows.first?.currentPath
            case .online(_, _, _, _, let path): path
            }
        }

        var reservedPaths: Set<String> {
            switch self {
            case .local(let preview): preview.reservedPaths
            case .online(_, _, _, let reserved, _): reserved
            }
        }

    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if targetWork == nil {
                Picker("同步内容", selection: $section) {
                    ForEach(targetWork == nil ? InventorySection.allCases : [.records, .files], id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).disabled(busy)
                }
                if targetWork == nil && section == .files {
                    VStack(alignment: .leading, spacing: 8) {
                        note("扫描范围")
                        Picker("扫描范围", selection: $mode) {
                            ForEach(InventoryScanMode.allCases) { Text($0.rawValue + "扫描").tag($0) }
                        }.pickerStyle(.segmented).disabled(busy)
                    }
                }

                if busy {
                    VStack(alignment: .leading, spacing: 12) {
                        ProgressView {
                            Text(status).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        secondaryButton("取消扫描") { operation?.cancel() }
                    }.padding(20).background { HomeSettingsCardSurface(radius: 12) }
                }
                if let error { note(error).textSelection(.enabled) }
                if let feedback { note(feedback) }
                if section == .records {
                    if !drafts.isEmpty || !deletions.isEmpty {
                        Button("统一确认 · \(drafts.count + deletions.count) 条") { confirmsMatches = true }
                            .buttonStyle(.borderedProminent).disabled(busy || matchChoice != nil)
                    }
                    recordMatching
                }
                resultSections
            }.playbackContentPadding().padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(targetWork == nil ? "媒体库存更新" : "曲目记录")
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button { operation?.cancel(); dismiss() } label: {
                    PageActionSymbol(symbol: presentedAsSheet ? "xmark" : "chevron.left", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(presentedAsSheet ? "关闭" : "返回")
                    .accessibilityIdentifier(targetWork == nil ? "inventory.back" : "work.rescan.close")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if section == .records { readRecordRows() }
                    else { operation = Task { await scan(recordsOnly: false) } }
                } label: {
                    PageActionSymbol(symbol: "doc.text.magnifyingglass", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }
                .disabled(busy)
                .accessibilityLabel(section == .records ? "刷新记录" : "同步文件夹")
                .accessibilityIdentifier(section == .records ? "inventory.records.check" : "inventory.scan")
            }
        }
        .task { if section == .records { readRecordRows() } }
        .onChange(of: section) { _, value in if value == .records { readRecordRows() } }
        .onDisappear { operation?.cancel() }
        .sheet(item: $review) { request in
            InventoryFileReviewSheet(work: request.work, stamp: request.stamp) {
                guard let index = results.firstIndex(where: { $0.id == request.work.id }) else { return }
                results[index].changedStamps.removeAll { $0.path == request.stamp.path }
            }
        }
        .sheet(item: $association, onDismiss: refreshAssociation) { request in
            LibraryNavigationStack {
                WorkFolderAssociationSheet(work: request.work, onSaved: {
                    refreshAfterAssociation = request
                }, providedSource: request.source)
            }
        }
        .confirmationDialog("确认保存 \(drafts.count + deletions.count) 条记录操作？", isPresented: $confirmsMatches, titleVisibility: .visible) {
            Button("确认保存") { operation = Task { await commitMatches() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("匹配按所选方式覆盖保存，标记删除的记录会移除并相应减少作品收听统计。未操作的记录保留。媒体数量和媒体时长不参与叠加。")
        }
    }

    private var recordMatching: some View {
        let works = matchWorks.filter {
            !$0.isDeleted && $0.trashedAt == nil
        }
        return LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(works) { work in
                let result = results.first { $0.id == work.id && $0.canConfirmMissing }
                let missing = Dictionary(uniqueKeysWithValues: (result?.missing ?? []).map { ($0.id, $0) })
                VStack(alignment: .leading, spacing: 12) {
                    let expanded = targetWork != nil || expandedWorks.contains(work.id)
                    if targetWork != nil {
                        Text(work.displayTitle).font(.subheadline.weight(.semibold))
                            .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button {
                            if expanded { expandedWorks.remove(work.id) }
                            else { expandedWorks.insert(work.id) }
                        } label: {
                            HStack(spacing: 8) {
                                Text(work.displayTitle).multilineTextAlignment(.leading)
                                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                    .font(.caption.weight(.semibold))
                            }.frame(minHeight: 32)
                        }.buttonStyle(.bordered).font(.subheadline.weight(.semibold))
                    }
                    if expanded {
                        let tracks = (work.usesOpenList ? work.tracks.filter { $0.openListFile != nil } : work.localTracks)
                            .filter { !$0.isDeleted }.sorted { $0.defaultOrder < $1.defaultOrder }
                        LazyVStack(spacing: 10) {
                            if tracks.isEmpty { note("暂无曲目") }
                            ForEach(tracks) { track in
                                recordCard(track, work: work, missing: missing[track.id], result: result)
                            }
                        }
                    }
                }
            }
        }
    }

    private func recordCard(_ track: Track, work: Work, missing: LibraryInventoryScan.MissingFile?,
                            result: InventoryWorkResult?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    recordLabel("曲目档案")
                    Text(matchRecords[work.id]?[track.id]?.filename ?? (track.relativePath as NSString).lastPathComponent)
                        .font(.subheadline.weight(.medium)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    if let record = matchRecords[work.id]?[track.id], record.title != record.defaultTitle {
                        recordLabel("名称 · " + record.title)
                    }
                    if let path = matchRecords[work.id]?[track.id]?.currentPath {
                        recordLabel("当前文件 · " + path)
                    } else { recordLabel("尚未关联文件") }
                    recordLabel("累计收听 · " + ListeningStatistics.time(track.playbackSeconds))
                    if missing != nil {
                        Text(missing?.isUnbound == true ? "待处理的历史记录" : "文件缺失").font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if matchingID == track.id {
                if let options = matchOptions {
                    matchFields(options, trackID: track.id).disabled(busy)
                    VStack(alignment: .leading, spacing: 8) {
                        recordLabel("记录处理")
                        Picker("记录处理", selection: $matchInheritance) {
                            ForEach(TrackRecordInheritance.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).disabled(busy)
                        note(matchInheritance.explanation)
                    }
                }
                if let matchError {
                    Text(matchError).font(.footnote).lineSpacing(3).foregroundStyle(theme.palette.secondaryText)
                }
                HStack(spacing: 8) {
                    Button("关闭") { closeMatch() }
                        .buttonStyle(.bordered)
                    Button("暂存匹配") {
                        guard let matchChoice, let options = matchOptions else { return }
                        stageMatch(options, path: matchChoice, track: track, work: work)
                    }.buttonStyle(.borderedProminent).disabled(matchChoice == nil)
                }.font(.subheadline.weight(.semibold)).controlSize(.regular).disabled(busy)
            } else {
                let draft = drafts.first { $0.trackID == track.id }
                if let draft { recordLabel("待确认匹配 · " + draft.path + " · " + draft.recordMode.rawValue) }
                if deletions[track.id] != nil { recordLabel("待确认删除") }
                HStack(spacing: 8) {
                    Button(draft == nil ? "匹配文件" : "更改匹配") {
                        closeMatch()
                        matchInheritance = draft?.recordMode ?? .inherit
                        matchingID = track.id
                        operation = Task { await loadMatch(track, work: work) }
                    }.disabled(deletions[track.id] != nil || drafts.contains { $0.absorbedID == track.id })
                    if draft != nil {
                        Button("撤销暂存") { drafts.removeAll { $0.trackID == track.id } }
                    }
                    Button(deletions[track.id] == nil ? "删除记录" : "撤销删除", role: deletions[track.id] == nil ? .destructive : nil) {
                        if deletions.removeValue(forKey: track.id) == nil {
                            drafts.removeAll { $0.trackID == track.id }
                            deletions[track.id] = work
                        }
                    }.disabled(drafts.contains { $0.absorbedID == track.id })
                }.buttonStyle(.bordered).font(.subheadline.weight(.semibold)).disabled(busy)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background { HomeSettingsCardSurface(radius: 12) }
    }

    @ViewBuilder private func matchFields(_ options: MatchOptions, trackID: UUID) -> some View {
        let paths = options.paths
        let visible = matchSearch.isEmpty ? paths : paths.filter { $0.localizedCaseInsensitiveContains(matchSearch) }
        Divider()
        recordLabel("选择要匹配的音频或视频")
        if paths.isEmpty {
            note("这个文件夹里没有可匹配的音频或视频")
        } else {
            if paths.count > 8 {
                TextField("查找文件", text: $matchSearch).textFieldStyle(.roundedBorder)
            }
            if visible.isEmpty { note("没有找到文件") }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(visible, id: \.self) { path in
                    let reserved = isReserved(path, in: options, except: trackID)
                    Button { matchChoice = path } label: {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text((path as NSString).lastPathComponent)
                                    .font(.footnote).lineSpacing(2).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                let folder = (path as NSString).deletingLastPathComponent
                                if !folder.isEmpty { recordLabel(folder) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if reserved {
                                recordLabel("已匹配")
                            } else {
                                Image(systemName: matchChoice == path ? "checkmark.circle.fill" : "circle")
                                    .font(.subheadline).foregroundStyle(theme.palette.accent)
                            }
                        }.padding(.vertical, 7).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(reserved)
                        .accessibilityAddTraits(matchChoice == path ? .isSelected : [])
                    if path != visible.last { Divider() }
                }
            }
        }
    }

    private func isReserved(_ path: String, in options: MatchOptions, except trackID: UUID) -> Bool {
        options.reservedPaths.contains(path) || drafts.contains {
            $0.trackID != trackID && $0.options.folder == options.folder && $0.path == path
        }
    }

    private func absorbedTrack(_ path: String, options: MatchOptions, work: Work, originalID: UUID) -> UUID? {
        switch options {
        case .local(let preview): return preview.scannedCandidates[path]
        case .online(let source, _, _, _, _):
            return work.tracks.first {
                !$0.isDeleted && $0.id != originalID && OpenListFile.read($0.openListFile).map {
                    $0.source == source && $0.relativePath == path
                } == true
            }?.id
        }
    }

    private func stageMatch(_ options: MatchOptions, path: String, track: Track, work: Work) {
        guard !isReserved(path, in: options, except: track.id) else { return }
        let absorbed = absorbedTrack(path, options: options, work: work, originalID: track.id)
        guard deletions[track.id] == nil, absorbed.map({ deletions[$0] == nil }) ?? true else {
            matchError = "请先撤销这条记录的删除标记。"; return
        }
        guard !drafts.contains(where: { $0.trackID == absorbed || $0.absorbedID == track.id }) else {
            matchError = "所选文件与其他待确认的曲目冲突，请先撤销对应的暂存。"
            return
        }
        drafts.removeAll { $0.trackID == track.id }
        drafts.append(MatchDraft(work: work, trackID: track.id, options: options, path: path, absorbedID: absorbed, recordMode: matchInheritance))
        closeMatch()
    }

    private func recordLabel(_ title: String) -> some View {
        Text(title).font(.caption).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func closeMatch() {
        matchingID = nil
        matchOptions = nil
        matchChoice = nil
        matchInheritance = .inherit
        matchSearch = ""
        matchError = nil
    }

    @MainActor private func loadMatch(_ track: Track, work: Work) async {
        guard !busy else { return }
        busy = true; status = "正在读取文件"
        defer { busy = false; operation = nil }
        do {
            if work.usesOpenList {
                guard let old = OpenListFile.read(track.openListFile) else { throw WorkRelinkError.changed }
                let file = LibraryInventoryScan.MissingFile(id: track.id, path: old.relativePath)
                let result = try await OpenListAssociation.scanInventory(work, mode: .all, context: context, recordsOnly: true)
                try Task.checkCancellation()
                guard let source = result.onlineSource else { throw WorkRelinkError.changed }
                let reserved = Set(result.onlineMatchedOwners.filter { $0.value != file.id }.keys)
                matchOptions = .online(source, file, result.onlineAvailablePaths, reserved,
                                       currentPath: old.source == source ? file.path : nil)
            } else {
                matchOptions = .local(try await readLocalMatch(track, work: work))
            }
        } catch is CancellationError { closeMatch() }
        catch { matchError = error.localizedDescription }
    }

    @MainActor private func readLocalMatch(_ track: Track, work: Work) async throws -> WorkFolderAssociation.Preview {
        let input = try WorkFolderAssociation.input(work, context: context)
        let source = try WorkFiles.scanURL(for: input.directory)
        let archive = WorkMetadataArchive.read(input.archive)
        let path = archive?.audioFilePaths?[track.relativePath] ?? track.relativePath
        let file = LibraryInventoryScan.MissingFile(id: track.id, path: path)
        let read = Task.detached(priority: .utility) {
            try WorkFolderAssociation.read(source: source, input: input, rematching: file, allowsExistingTracks: true)
        }
        let preview = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
        try Task.checkCancellation()
        try WorkFolderAssociation.checkOwnership(preview, context: context)
        return preview
    }

    @MainActor private func commitMatches() async {
        guard !busy else { return }
        closeMatch()
        error = nil; feedback = nil
        let pending = drafts
        let removing = deletions
        let total = pending.count + removing.count
        defer { busy = false; operation = nil }
        do {
            for draft in pending {
                try Task.checkCancellation()
                try await saveMatch(draft)
                drafts.removeAll { $0.trackID == draft.trackID }
            }
            for (id, work) in removing {
                try Task.checkCancellation()
                try LibraryInventoryScan.removeRecord(id, from: work, context: context) {
                    if player.currentTrack?.id == id { try player.releaseMedia(for: work.id, message: "曲目记录已删除") }
                }
                player.removeDeletedTrackFromQueue(id)
                deletions.removeValue(forKey: id)
                prepareRecordMatching(work)
                if let index = results.firstIndex(where: { $0.id == work.id }) { results[index].missing.removeAll { $0.id == id } }
            }
            feedback = "已保存 \(total) 条记录操作"
        } catch {
            feedback = nil
            let remaining = drafts.count + deletions.count
            let saved = total - remaining
            let reason = error is CancellationError ? "已取消" : error.localizedDescription
            self.error = saved > 0 ? "已保存 \(saved) 条，剩余 \(remaining) 条仍待确认。\(reason)" : reason
        }
    }

    @MainActor private func saveMatch(_ draft: MatchDraft) async throws {
        let work = draft.work
        let trackID = draft.trackID
        let path = draft.path
        guard !work.isDeleted, work.trashedAt == nil,
              let track = work.tracks.first(where: { !$0.isDeleted && $0.id == trackID }) else { throw WorkRelinkError.changed }
        switch draft.options {
        case .online(let source, let file, _, _, _):
            guard absorbedTrack(path, options: draft.options, work: work, originalID: trackID) == draft.absorbedID else {
                throw WorkRelinkError.changed
            }
            try await repairOnline(work, source: source, repair: .match(file, path: path, manual: true, recordMode: draft.recordMode))
        case .local(let originalPreview):
            guard !work.usesOpenList else { throw WorkRelinkError.changed }
            busy = true; status = "正在保存匹配"
            defer { busy = false }
            let preview = try await readLocalMatch(track, work: work)
            guard preview.canonical == originalPreview.canonical, preview.files == originalPreview.files,
                  preview.rows.first?.currentPath == originalPreview.rows.first?.currentPath,
                  preview.scannedCandidates[path] == draft.absorbedID else { throw WorkRelinkError.changed }
            let check = Task.detached(priority: .utility) {
                try await WorkFolderAssociation.check(preview, choices: [trackID: path], confirmed: true)
            }
            let checked = try await withTaskCancellationHandler { try await check.value } onCancel: { check.cancel() }
            let candidate = preview.scannedCandidates[path]
            _ = try await WorkFolderAssociation.apply(checked, work: work, context: context, recordMode: draft.recordMode) {
                if player.currentTrack?.id == trackID || (candidate != nil && player.currentTrack?.id == candidate) {
                    try player.releaseMedia(for: work.id, message: "文件关联已更新，请重新播放")
                }
            }
            if let candidate { player.removeDeletedTrackFromQueue(candidate) }
            if let index = results.firstIndex(where: { $0.id == work.id }) {
                results[index].missing.removeAll { $0.id == trackID || $0.id == candidate }
            }
        }
        prepareRecordMatching(work)
    }

    private var resultSections: some View {
        let records = section == .records
        let changed = records ? [] : results.filter(\.hasChanges)
        return Group {
            if !changed.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    note("文件变化 · \(changed.count) 部")
                    LazyVStack(spacing: 24) {
                        ForEach(changed) { resultCard($0) }
                    }
                }
            }
            if !records, let targetWork, changed.isEmpty {
                Text(targetWork.displayTitle).font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !busy && !records && changed.isEmpty && error == nil && !results.isEmpty {
                note("未发现文件变化")
            }
            if !busy && results.isEmpty && error == nil {
                if !records {
                    note("尚未同步文件").frame(maxWidth: .infinity).padding(.vertical, 20)
                }
            } else if !busy && records && !results.contains(where: { !$0.missing.isEmpty || !$0.changedStamps.isEmpty }) {
                note(results.contains { !$0.canConfirmMissing } ? "部分文件夹未能同步" : "暂无待核对记录")
                    .frame(maxWidth: .infinity).padding(.vertical, 20)
            }
        }
    }

    private func resultCard(_ result: InventoryWorkResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(result.title).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if result.onlineSource != nil { note("OpenList") }
                if section == .files && result.needsAssociation { folderAction(result) }
            }
            if section == .files {
                if let message = result.message { note(message) }
                newMedia(result)
                changedFiles(result)
                if result.missingFileCount > 0 { note("缺失文件 · \(result.missingFileCount)") }
                if !result.unreadableAudio.isEmpty { note("有 \(result.unreadableAudio.count) 条音频无法读取") }
                if !result.hasChanges && result.message == nil { note("未发现变化") }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func newMedia(_ result: InventoryWorkResult) -> some View {
        let files = result.pendingAudio + result.added
        return inventoryGroup("新增媒体库存", count: files.count) {
            ForEach(files, id: \.self) { path in
                fileName(path).padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder private func changedFiles(_ result: InventoryWorkResult) -> some View {
        if result.onlineSource != nil {
            inventoryGroup("已更新的音频", count: result.changed.count) {
                ForEach(result.changed, id: \.self) { fileName($0) }
            }
        } else {
            inventoryGroup("文件有变化", count: result.changedStamps.count) {
                ForEach(result.changedStamps, id: \.path) { stamp in
                    HStack(alignment: .center, spacing: 8) {
                        fileName(stamp.path)
                        Button("核对") { openReview(result.id, stamp: stamp) }
                            .font(.subheadline).frame(minHeight: 44).disabled(busy)
                    }
                }
            }
        }
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13)).frame(maxWidth: .infinity, minHeight: 40)
                .background(theme.palette.accent.opacity(0.10), in: Capsule())
        }.buttonStyle(.plain)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fileName(_ path: String) -> some View {
        Text(path).font(.body).foregroundStyle(theme.palette.primaryText)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func folderAction(_ result: InventoryWorkResult) -> some View {
        Button { openAssociation(result) } label: {
            Label("重新关联文件夹", systemImage: "folder")
                .font(.footnote).foregroundStyle(theme.palette.accent)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy)
    }

    @ViewBuilder private func inventoryGroup<Rows: View>(_ title: String, count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        if count > 0 {
            InventoryResultGroup(title: "\(title) · \(count)", initiallyExpanded: count == 1, rows: rows)
        }
    }

    private func findWork(_ id: UUID) -> Work? {
        do {
            guard let work = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })).first,
                  !work.isDeleted, work.trashedAt == nil else { throw WorkRelinkError.changed }
            return work
        } catch { self.error = error.localizedDescription; return nil }
    }

    private func openReview(_ id: UUID, stamp: LibraryInventoryScan.Stamp) {
        guard let work = findWork(id) else { return }
        review = FileReviewRequest(work: work, stamp: stamp)
    }

    private func openAssociation(_ result: InventoryWorkResult) {
        guard let work = findWork(result.id), !work.usesOpenList else { return }
        openAssociation(work, useCurrentFolder: result.canConfirmMissing)
    }

    private func openAssociation(_ work: Work, useCurrentFolder: Bool) {
        do {
            let source = useCurrentFolder ? try WorkFiles.scanURL(for: work.mediaDirectory) : nil
            association = AssociationRequest(work: work, source: source)
        } catch { self.error = error.localizedDescription }
    }

    private func refreshAssociation() {
        guard let request = refreshAfterAssociation else { return }
        refreshAfterAssociation = nil
        operation = Task { await refresh(request.work, recordsOnly: false) }
    }

    @MainActor private func performOnlineRepair(_ work: Work, source: OpenListSource, repair: OpenListInventoryRepair) async {
        do { try await repairOnline(work, source: source, repair: repair) }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    @MainActor private func repairOnline(_ work: Work, source: OpenListSource, repair: OpenListInventoryRepair) async throws {
        guard !busy, work.usesOpenList, OpenListSource.read(work.openListSource) == source else { throw WorkRelinkError.changed }
        busy = true; error = nil; feedback = nil; status = "正在核对 " + work.displayTitle
        defer { busy = false }
        let candidateID: UUID?
        if case .match(_, let path, _, _) = repair {
            candidateID = work.tracks.first(where: {
                !$0.isDeleted && $0.id != repair.file.id && OpenListFile.read($0.openListFile).map {
                    $0.source == source && $0.relativePath == path
                } == true
            })?.id
        } else { candidateID = nil }
        if player.currentTrack?.id == repair.file.id || (candidateID != nil && player.currentTrack?.id == candidateID) {
            try player.releaseMedia(for: work.id, message: "音轨关联正在更新")
        }
        let updated = try await OpenListAssociation.scanInventory(work, mode: scannedMode, context: context,
                                                                  repair: repair, expectedSource: source)
        if case .remove = repair { player.removeDeletedTrackFromQueue(repair.file.id) }
        if let candidateID { player.removeDeletedTrackFromQueue(candidateID) }
        if let index = results.firstIndex(where: { $0.id == work.id }) {
            results[index].missing.removeAll { $0.id == repair.file.id }
            results[index].onlineMatchCandidates = updated.onlineMatchCandidates
        }
        prepareRecordMatching(work)
        switch repair {
        case .match: feedback = "已保存新关联"
        case .skip: feedback = "已跳过缺失"
        case .remove: feedback = "已移除音轨及相关记录"
        }
    }

    @MainActor private func refresh(_ work: Work, confirmingMissing: LibraryInventoryScan.MissingFile? = nil,
                                    removing: LibraryInventoryScan.MissingFile? = nil, recordsOnly: Bool = true) async {
        guard !busy else { return }
        guard !work.usesOpenList else { error = WorkRelinkError.changed.localizedDescription; return }
        busy = true; error = nil; feedback = nil; status = "正在核对 " + work.displayTitle
        defer { busy = false; operation = nil }
        do {
            if let removing {
                try await LibraryInventoryScan.removeMissing(removing, from: work, context: context) {
                    if player.currentTrack?.id == removing.id { try player.releaseMedia(for: work.id, message: "原音轨已移除") }
                }
                player.removeDeletedTrackFromQueue(removing.id)
                if let index = results.firstIndex(where: { $0.id == work.id }) {
                    results[index].missing.removeAll { $0.id == removing.id }
                }
                feedback = "已移除音轨及相关记录"
            } else if confirmingMissing == nil {
                feedback = "已保存新关联"
            }
            var updated = try await LibraryInventoryScan.update(work, mode: scannedMode, context: context,
                                                               confirmingMissing: confirmingMissing, requiringLocalSelection: true,
                                                               separatesRecords: true, recordsOnly: recordsOnly,
                                                               refreshesSourceMetadata: targetWork != nil && !recordsOnly)
            if let index = results.firstIndex(where: { $0.id == work.id }) {
                if recordsOnly {
                    results[index].missing = updated.missing
                    results[index].canConfirmMissing = updated.canConfirmMissing
                } else {
                    let previous = results[index]
                    updated.added = previous.added + updated.added.filter { !previous.added.contains($0) }
                    results[index] = updated
                }
            }
            prepareRecordMatching(work)
            if let confirmingMissing { feedback = confirmingMissing.isUnbound ? "已保留历史记录，作品收听统计不变" : "已跳过缺失" }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    @MainActor private func readRecordRows() {
        guard !busy else { return }
        error = nil
        do {
            let works = try targetWork.map { [$0] } ?? context.fetch(FetchDescriptor<Work>())
                .filter { !$0.isDeleted && $0.trashedAt == nil }.sorted { $0.importedAt < $1.importedAt }
            matchWorks = []; matchRecords = [:]
            for work in works { prepareRecordMatching(work) }
        } catch { self.error = error.localizedDescription }
    }

    private func prepareRecordMatching(_ work: Work) {
        if !matchWorks.contains(where: { $0.id == work.id }) { matchWorks.append(work) }
        let archive = WorkMetadataArchive.read(work.overviewArchive)
        let tracks = work.usesOpenList ? work.tracks.filter { !$0.isDeleted && $0.openListFile != nil } : work.localTracks
        matchRecords[work.id] = Dictionary(tracks.map { track in
            (track.id, TrackRecordDisplay(id: track.id, recordedPath: track.relativePath,
                sourcePath: OpenListFile.read(track.openListFile)?.relativePath, archive: archive))
        }, uniquingKeysWith: { first, _ in first })
    }

    @MainActor private func scan(recordsOnly: Bool = false) async {
        guard !busy else { return }
        busy = true; error = nil; feedback = nil; results = []
        if targetWork == nil { matchWorks = []; matchRecords = [:] }
        defer { busy = false; operation = nil }
        do {
            let works: [Work]
            if let targetWork { works = [targetWork] }
            else {
                works = try context.fetch(FetchDescriptor<Work>()).filter { !$0.isDeleted && $0.trashedAt == nil }
                    .sorted { $0.importedAt < $1.importedAt }
            }
            guard !works.isEmpty else { error = "暂无已建档作品"; return }
            let selectedMode = recordsOnly || targetWork != nil ? .all : mode
            scannedMode = selectedMode
            for (offset, work) in works.enumerated() {
                try Task.checkCancellation()
                status = "\(recordsOnly ? "正在核对" : "正在扫描") \(offset + 1)/\(works.count) · " + work.displayTitle
                do {
                    let result = if work.usesOpenList {
                        try await OpenListAssociation.scanInventory(work, mode: selectedMode, context: context,
                                                                   recordsOnly: recordsOnly)
                    } else {
                        try await LibraryInventoryScan.update(work, mode: selectedMode, context: context,
                                                              requiringLocalSelection: true, separatesRecords: true, recordsOnly: recordsOnly,
                                                               refreshesSourceMetadata: targetWork != nil && !recordsOnly)
                    }
                    results.append(result)
                    if targetWork != nil || section == .records || recordsOnly || result.canConfirmMissing && (!result.missing.isEmpty || !result.changedStamps.isEmpty) {
                        prepareRecordMatching(work)
                    }
                }
                catch is CancellationError { throw CancellationError() }
                catch {
                    results.append(InventoryWorkResult(id: work.id, title: work.displayTitle, message: error.localizedDescription,
                        needsAssociation: !work.usesOpenList && !work.mediaDirectory.isEmpty,
                        onlineSource: work.usesOpenList ? OpenListSource.read(work.openListSource) : nil, scanFailed: true))
                }
            }
        } catch is CancellationError { error = "扫描已取消" }
        catch { self.error = error.localizedDescription }
    }
}

private struct InventoryResultGroup<Rows: View>: View {
    let title: String
    let rows: Rows
    @State private var expanded: Bool

    init(title: String, initiallyExpanded: Bool, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            LazyVStack(alignment: .leading, spacing: 8) {
                rows
            }.padding(.top, 8)
        } label: {
            Text(title).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        .background { HomeSettingsCardSurface(radius: 12) }
    }
}
