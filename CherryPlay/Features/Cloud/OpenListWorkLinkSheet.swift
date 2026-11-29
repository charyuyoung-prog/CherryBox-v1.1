import SwiftUI
import SwiftData

/// 全局关联选择目标作品；单作品更新与改位置使用独立的直接操作。
struct OpenListWorkLinkSheet: View {
    let connection: OpenListConnection
    let folder: [String]
    let onLinked: (Work) -> Void
    var rootEntries: [OpenListEntry]? = nil
    @Environment(PlaybackStore.self) private var player
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Query(sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @State private var search = ""
    @State private var linkedWithImageIssues: Work?
    @State private var imageIssues: [String] = []
    @State private var selected: UUID?
    @State private var busy = false
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    @State private var preparing = true
    @State private var files: [OpenListEntry]?
    @State private var metadata: OpenListImportMetadata?
    @State private var client: OpenListClient?
    @State private var index = OpenListImportIndex([])
    @State private var suggestedMatch: OpenListImportIndex.Match = .new
    private var chosen: Work? { works.first { $0.id == selected } }
    private var candidates: [Work] {
        works.filter { work in
            guard !work.isDeleted, work.trashedAt == nil, let record = index.records[work.id] else { return false }
            return search.isEmpty || record.title.localizedCaseInsensitiveContains(search) || (record.identity?.code.localizedCaseInsensitiveContains(search) ?? false)
        }
    }
    var body: some View {
        LibraryNavigationStack {
            ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let error {
                        Text(error).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                            .accessibilityIdentifier("openlist.link.error")
                    }
                    Text(folder.isEmpty ? "连接根目录" : folder.joined(separator: " / "))
                        .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).textSelection(.enabled)
                    if suggestedMatch == .new && linkedWithImageIssues == nil {
                    Button { link(createNew: true) } label: {
                        Label("新建作品并关联", systemImage: "plus").font(.system(size: 16, weight: .regular))
                            .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(theme.palette.accent, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(busy || preparing || linkedWithImageIssues != nil).accessibilityIdentifier("openlist.link.create")
                    }
                    if linkedWithImageIssues != nil {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("已建档 · \(imageIssues.count) 张图片未同步").font(.system(size: 16))
                            DisclosureGroup("查看原因") {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(imageIssues.enumerated()), id: \.offset) { _, reason in
                                    Text(reason).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                }
                            }.font(.system(size: 13))
                        }.padding(20).background { HomeSettingsCardSurface(radius: 12) }
                    }
                    TextField("查找已有作品或 RJ 编码", text: $search).font(.system(size: 16))
                        .padding(20).background { HomeSettingsCardSurface(radius: 14) }.disabled(busy || preparing || linkedWithImageIssues != nil)
                    LazyVStack(spacing: 0) {
                        ForEach(candidates) { work in
                            Button { selected = work.id } label: {
                                WorkMediaFileRowContent(name: index.records[work.id]?.title ?? work.displayTitle, symbol: "doc",
                                    detail: index.records[work.id]?.identity?.code ?? "已有档案", selected: selected == work.id)
                                    .padding(.horizontal, 10).padding(.vertical, 8)
                            }.buttonStyle(.plain).accessibilityIdentifier("openlist.link.work." + work.id.uuidString)
                            if work.id != candidates.last?.id { Divider().padding(.leading, 48).padding(.trailing, 10) }
                        }
                    }.background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                        .clipShape(RoundedRectangle(cornerRadius: 16)).disabled(busy || preparing || linkedWithImageIssues != nil)
                    if candidates.isEmpty && !preparing { Text("未找到作品").font(.system(size: 13)) }
                    if preparing { ProgressView("正在读取作品资料…").font(.system(size: 13)) }
                    if busy { ProgressView("正在关联…").font(.system(size: 13)) }
                    if !preparing && files == nil { Button("重新读取", action: prepare).font(.system(size: 13)) }
                }.padding(20).id("link.top")
            }.onChange(of: error) { _, value in
                if value != nil { scroll.scrollTo("link.top", anchor: .top) }
            }.onChange(of: linkedWithImageIssues?.id) { _, value in
                if value != nil { scroll.scrollTo("link.top", anchor: .top) }
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { Text("关联作品档案").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText) }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { if let work = linkedWithImageIssues { onLinked(work); dismiss() } else { link() } } label: { PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }
                            .disabled((chosen == nil && linkedWithImageIssues == nil) || busy || preparing).accessibilityLabel(linkedWithImageIssues == nil ? "关联到这部作品" : "完成并返回").accessibilityIdentifier("openlist.link.confirm")
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button { task?.cancel(); dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }.accessibilityLabel("取消").accessibilityIdentifier("openlist.link.cancel")
                    }
                }.onDisappear {
                    let running = task; let prepared = metadata
                    running?.cancel()
                    Task.detached(priority: .utility) {
                        _ = await running?.result
                        prepared?.cleanup()
                    }
                }
            }
        }.task { prepare() }
    }
    private func prepare() {
        task?.cancel(); metadata?.cleanup(); metadata = nil; files = nil
        preparing = true; error = nil
        let client = OpenListClient(connection: connection); self.client = client
        task = Task {
            defer { preparing = false }
            do {
                let index = try await OpenListImportIndex.snapshot(works); self.index = index
                let source = try OpenListSource(connection: connection, folder: folder)
                let job = Task.detached(priority: .userInitiated) {
                    let files = try await OpenListAssociation.contents(client: client, folder: folder, rootEntries: rootEntries)
                    let metadata = try await OpenListImportMetadata.read(client: client, source: source, files: files)
                    return (files, metadata)
                }
                let (files, metadata) = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                guard !Task.isCancelled else { metadata.cleanup(); return }
                self.files = files; self.metadata = metadata
                suggestedMatch = index.match(source: source, identity: metadata.identity)
                if case .existing(let id) = suggestedMatch {
                    selected = id
                    search = metadata.identity?.code ?? index.records[id]?.title ?? ""
                } else if suggestedMatch == .ambiguous { selected = nil; search = metadata.identity?.code ?? "" }
            } catch is CancellationError { }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
    private func link(createNew: Bool = false) {
        guard createNew || chosen != nil else { return }
        busy = true; error = nil
        task = Task {
            defer { busy = false }
            do {
                guard let files, var metadata, let client else { throw OpenListImportError.changed }
                try Task.checkCancellation()
                let source = try OpenListSource(connection: connection, folder: folder)
                let linked: Work
                if createNew {
                    imageIssues = try await metadata.addImages(client: client, source: source, files: files)
                    try Task.checkCancellation()
                    linked = try await OpenListAssociation.create(source: source, files: files, context: context, metadata: metadata)
                } else if let chosen {
                    try player.prepareOpenListSync(for: chosen)
                    defer { player.finishOpenListSync(context: context) }
                    try await OpenListAssociation.apply(source: source, files: files, to: chosen, context: context, inventory: .all, replacingSource: true, separatesRecords: true)
                    linked = chosen
                } else { return }
                if !Task.isCancelled {
                    if !imageIssues.isEmpty { linkedWithImageIssues = linked }
                    else { onLinked(linked); dismiss() }
                }
            } catch is CancellationError { }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
