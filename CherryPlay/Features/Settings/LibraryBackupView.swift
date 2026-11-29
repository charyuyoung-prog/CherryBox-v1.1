import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct LibraryBackupView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(PlaybackStore.self) private var player
    @ScaledMetric(relativeTo: .body) private var rowHeight = 52.0
    @ScaledMetric(relativeTo: .body) private var iconWidth = 18.0
    @ScaledMetric(relativeTo: .footnote) private var cardSpacing = 48.0
    @ScaledMetric(relativeTo: .footnote) private var captionHeight = 16.0
    @ScaledMetric(relativeTo: .footnote) private var captionSpacing = 8.0
    @State private var backup = BackupCoordinator()
    @State private var records = RJRecordMigrationSession()
    @State private var importing = false
    @State private var importKind: ImportKind = .library
    @State private var exportingShare = false
    @State private var shareDocument: LibraryMetadataShareDocument?
    @State private var pendingShare: LibraryMetadataShare?
    @State private var shareBusy = false

    private enum ImportKind { case library, records, share }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: max(0, cardSpacing - captionHeight - captionSpacing)) {
                VStack(alignment: .leading, spacing: captionSpacing) {
                    section("备份") {
                        Button { Task { await backup.export(context: context, player: player) } } label: {
                            actionRow("作品档案备份", symbol: "square.and.arrow.up")
                        }
                        Divider()
                        Button { Task { await exportShare() } } label: {
                            actionRow("分享版备份", symbol: "arrow.up.doc")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: captionSpacing) {
                    section("恢复") {
                        NavigationLink { ArchiveRestoreView() } label: {
                            actionRow("恢复档案", symbol: "square.and.arrow.down", showsChevron: true)
                        }
                    }
                    if records.busy || records.plan != nil || records.result != nil || records.error != nil {
                        RJRecordMigrationView(session: records) {
                            records.apply(context: context, player: player)
                        }
                    }
                }
                NavigationLink { LibraryResetView() } label: {
                    actionRow("格式化资料库", symbol: "trash", showsChevron: true)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 20)
                }
                .homeGlass(radius: 12, showsFlowers: false)
                VStack(alignment: .leading, spacing: captionSpacing) {
                    Text("作品档案备份：保存自己的档案、整理与使用记录，用于恢复个人资料库。")
                    Text("分享版备份：分享作品与人物资料，不含购买、收听等个人记录。")
                    Text("两者均不含原音频、字幕及附件。分享前请检查自填文字。")
                }
                .font(.system(size: 13))
                .foregroundStyle(theme.palette.secondaryText)
            }
            .font(.body).buttonStyle(.plain)
            .frame(maxWidth: 640, alignment: .leading)
            .padding(AppLayout.pageHorizontalInset)
            .frame(maxWidth: .infinity).playbackContentPadding()
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("档案备份与恢复").font(.system(size: 20, weight: .regular)).foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("返回")
            }
        }
        .disabled(shareBusy || records.busy || backup.busy || backup.preview != nil || backup.lightPreview != nil || backup.exportURL != nil)
        .fileImporter(isPresented: $importing, allowedContentTypes: [importKind == .share ? .json : .zip], onCompletion: importFile)
        .fileExporter(isPresented: $exportingShare, document: shareDocument, contentType: .json,
                      defaultFilename: "CherryBox-分享版备份") { result in
            shareDocument = nil
            if case .failure(let error) = result { backup.error = error.localizedDescription }
        }
        .confirmationDialog("导入分享版备份", isPresented: Binding(
            get: { pendingShare != nil }, set: { if !$0 { pendingShare = nil } }
        ), titleVisibility: .visible, presenting: pendingShare) { share in
            Button("新增缺少的作品") { applyShare(share, overwrite: false) }
            Button("仅覆盖同编号作品资料") { applyShare(share, overwrite: true) }
            Button("取消", role: .cancel) {}
        } message: { share in
            Text("文件包含 \(share.stories.count) 部作品和 \(share.people.count) 份人物整理。覆盖只更新分享包提供的作品资料，按完整 RJ／BJ 编号匹配。")
        }
        .sheet(isPresented: Binding(get: { backup.busy || backup.preview != nil || backup.lightPreview != nil || backup.exportURL != nil }, set: { if !$0 && !backup.busy { backup.discard() } })) {
            Group {
                if backup.busy {
                    VStack(alignment: .leading, spacing: 12) {
                        ProgressView(value: backup.progress) { Text(backup.message) }
                        Button("取消", role: .cancel) { backup.cancel() }
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(theme.palette.accent.opacity(0.10), in: Capsule())
                            .buttonStyle(.plain)
                    }.padding(20).homeGlass(radius: 12, showsFlowers: false)
                    .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                    .frame(maxWidth: 640).padding(AppLayout.pageHorizontalInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background { HomeAtmosphere() }
                } else if let plan = backup.lightPreview {
                    LightBackupRestorePreview(backup: backup, plan: plan, context: context, player: player)
                } else if let plan = backup.preview {
                    LibraryNavigationStack {
                        List {
                            Text("备份时间：\(plan.manifest.createdAt.formatted(date: .abbreviated, time: .shortened))")
                            Text("包含 \(plan.manifest.works.count) 部作品、\(plan.manifest.files.count) 个文件")
                            Text(plan.summary)
                            Text("现有文件不被替换；已有设置保持不变。")
                        }
                        .font(.subheadline).scrollContentBackground(.hidden).background { HomeAtmosphere() }
                        .navigationTitle("恢复预览").navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("取消") { backup.discard() } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("恢复") { Task { await backup.restore(context: context, player: player) } }
                            }
                        }
                    }
                } else if let url = backup.exportURL {
                    BackupDocumentExporter(url: url, finish: { backup.finishExport($0) }, cancel: { backup.discard() })
                }
            }.interactiveDismissDisabled()
        }
        .alert("操作未完成", isPresented: Binding(get: { backup.error != nil }, set: { if !$0 { backup.error = nil } })) {
            Button("好", role: .cancel) { backup.error = nil }
        } message: { Text(backup.error ?? "") }
        .alert("档案备份与恢复", isPresented: Binding(get: { backup.result != nil }, set: { if !$0 { backup.result = nil } })) {
            Button("好", role: .cancel) { backup.result = nil }
        } message: { Text(backup.result ?? "") }
    }

    private func chooseBackup(_ kind: ImportKind) {
        importKind = kind
        importing = true
    }

    private func importFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            records.clear()
            switch importKind {
            case .library: Task { await backup.prepare(url, context: context, player: player) }
            case .records: Task { await records.read(url, context: context, player: player) }
            case .share: Task { await readShare(url) }
            }
        } catch {
            if importKind == .records {
                records.clear()
                records.error = error.localizedDescription
            } else {
                backup.error = error.localizedDescription
            }
        }
    }

    private func exportShare() async {
        shareBusy = true
        defer { shareBusy = false }
        do {
            let share = try LibraryMetadataShare.capture(in: context)
            let data = try await Task.detached { try share.encoded() }.value
            shareDocument = LibraryMetadataShareDocument(data: data)
            exportingShare = true
        } catch { backup.error = error.localizedDescription }
    }

    private func readShare(_ url: URL) async {
        shareBusy = true
        defer { shareBusy = false }
        do { pendingShare = try await Task.detached { try LibraryMetadataShare.read(url) }.value }
        catch { backup.error = error.localizedDescription }
    }

    private func applyShare(_ share: LibraryMetadataShare, overwrite: Bool) {
        do {
            backup.result = try overwrite ? share.overwriteMatchingStories(in: context) : share.insert(in: context)
        } catch { backup.error = error.localizedDescription }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: "", titleFont: .system(size: 13, weight: .regular),
            titleSpacing: captionSpacing, contentInset: 20, showsTitleSymbol: false,
            contentVerticalInset: 0, titleHorizontalInset: 0, titleMinHeight: captionHeight, radius: 12, content: content)
    }

    private func actionRow(_ title: String, symbol: String, showsChevron: Bool = false) -> some View {
        HStack(spacing: 8) {
            SettingsIconLabel(title, symbol: symbol, columnWidth: iconWidth, iconSize: iconWidth)
                .font(.system(size: 16, weight: .regular))
            Spacer(minLength: 8)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                    .accessibilityHidden(true)
            }
        }.frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading).contentShape(Rectangle())
    }
}

private struct LibraryMetadataShareDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw BackupError.invalid }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// 直接交给系统复制 ZIP，避免将整部资料库读入内存。
struct BackupDocumentExporter: UIViewControllerRepresentable {
    let url: URL
    let finish: (Error?) -> Void
    let cancel: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: BackupDocumentExporter
        init(_ parent: BackupDocumentExporter) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.finish(urls.isEmpty ? CocoaError(.fileWriteUnknown) : nil)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { parent.cancel() }
    }
}
