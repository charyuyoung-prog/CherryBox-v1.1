import SwiftUI
import SwiftData

struct WorkAudioReplacementSheet: View {
    let work: Work
    let trackID: UUID
    let source: URL
    let paths: [String]
    let onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @State private var path = ""
    @State private var preview: WorkAudioReplacement.Preview?
    @State private var receipt: WorkAudioReplacement.Receipt?
    @State private var resetPosition = false
    @State private var confirmed = false
    @State private var busy = false
    @State private var error: String?
    @State private var operation: Task<Void, Never>?
    @State private var changed = false

    var body: some View {
        LibraryNavigationStack {
            Form {
                if let receipt {
                    Section {
                        Text("已替换并保存。原音轨身份、合集关系和历史统计保留。")
                        Text("旧媒体保留在本地恢复区；本页关闭前可撤销本次替换。")
                            .font(.caption)
                        Text(receipt.folder.path).font(.caption).textSelection(.enabled)
                        Button("撤销本次替换") { run { try await WorkAudioReplacement.undo(receipt, work: work, context: context, beforeRestoring: release); self.receipt = nil; preview = nil; changed = true; error = "已撤销，原文件与原播放位置恢复。" } }
                            .disabled(busy)
                    }
                } else {
                    Section("选择对应的来源音频") {
                        Picker("来源文件", selection: $path) {
                            Text("请选择").tag("")
                            ForEach(paths, id: \.self) { Text($0).tag($0) }
                        }.disabled(busy)
                        Button("核对此文件") { run { preview = try await WorkAudioReplacement.prepare(work: work, trackID: trackID, source: source, path: path) } }
                            .disabled(path.isEmpty || busy)
                    }
                    if let preview {
                        Section("人工对应") {
                            Text("原音轨：" + preview.oldPath)
                            Text("新文件：" + preview.incoming.sourcePath)
                            Text("新时长：\(preview.duration.formatted(.number.precision(.fractionLength(1)))) 秒")
                            Toggle("不同内容，播放位置从零开始", isOn: $resetPosition).disabled(busy)
                            Text("同一录音的改名或新版可保留播放位置，超出新时长时收回到结尾；不同内容请从零开始。音轨身份、合集、稍后再听及历史统计保留。字幕不会自动替换，请另行核对。正在播放此轨时会先停止播放。")
                                .font(.caption)
                            Toggle("确认此文件对应原音轨，并替换媒体", isOn: $confirmed).disabled(busy)
                            Button("替换并保存") { run { receipt = try await WorkAudioReplacement.replace(preview, source: source, work: work, resetPosition: resetPosition, context: context, beforeReplacing: release); changed = true } }
                                .disabled(!confirmed || busy)
                        }
                    }
                }
                if busy { ProgressView("正在核对并处理文件"); Button("取消处理") { operation?.cancel() } }
                if let error { Text(error).font(.subheadline) }
            }
            .font(.subheadline).textCase(nil).listSectionSpacing(16)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .tint(theme.palette.accent).foregroundStyle(theme.palette.primaryText)
            .navigationTitle("替换或手动对应").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            .onChange(of: path) { _, _ in preview = nil; confirmed = false }
            .onChange(of: resetPosition) { _, _ in confirmed = false }
            .onDisappear { operation?.cancel(); if changed { onChanged() } }
        }
    }
    private func release() throws {
        if player.currentTrack?.id == trackID { try player.releaseMedia(for: work.id, message: "媒体已核对，请重新播放") }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; error = nil; confirmed = false
        operation = Task { @MainActor in
            defer { busy = false; operation = nil }
            do { try await action() }
            catch is CancellationError { }
            catch { self.error = error.localizedDescription; preview = nil }
        }
    }
}
