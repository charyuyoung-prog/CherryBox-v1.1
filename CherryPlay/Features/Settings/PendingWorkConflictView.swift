import SwiftUI
import SwiftData

/// 重复作品的例外处理，直接使用扫描找到的来源，不重复选择文件。
struct PendingWorkConflictView: View {
    let entry: PendingWorkScan.Entry
    var archiveOnly = false
    var onAttached: () -> Void = {}
    let onCreateSeparate: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var candidates: [Work] = []
    @State private var selected: Work?
    @State private var source: URL?
    @State private var error: String?
    @State private var associationSaved = false
    @State private var busy = false
    @State private var attaching: Task<Void, Never>?

    var body: some View {
        LibraryNavigationStack {
            ZStack {
                HomeAtmosphere()
                ScrollView {
                    VStack(alignment: .leading, spacing: AppLayout.rowSpacing) {
                        SettingsSection("待导入作品", symbol: "shippingbox", solid: true) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(entry.title).font(.subheadline.weight(.semibold))
                                Text(entry.code).font(.caption).foregroundStyle(theme.palette.secondaryText)
                            }.padding(12)
                        }
                        if let error { Text(error).font(.subheadline) }
                        if busy { ProgressView("正在接入媒体…") }
                        SettingsSection("沿用已有档案 · \(candidates.count) 份", symbol: "folder", solid: true) {
                            if candidates.isEmpty { Text("暂无已有档案").font(.subheadline).padding(12) }
                            ForEach(candidates, id: \.id) { work in
                                Button { open(work) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(work.displayTitle).font(.subheadline)
                                        Text(work.importedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                                        Text(actionTitle(for: work)).font(.caption)
                                            .foregroundStyle(theme.palette.secondaryText)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                }.buttonStyle(.plain).disabled(work.trashedAt != nil || busy || archiveOnly || entry.audioFileCount == 0 || source == nil)
                            }
                        }
                        Button("另建一份作品档案") { dismiss(); onCreateSeparate() }
                            .buttonStyle(.borderedProminent).frame(minHeight: AppLayout.interactionHeight)
                            .disabled(source == nil || busy)
                    }.padding(AppLayout.pageHorizontalInset).frame(maxWidth: 640).frame(maxWidth: .infinity)
                }
            }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("处理重复作品").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(busy ? "取消接入" : "暂不处理") { if busy { attaching?.cancel() } else { dismiss() } } } }
                .task {
                    do {
                        guard let identity = entry.identity else { throw WorkRelinkError.changed }
                        candidates = try WorkSalesIdentityStore.candidates(for: identity, in: context)
                        source = try LibraryFolderScan.sourceURL(entry)
                    } catch { self.error = error.localizedDescription }
                }
                .interactiveDismissDisabled(busy)
                .onDisappear { attaching?.cancel() }
                .sheet(item: $selected, onDismiss: {
                    if associationSaved { onAttached(); dismiss() }
                }) { work in
                    LibraryNavigationStack {
                        WorkFolderAssociationSheet(work: work, onSaved: { associationSaved = true }, providedSource: source)
                    }
                }
        }
    }
    private func actionTitle(for work: Work) -> String {
        if work.trashedAt != nil { return "回收站 · 请先恢复" }
        if archiveOnly { return "档案已存在" }
        if WorkZIPArchiveStore.isEmpty(work) { return "沿用档案并接入整部媒体" }
        return "核对并重新关联文件夹"
    }

    private func open(_ work: Work) {
        do {
            guard !work.isDeleted, work.trashedAt == nil, WorkSalesIdentityStore.identity(for: work) == entry.identity else { throw WorkRelinkError.changed }
            if WorkZIPArchiveStore.isEmpty(work) {
                busy = true; error = nil
                attaching = Task {
                    defer { busy = false; attaching = nil }
                    do {
                        try await PendingWorkImport.run(entry, context: context, existing: work, inPlace: true)
                        onAttached(); dismiss()
                    } catch is CancellationError { }
                    catch { self.error = error.localizedDescription }
                }
                return
            }
            selected = work
        } catch { self.error = error.localizedDescription }
    }
}
