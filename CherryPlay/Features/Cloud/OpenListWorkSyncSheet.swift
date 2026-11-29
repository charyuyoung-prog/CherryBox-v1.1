import SwiftUI
import SwiftData

/// 单作品更新直接使用已保存来源；更换位置由目录选择页调用，不再选择档案或下载。
struct OpenListWorkSyncSheet: View {
    let work: Work
    let connection: OpenListConnection
    let folder: [String]
    var refresh = false
    let onSaved: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var operation: Task<Void, Never>?
    @State private var busy = false
    @State private var error: String?
    @State private var phase = "正在读取目录…"
    var body: some View {
        LibraryNavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                Text(work.displayTitle).font(.system(size: 16))
                Text(folder.isEmpty ? "/" : folder.joined(separator: " / ")).font(.system(size: 13))
                    .foregroundStyle(theme.palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                if busy { ProgressView(phase).font(.system(size: 13)).accessibilityIdentifier("openlist.sync.progress") }
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).accessibilityIdentifier("openlist.sync.error") }
                Spacer()
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { Text(refresh ? "更新在线目录" : "关联在线目录").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText) }
                    ToolbarItem(placement: .topBarTrailing) {
                        if !busy && error != nil {
                            Button(action: start) { PageActionSymbol(symbol: "arrow.clockwise", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }.accessibilityLabel("重试")
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: cancel) { PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }.accessibilityLabel("取消").accessibilityIdentifier("openlist.sync.cancel")
                    }
                }
        }.task { start() }.onDisappear { operation?.cancel() }
    }
    private func cancel() { operation?.cancel(); dismiss() }
    private func start() {
        guard !busy else { return }
        busy = true; error = nil; phase = "正在读取目录…"
        operation = Task {
            defer { busy = false }
            do {
                let source = try OpenListSource(connection: connection, folder: folder)
                let files = try await OpenListAssociation.contents(client: OpenListClient(connection: connection), folder: folder, refresh: refresh)
                try Task.checkCancellation(); phase = "正在更新音轨…"
                try player.prepareOpenListSync(for: work)
                defer { player.finishOpenListSync(context: context) }
                try await OpenListAssociation.apply(source: source, files: files, to: work, context: context,
                                                    inventory: .all, replacingSource: true, separatesRecords: true)
                if !Task.isCancelled { onSaved(); dismiss() }
            } catch is CancellationError { }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
