import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct PendingWorkScanView: View {
    var archiveOnly = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @State private var selectedFolder = ScanFolderStore.Selection.defaultFolder
    @State private var choosingFolder = false
    @State private var preparingFolder = true
    @State private var folderReady = false
    @State private var result: PendingWorkScan.Result?
    @State private var matches: [WorkSalesIdentity: [String]] = [:]
    @State private var worker: Task<PendingWorkScan.Result, Error>?
    @State private var scanning = false
    @State private var operation: Task<Void, Never>?
    @State private var imported: Set<String> = []
    @State private var savedArchives: Set<String> = []
    @State private var archivePending: Set<String> = []
    @State private var status = ""
    @State private var error: String?
    @State private var conflicts: Set<String> = []
    @State private var confirmationPending: Set<String> = []
    @State private var linkedFolderCount = 0
    @State private var reviewing: PendingWorkScan.Entry?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                sourceSection
                if scanning {
                    VStack(alignment: .leading, spacing: 12) {
                        ProgressView {
                            Text(status).font(.system(size: 13))
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        secondaryButton("取消扫描") { operation?.cancel(); worker?.cancel() }
                    }.padding(20).background { HomeSettingsCardSurface(radius: 12) }
                }
                if let error {
                    VStack(alignment: .leading, spacing: 8) {
                        heading("未能完成")
                        Text(error).font(.system(size: 13)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                            .background { HomeSettingsCardSurface(radius: 12) }
                    }
                }
                if let result {
                    VStack(alignment: .leading, spacing: 8) {
                        if linkedFolderCount > 0 { note("已关联来源 · \(linkedFolderCount) 项，本次保留原档案与音轨整理") }
                        heading("识别作品 · \(result.entries.count) 部")
                        if result.entries.isEmpty {
                            Text("暂无可识别作品").font(.system(size: 16))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                                .background { HomeSettingsCardSurface(radius: 12) }
                        }
                        LazyVStack(spacing: 12) {
                            ForEach(result.entries) { entry in entryCard(entry) }
                        }
                    }
                    if !result.issues.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            heading("待处理 · \(result.issues.count) 项")
                            LazyVStack(spacing: 12) {
                                ForEach(Array(result.issues.enumerated()), id: \.offset) { _, issue in
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(issue.id.isEmpty ? "资料库根目录" : issue.id)
                                            .font(.system(size: 16)).textSelection(.enabled)
                                        note(issue.message)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                                        .background { HomeSettingsCardSurface(radius: 12) }
                                }
                            }
                        }
                    }
                } else if !scanning {
                    Text("尚未扫描").font(.system(size: 13))
                        .foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity).padding(.vertical, 20)
                }
            }.playbackContentPadding().padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("扫描资料库")
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("返回").accessibilityIdentifier("pending.back")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { operation = Task { await scan() } } label: {
                    PageActionSymbol(symbol: "doc.text.magnifyingglass", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.disabled(scanning || preparingFolder || !folderReady).accessibilityLabel(archiveOnly ? "扫描建档" : "扫描入库")
                    .accessibilityHint("扫描资料库中的新作品文件夹").accessibilityIdentifier("pending.scan")
            }
        }
        .sheet(item: $reviewing) { entry in
            PendingWorkConflictView(entry: entry, archiveOnly: archiveOnly, onAttached: { imported.insert(entry.id); conflicts.remove(entry.id); confirmationPending.remove(entry.id); result?.issues.removeAll { $0.id == entry.id } }) { operation = Task { await createSeparate(entry) } }
        }

        .task { await prepareFolder() }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): operation = Task { await selectFolder(url) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { self.error = error.localizedDescription }
            }
        }
        .onDisappear { operation?.cancel(); worker?.cancel() }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("扫描位置")
            Text(folderReady ? selectedFolder.name : "扫描位置暂不可用")
                .font(.system(size: 16)).foregroundStyle(theme.palette.primaryText)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background {
                    if theme == .day {
                        RoundedRectangle(cornerRadius: 14).fill(.white)
                    } else {
                        HomeSettingsCardSurface(radius: 14)
                    }
                }
            secondaryButton("更换扫描文件夹") { choosingFolder = true }
                .disabled(scanning || preparingFolder).accessibilityIdentifier("pending.chooseFolder")
            if !selectedFolder.isDefault {
                secondaryButton("使用默认资料库") { operation = Task { await selectFolder(nil) } }
                    .disabled(scanning || preparingFolder).accessibilityIdentifier("pending.defaultFolder")
                note("当前使用自选文件夹。切换扫描位置不会改变已有故事的关联。")
            }
            note("将作品文件夹或作品信息 TXT／MD 放入此处，再点右上角扫描。压缩包请先在「文件」App 中解压。")
            if !archiveOnly {
                note("文件留在原文件夹，App 保存档案与收听记录。移动或改名后需重新关联；不会因文件缺失清除档案。")
            }
        }
    }

    private func entryCard(_ entry: PendingWorkScan.Entry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.title).font(.system(size: 16))
                    .fixedSize(horizontal: false, vertical: true)
                if imported.contains(entry.id) {
                    Text(archiveOnly || savedArchives.contains(entry.id) ? "档案已建立" : "已入库")
                        .font(.system(size: 13)).foregroundStyle(theme.palette.accent)
                }
                note(entry.identity.map { "DLsite · " + $0.code } ?? (entry.code.isEmpty ? "尚未填写车牌" : entry.code))
                Text(entry.id.isEmpty ? "资料库根目录" : entry.id)
                    .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if entry.overview?.importFallbackTitle != nil { note("临时名称，资料可稍后补充") }
                if entry.overview?.codeFromFilename == true { note("车牌来自文件夹名称") }
                if let warning = entry.codeWarning { note(warning) }
                if conflicts.contains(entry.id), !imported.contains(entry.id) {
                    note("编号重复。继续建档会另建独立作品，音轨、进度与收听统计分别保存。")
                }
                if let identity = entry.identity, let existing = matches[identity], !existing.isEmpty {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(existing.enumerated()), id: \.offset) { _, title in note(title) }
                        }.padding(.top, 8)
                    } label: { Text("已有档案 · \(existing.count) 份").font(.system(size: 13)) }
                }
            }
            if archivePending.contains(entry.id), !confirmationPending.contains(entry.id), !imported.contains(entry.id) {
                secondaryButton("只建立此作品档案") { operation = Task { await createSeparate(entry, asArchiveOnly: true) } }
                    .disabled(scanning || preparingFolder)
            }
            if confirmationPending.contains(entry.id), !imported.contains(entry.id) {
                secondaryButton("继续建档") {
                    operation = Task { await createSeparate(entry, asArchiveOnly: archivePending.contains(entry.id)) }
                }.disabled(scanning || preparingFolder)
            }
            if conflicts.contains(entry.id), !imported.contains(entry.id) {
                secondaryButton("沿用已有档案…") { reviewing = entry }.disabled(scanning || preparingFolder)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background { HomeSettingsCardSurface(radius: 12) }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            .frame(minHeight: 16, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13)).frame(maxWidth: .infinity, minHeight: 40)
                .background(theme.palette.accent.opacity(0.10), in: Capsule())
        }.buttonStyle(.plain)
    }

    @MainActor private func prepareFolder() async {
        defer { preparingFolder = false }
        let task = Task.detached(priority: .utility) {
            try ScanFolderStore.shared.prepare()
            return try ScanFolderStore.shared.current()
        }
        do {
            let selection = try await task.value
            guard !Task.isCancelled else { return }
            selectedFolder = selection; folderReady = true
        }
        catch { self.error = error.localizedDescription }
    }

    @MainActor private func selectFolder(_ url: URL?) async {
        guard !scanning, !preparingFolder else { return }
        preparingFolder = true; error = nil
        defer { preparingFolder = false }
        do {
            let selected = try await ScanFolderSelectionStore.select(url, context: context)
            guard !Task.isCancelled else { return }
            selectedFolder = selected; folderReady = true
            result = nil; matches = [:]; imported = []; savedArchives = []
            archivePending = []; conflicts = []; confirmationPending = []; reviewing = nil; linkedFolderCount = 0
        } catch is CancellationError { }
        catch {
            if let saved = try? ScanFolderStore.shared.current() { selectedFolder = saved; folderReady = true }
            self.error = error.localizedDescription
        }
    }

    @MainActor private func createSeparate(_ entry: PendingWorkScan.Entry, asArchiveOnly: Bool = false) async {
        guard !scanning, !preparingFolder, folderReady else { return }
        scanning = true; error = nil; status = "正在建档：" + entry.title
        defer { scanning = false }
        do {
            if archiveOnly || asArchiveOnly || entry.metadataURL != nil {
                try await PendingWorkImport.archive(entry, context: context, allowDuplicate: true, inPlace: true)
                savedArchives.insert(entry.id)
            } else { try await PendingWorkImport.run(entry, context: context, allowDuplicate: true, inPlace: true) }
            imported.insert(entry.id); conflicts.remove(entry.id); confirmationPending.remove(entry.id); archivePending.remove(entry.id)
            result?.issues.removeAll { $0.id == entry.id }
        } catch is CancellationError { }
        catch {
            if case PendingImportError.noAudio = error { archivePending.insert(entry.id) }
            self.error = error.localizedDescription
        }
    }

    @MainActor private func scan() async {
        guard !scanning, !preparingFolder, folderReady else { return }
        scanning = true; error = nil; result = nil; matches = [:]; reviewing = nil; imported = []; savedArchives = []; archivePending = []; conflicts = []; confirmationPending = []; status = "正在扫描资料库…"
        defer { scanning = false; worker = nil }
        do {
            let selected = selectedFolder
            let inbox = try ScanFolderStore.shared.requireLocation(selected)
            // 以已保存的位置识别旧档案，不按文件夹名称或车牌猜测继承。
            let worksBeforeScan = try context.fetch(FetchDescriptor<Work>()).filter { !$0.isDeleted }
            let savedPaths = Set(worksBeforeScan.flatMap { [$0.mediaDirectory, $0.libraryScanPath ?? ""] }.filter { !$0.isEmpty })
            // 保留对历史 App 自建媒体副本的排除；回收站不占用用户原文件夹。
            let linkedPaths = Set(worksBeforeScan.flatMap { work in
                [work.mediaDirectory, work.libraryScanPath ?? ""].filter { path in
                    !path.isEmpty && (work.trashedAt == nil || BackupManifest.mediaPath(path))
                }
            })
            linkedFolderCount = linkedPaths.count
            let task = Task.detached(priority: .utility) {
                // 仅兼容旧版中断日志；新建档不再产生搬移日志。
                if selected.isDefault {
                    let oldInbox = URL.documentsDirectory.appendingPathComponent("待导入", isDirectory: true)
                    try PendingWorkMove.recover(inbox: oldInbox.resolvingSymlinksInPath(), library: inbox.resolvingSymlinksInPath(), savedPaths: savedPaths)
                }
                try Task.checkCancellation()
                return try LibraryFolderScan.scan(linkedPaths: linkedPaths, selection: selected)
            }
            worker = task
            var scanned = try await task.value
            guard !task.isCancelled, !Task.isCancelled else { return }
            let works = try context.fetch(FetchDescriptor<Work>())
            var indexed: [WorkSalesIdentity: [String]] = [:]
            for work in works where !work.isDeleted && work.trashedAt == nil {
                guard let identity = WorkSalesIdentityStore.identity(for: work) else { continue }
                let suffix = work.isHidden ? " · 已隐藏" : ""
                indexed[identity, default: []].append(work.displayTitle + suffix)
            }
            matches = indexed
            result = scanned
            for (offset, entry) in scanned.entries.enumerated() {
                try Task.checkCancellation()
                var reason: String?
                var duplicate = false
                if entry.id.isEmpty && entry.audioFileCount > 0 { reason = "请将这部作品放在独立作品文件夹中" }
                else if scanned.entries.contains(where: { $0.id != entry.id && ($0.id.hasPrefix(entry.id + "/") || entry.id.hasPrefix($0.id + "/")) }) {
                    reason = "作品目录重叠，请将每部作品分开放置"
                } else if scanned.issues.contains(where: { $0.id == entry.id || $0.id.hasPrefix(entry.id + "/") }) {
                    continue
                } else if let identity = entry.identity {
                    duplicate = scanned.entries.filter({ $0.identity == identity }).count > 1
                    if !duplicate { duplicate = !(try WorkSalesIdentityStore.candidates(for: identity, in: context)).isEmpty }
                }
                if reason == nil, duplicate {
                    conflicts.insert(entry.id); confirmationPending.insert(entry.id)
                    if !archiveOnly, entry.audioFileCount == 0, entry.metadataURL == nil { archivePending.insert(entry.id) }
                    continue
                }
                if reason == nil, !archiveOnly, entry.audioFileCount == 0, entry.metadataURL == nil {
                    archivePending.insert(entry.id)
                    if entry.codeWarning != nil { confirmationPending.insert(entry.id) }
                    reason = "未发现音频，可选择只建立此作品档案；来源文件保留"
                }
                if let reason {
                    scanned.issues.append(.init(id: entry.id, message: reason)); result = scanned
                    continue
                }
                if entry.codeWarning != nil {
                    confirmationPending.insert(entry.id)
                    continue
                }
                status = "正在入库 \(offset + 1)/\(scanned.entries.count)：" + entry.title
                do {
                    if archiveOnly || entry.metadataURL != nil {
                        try await PendingWorkImport.archive(entry, context: context, inPlace: true)
                        savedArchives.insert(entry.id)
                    }
                    else { try await PendingWorkImport.run(entry, context: context, inPlace: true) }
                    imported.insert(entry.id)
                } catch is CancellationError { throw CancellationError() }
                catch {
                    scanned.issues.append(.init(id: entry.id, message: error.localizedDescription))
                    if case PendingImportError.noAudio = error { archivePending.insert(entry.id) }
                    if case PendingImportError.recovery = error { result = scanned; throw error }
                }
                result = scanned
            }
            try Task.checkCancellation()
        } catch is CancellationError { }
        catch {
            if let id = selectedFolder.id { try? ScanFolderSelectionStore.refresh([id], context: context) }
            self.error = error.localizedDescription
        }
    }
}
