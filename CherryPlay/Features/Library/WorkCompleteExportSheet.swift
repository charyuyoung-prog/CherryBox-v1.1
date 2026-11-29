import SwiftUI
import SwiftData

struct WorkCompleteExportSheet: View {
    enum Mode: String, Identifiable {
        case complete, archive
        var id: String { rawValue }
        var name: String { self == .complete ? "完整作品" : "作品档案" }
    }
    let work: Work
    var mode: Mode = .complete
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @State private var progress = Progress()
    @State private var directory: URL?
    @State private var output: URL?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    var body: some View {
        Group {
            if let output {
                BackupDocumentExporter(url: output, finish: { failure in
                    if let failure { error = failure.localizedDescription; self.output = nil }
                    else { clean(); dismiss() }
                }, cancel: { clean(); dismiss() })
            } else {
                LibraryNavigationStack {
                    VStack(spacing: 20) {
                        if let error { Text(error).font(.system(size: 16)) }
                        else {
                            ProgressView("正在打包\(mode.name)…")
                            Text(mode == .complete ? "包含作品档案、采用的图片和当前可读取的原文件。" : "包含当前作品资料、音轨整理、收听记录及关联人物档案和已采用图片。").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                        }
                        Button(error == nil ? "取消" : "关闭") { progress.cancel(); task?.cancel(); if error != nil { clean(); dismiss() } }
                            .font(.system(size: 16)).frame(maxWidth: .infinity, minHeight: 48)
                            .background(theme.palette.accent.opacity(0.10), in: Capsule())
                    }.padding(20).foregroundStyle(theme.palette.primaryText).background { HomeAtmosphere() }
                        .navigationTitle("导出" + mode.name).navigationBarTitleDisplayMode(.inline)
                }
            }
        }.interactiveDismissDisabled().task { start() }
    }
    private func clean() { if let directory { try? FileManager.default.removeItem(at: directory) }; directory = nil }
    private func start() {
        guard task == nil else { return }
        task = Task {
            do {
                if mode == .complete { player.pause() }
                let snapshot = try WorkCompleteExport.snapshot(work: work, context: context)
                guard let record = snapshot.works.first else { throw BackupError.invalid }
                let data = try JSONEncoder().encode(record)
                let archiveOnly = mode == .archive
                let presentation = try await TrackStore.loadPresentation(for: work, context: context, includingRemoved: true,
                    readsCurrentFiles: !archiveOnly, archiveOnly: archiveOnly)
                let text = WorkMetadataText.export(work: work, presentation: presentation, includesAvailability: !archiveOnly)
                let source = mode == .complete ? work.mediaDirectory : "", library = try WorkFiles.libraryURL()
                let cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let stage = cache.appendingPathComponent("WorkExport-" + UUID().uuidString)
                directory = stage
                let cancellation = progress
                let worker = Task.detached(priority: .userInitiated) {
                    let root = source.isEmpty ? nil : try WorkFiles.url(for: source)
                    let archive = try BackupArchive.export(snapshot, library: library,
                        directory: try BackupArchive.makeTaskDirectory(in: stage), progress: cancellation, update: { _, _ in })
                    return try WorkCompleteExport.write(root: root, directory: stage, record: data, metadata: text,
                                                        archiveBackup: archive, progress: cancellation, archiveOnly: archiveOnly)
                }
                let zip = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { cancellation.cancel() })
                try Task.checkCancellation()
                let name = String(work.displayTitle.map { "/\\:\r\n".contains($0) ? "_" : $0 }.prefix(60))
                let named = stage.appendingPathComponent((name.isEmpty ? "作品" : name) + "-" + mode.name + ".zip")
                try FileManager.default.moveItem(at: zip, to: named)
                output = named
            } catch is CancellationError { clean(); dismiss() }
            catch { clean(); self.error = "导出未完成，原文件仍保留。\n" + error.localizedDescription }
        }
    }
}
