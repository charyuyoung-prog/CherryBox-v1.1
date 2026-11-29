import SwiftUI
import SwiftData

struct InventoryFileReviewSheet: View {
    let work: Work
    let stamp: LibraryInventoryScan.Stamp
    let onAccepted: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @State private var preview: InventoryFileReview.Preview?
    @State private var confirmed = false
    @State private var updatesDuration = false
    @State private var busy = true
    @State private var error: String?
    @State private var operation: Task<Void, Never>?

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(stamp.path).font(.system(size: 16))
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if let preview {
                            note("当前文件时长 \(preview.currentDuration.formatted(.number.precision(.fractionLength(1)))) 秒")
                            if let duration = preview.oldDuration {
                                note("原记录时长 \(duration.formatted(.number.precision(.fractionLength(1)))) 秒")
                            }
                        }
                        if busy { ProgressView("正在核对文件") }
                        if let error { note(error).textSelection(.enabled) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    .background { HomeSettingsCardSurface(radius: 12) }
                    if preview != nil {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("这是同一段录音", isOn: $confirmed)
                            Toggle("同步当前文件时长", isOn: $updatesDuration)
                            if updatesDuration { note("播放位置超出新时长时，将调整到结尾。") }
                        }.disabled(busy)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                            .background { HomeSettingsCardSurface(radius: 12) }
                    }
                }.playbackContentPadding().padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .font(.subheadline).background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("核对文件变化")
                        .font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button { operation?.cancel(); dismiss() } label: {
                        PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                    }.accessibilityLabel("关闭")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { operation = Task { await accept() } } label: {
                        PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                    }.accessibilityLabel("确认并保留原音轨").disabled(preview == nil || !confirmed || busy)
                }
            }
            .interactiveDismissDisabled(busy)
            .task {
                operation = Task {
                    defer { busy = false }
                    do { preview = try await InventoryFileReview.prepare(work: work, stamp: stamp) }
                    catch is CancellationError { }
                    catch { self.error = reviewError(error) }
                }
            }
            .onDisappear { operation?.cancel() }
            .onChange(of: updatesDuration) { _, _ in confirmed = false }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    @MainActor private func accept() async {
        guard let preview, confirmed, !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            try await InventoryFileReview.accept(preview, work: work, updatingDuration: updatesDuration, context: context) {
                if player.currentTrack?.id == preview.trackID {
                    try player.releaseMedia(for: work.id, message: "已停止播放，请在核对完成后重新播放")
                }
            }
            onAccepted(); dismiss()
        } catch is CancellationError { }
        catch { self.error = reviewError(error); self.preview = nil; confirmed = false }
    }

    private func reviewError(_ error: Error) -> String {
        if error is WorkRelinkError {
            return "文件、音轨或检查基线已变化，请返回媒体库存更新，重新扫描后核对。"
        }
        return error.localizedDescription
    }
}
