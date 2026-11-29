import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct WorkFolderAssociationSheet: View {
    let work: Work
    var onSaved: () -> Void = {}
    var providedSource: URL? = nil
    var rematching: LibraryInventoryScan.MissingFile? = nil
    var requiresScannedCandidate = false
    var allowsExistingTracks = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackStore.self) private var player
    @State private var choosingTrack: WorkFolderAssociation.Row?
    @State private var picking = false
    @State private var preview: WorkFolderAssociation.Preview?
    @State private var checked: WorkFolderAssociation.Checked?
    @State private var choices: [UUID: String] = [:]
    @State private var fileSearch = ""
    @State private var confirmed = false
    @State private var busy = false
    @State private var saved = false
    @State private var error: String?
    @State private var operation: Task<Void, Never>?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if rematching == nil {
                    SettingsSection("关联文件夹", symbol: "folder", solid: true) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("原文件留在所选位置。音轨名称、分组、隐藏和收听记录继续沿用档案；新增音轨可在关联后重新扫描接入。")
                                .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                            Button("选择这部故事的文件夹", systemImage: "folder") { picking = true }
                                .buttonStyle(.bordered).disabled(busy || saved)
                            if let preview { Text(preview.source.lastPathComponent).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                        }
                    }
                }
                if busy { ProgressView("正在核对文件与对应关系…") }
                if let error { Text(error).font(.footnote).foregroundStyle(theme.palette.secondaryText) }
                if let rematching, let preview, let row = preview.rows.first {
                    rematchContent(row: row, paths: preview.audio, selected: choices[rematching.id])
                } else if let preview {
                    ForEach(preview.rows) { row in
                        SettingsSection(row.title, symbol: "waveform", solid: true) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(row.currentPath.map { "当前关联 · " + $0 } ?? "当前未关联文件")
                                    .font(.caption).foregroundStyle(theme.palette.secondaryText).textSelection(.enabled)
                                Button { choosingTrack = row } label: {
                                    HStack {
                                        Text(choices[row.id, default: ""].isEmpty ? "暂未关联" : choices[row.id, default: ""])
                                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                                        Spacer(); Image(systemName: "chevron.up.chevron.down").font(.caption)
                                    }.frame(minHeight: 44).contentShape(Rectangle())
                                }.disabled(busy || saved)
                            }
                        }
                    }
                    SettingsSection("核对对应", symbol: "checkmark.circle", solid: true) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("同一文件只对应一条档案音轨。选择暂不关联会保留音轨和收听记录。")
                                .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                            Toggle("已确认属于这部故事，所选对应仍是原来的录音", isOn: $confirmed).font(.subheadline)
                                .disabled(busy || saved)
                            Button(checked == nil ? "核对所选对应" : "已核对，可以保存") { operation = Task { await check() } }
                                .buttonStyle(.bordered).disabled(!confirmed || busy || saved || checked != nil)
                        }
                    }
                }
                if saved { Text("文件夹与对应已保存。档案和收听记录保留。新音轨可通过重新扫描加入。") .font(.subheadline) }
            }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity).playbackContentPadding()
        }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { operation?.cancel(); dismiss() } label: {
                        PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                    }.accessibilityLabel("返回")
                }
                ToolbarItem(placement: .principal) { Text(rematching == nil ? "重新关联文件夹" : "匹配文件").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        operation = Task {
                            if rematching != nil { await check() }
                            await save()
                        }
                    } label: {
                        PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                    }.disabled(busy || saved || !canSave).accessibilityLabel("保存对应")
                }
            }
            .sheet(item: $choosingTrack) { row in
                WorkFolderAudioChoice(title: row.title, paths: preview?.audio ?? [],
                    occupied: Set(choices.filter { $0.key != row.id }.map(\.value))) { path in
                    set(path, for: row.id); choosingTrack = nil
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): operation = Task { await read(url) }
                case .failure(let error): if (error as NSError).code != NSUserCancelledError { self.error = error.localizedDescription }
                }
            }
            .task { if let providedSource { await read(providedSource) } }
            .onChange(of: confirmed) { _, _ in checked = nil }
            .onDisappear { operation?.cancel() }
    }

    private func rematchContent(row: WorkFolderAssociation.Row, paths: [String], selected: String?) -> some View {
        let visible = fileSearch.isEmpty ? paths : paths.filter { $0.localizedCaseInsensitiveContains(fileSearch) }
        return VStack(alignment: .leading, spacing: 16) {
            rematchCard(allowsExistingTracks ? "保留记录的原曲目" : "缺失音轨") {
                Text(row.title).font(.system(size: 16))
                if let path = row.currentPath {
                    Text(path).font(.body).foregroundStyle(theme.palette.primaryText)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            rematchCard("选择音频或视频") {
                if paths.count > 8 {
                    TextField("查找文件", text: $fileSearch).textFieldStyle(.roundedBorder)
                }
                if visible.isEmpty {
                    Text(paths.isEmpty ? "没有可匹配的音频或视频" : "没有找到文件")
                        .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visible, id: \.self) { path in
                        Button { set(path, for: row.id) } label: {
                            HStack(spacing: 8) {
                                Text(path).font(.body).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                if selected == path { Image(systemName: "checkmark").foregroundStyle(theme.palette.accent) }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected == path ? .isSelected : [])
                        if path != visible.last { Divider() }
                    }
                }
            }.disabled(busy || saved)
            if selected?.isEmpty == false {
                Toggle("确认将所选文件接到原曲目，并合并已有收听记录", isOn: $confirmed).font(.subheadline)
                    .padding(20).background { HomeSettingsCardSurface(radius: 12) }
                    .disabled(busy || saved)
            }
        }
    }

    private func rematchCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background { HomeSettingsCardSurface(radius: 12) }
    }

    private var canSave: Bool {
        guard let rematching else { return checked != nil }
        return confirmed && !choices[rematching.id, default: ""].isEmpty
    }
    private func set(_ path: String, for id: UUID) { choices[id] = path; checked = nil; confirmed = false }
    private func read(_ url: URL) async {
        guard !busy else { return }; busy = true; error = nil; checked = nil; confirmed = false
        defer { busy = false }
        do {
            let input = try WorkFolderAssociation.input(work, context: context)
            let target = rematching
            let constrained = requiresScannedCandidate
            let allowsExisting = allowsExistingTracks
            let task = Task.detached(priority: .utility) {
                try WorkFolderAssociation.read(source: url, input: input, rematching: target, requiresScannedCandidate: constrained, allowsExistingTracks: allowsExisting)
            }
            let value = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            try Task.checkCancellation()
            try WorkFolderAssociation.checkOwnership(value, context: context)
            preview = value; choices = Dictionary(uniqueKeysWithValues: value.rows.map { ($0.id, $0.suggested ?? "") })
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription; preview = nil }
    }
    private func check() async {
        guard !busy, let preview else { return }; busy = true; error = nil
        defer { busy = false }
        let chosen = choices, accepted = confirmed
        let task = Task.detached(priority: .utility) { try await WorkFolderAssociation.check(preview, choices: chosen, confirmed: accepted) }
        do {
            let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            try Task.checkCancellation(); checked = result
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
    private func save() async {
        guard !busy, let checked else { return }; busy = true; error = nil
        defer { busy = false }
        do {
            let candidate = checked.files.first.flatMap { checked.preview.scannedCandidates[$0.sourcePath] }
            error = try await WorkFolderAssociation.apply(checked, work: work, context: context) {
                if rematching == nil || player.currentTrack?.id == rematching?.id || player.currentTrack?.id == candidate {
                    try player.releaseMedia(for: work.id, message: "文件关联已更新，请重新播放")
                }
            }
            if let candidate { player.removeDeletedTrackFromQueue(candidate) }
            saved = true; self.checked = nil; onSaved()
            if error == nil { dismiss() }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription; self.checked = nil }
    }
}

/// 仅打开某一条对应时准备文件选项，避免每条旧音轨都同时生成整份文件菜单。
private struct WorkFolderAudioChoice: View {
    let title: String
    let paths: [String]
    let occupied: Set<String>
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    var body: some View {
        LibraryNavigationStack {
            List {
                Button("暂不关联，保留音轨记录") { choose("") }
                ForEach(paths.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { path in
                    Button { choose(path) } label: { Text(path).foregroundStyle(.primary) }
                        .disabled(occupied.contains(path))
                }
            }
            .searchable(text: $search, prompt: "查找文件")
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
