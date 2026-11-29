import SwiftUI
import SwiftData

/// 全局扫描、同车牌核对与一次确认；单作品页面不使用此布局。
struct OpenListBatchImportSheet: View {
    let connection: OpenListConnection
    let folder: [String]
    let onFinished: () -> Void
    var scope: OpenListImportScope? = nil
    @Query private var works: [Work]
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var plans: [OpenListImportPlan] = []
    @State private var index = OpenListImportIndex([])
    @State private var selected = Set<String>()
    @State private var operation: Task<Void, Never>?
    @State private var busy = false
    @State private var finished = false
    @State private var phase = ""
    @State private var error: String?
    @State private var scanIssues: [String: String] = [:]
    @State private var results: [String: String] = [:]
    @State private var completed = 0
    @State private var importIssues: [String: [String]] = [:]
    @State private var failed = Set<String>()

    var body: some View {
        let review = reviewItems
        return LibraryNavigationStack {
            ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack {
                        Text("\(selected.count) / \(plans.count) 部作品").font(.system(size: 13))
                        Spacer()
                        Button(selected.count == selectable.count ? "取消全选" : "全选") {
                            selected = selected.count == selectable.count ? [] : Set(selectable.map(\.id))
                        }.font(.system(size: 13)).disabled(busy || finished || plans.isEmpty)
                            .accessibilityIdentifier("openlist.batch.selectAll")
                    }
                    if busy { ProgressView(phase).font(.system(size: 13)).accessibilityIdentifier("openlist.batch.progress") }
                    if finished { Text("已完成 \(completed) 部作品").font(.system(size: 16)).accessibilityIdentifier("openlist.batch.result") }
                    if !review.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("需要核对 \(review.count) 部作品").font(.system(size: 16))
                                .accessibilityIdentifier("openlist.batch.issues")
                            ForEach(review) { item in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(item.title).font(.system(size: 16))
                                    Text(item.path).font(.system(size: 13)).textSelection(.enabled)
                                    Text(item.status).font(.system(size: 13))
                                    DisclosureGroup("原因（\(item.details.count)）") {
                                        ForEach(Array(item.details.enumerated()), id: \.offset) { _, detail in
                                            Text(detail).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }.font(.system(size: 13))
                                }
                                if item.id != review.last?.id { Divider() }
                            }
                        }.padding(20).background { HomeSettingsCardSurface(radius: 12) }
                    }
                    if let error { Text(error).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
                    LazyVStack(spacing: 0) {
                        ForEach(plans) { plan in
                            Button {
                                if !selected.insert(plan.id).inserted { selected.remove(plan.id) }
                            } label: {
                                WorkMediaFileRowContent(name: plan.title, symbol: "folder",
                                    detail: detail(plan) + (results[plan.id].map { " · " + $0 } ?? ""),
                                    selected: selected.contains(plan.id))
                                    .padding(.horizontal, 10).padding(.vertical, 8)
                            }.buttonStyle(.plain).disabled(busy || finished || plan.match == .ambiguous)
                                .accessibilityIdentifier("openlist.batch.work." + plan.id)
                            if plan.id != plans.last?.id { Divider().padding(.leading, 48).padding(.trailing, 10) }
                        }
                    }.background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }.padding(20).id("batch.top")
            }.onChange(of: finished) { _, done in
                if done { scroll.scrollTo("batch.top", anchor: .top) }
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { Text("批量建档与关联").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText) }
                    ToolbarItem(placement: .topBarLeading) {
                        Button { operation?.cancel(); dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }
                            .accessibilityLabel("取消").accessibilityIdentifier("openlist.batch.cancel")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { if finished { onFinished(); dismiss() } else { run() } } label: {
                            PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                        }.disabled(busy || (!finished && selected.isEmpty))
                            .accessibilityLabel(finished ? "完成并返回" : "确认关联所选作品")
                            .accessibilityIdentifier("openlist.batch.confirm")
                    }
                }
        }.task { scan() }.onDisappear {
            let running = operation; let metadata = plans.map(\.metadata)
            running?.cancel()
            Task.detached(priority: .utility) {
                _ = await running?.result
                metadata.forEach { $0.cleanup() }
            }
            }
        }
    }
    private struct ReviewItem: Identifiable {
        let id: String
        let title: String
        let path: String
        let status: String
        let details: [String]
    }
    private var reviewItems: [ReviewItem] {
        var items = scanIssues.map { path, reason in
            ReviewItem(id: path, title: path.components(separatedBy: "/").last ?? path, path: path,
                       status: "未建档 · 扫描失败", details: [reason])
        }
        for plan in plans {
            if let reasons = importIssues[plan.id] {
                items.append(ReviewItem(id: plan.id, title: plan.title, path: plan.id,
                    status: failed.contains(plan.id) ? "未完成 · 建档或关联失败" : "已建档 · 图片未完整同步", details: reasons))
            } else if finished && results[plan.id] == nil {
                items.append(ReviewItem(id: plan.id, title: plan.title, path: plan.id, status: "未处理",
                    details: [plan.match == .ambiguous || plan.duplicateFolder ? "同车牌存在多个候选，尚未确认来源或档案。" : "本次未选择。"]))
            }
        }
        return items.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
    private var selectable: [OpenListImportPlan] { plans.filter { $0.match != .ambiguous } }
    private func detail(_ plan: OpenListImportPlan) -> String {
        if plan.match == .ambiguous { return "多个候选，请单独关联" }
        let code = plan.metadata.identity?.code ?? "无车牌"
        if plan.duplicateFolder { return code + " · 同车牌多个目录" }
        if case .existing(let id) = plan.match { return code + " · 关联：" + (index.records[id]?.title ?? "已有档案") }
        return code + " · 新建档案"
    }
    private func scan() {
        guard !busy else { return }
        busy = true; error = nil; scanIssues = [:]
        let client = OpenListClient(connection: connection)
        operation = Task {
            defer { busy = false }
            do {
                let snapshot = try await OpenListImportIndex.snapshot(works); index = snapshot
                let job = Task.detached(priority: .userInitiated) {
                    try await OpenListImportCatalog.plans(client: client, root: folder, index: snapshot, issue: { path, message in
                        await MainActor.run { scanIssues[path] = message }
                    }, scope: scope) { message in
                        await MainActor.run { phase = message }
                    }
                }
                let loaded = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                guard !Task.isCancelled else { loaded.forEach { $0.metadata.cleanup() }; return }
                plans = loaded
                selected = Set(loaded.filter { $0.match != .ambiguous && !$0.duplicateFolder }.map(\.id))
            } catch is CancellationError { }
            catch {
                if !Task.isCancelled {
                    if scanIssues.isEmpty { scanIssues[folder.joined(separator: "/")] = error.localizedDescription }
                    finished = true
                }
            }
        }
    }
    private func run() {
        let chosen = plans.filter { selected.contains($0.id) }
        let codes = chosen.compactMap { $0.metadata.identity }
        guard Set(codes).count == codes.count else { error = "同车牌请只选择一个来源目录。"; return }
        busy = true; error = nil
        operation = Task {
            defer { busy = false }
            let client = OpenListClient(connection: connection)
            for (offset, plan) in chosen.enumerated() {
                if Task.isCancelled { return }
                phase = "正在关联 \(offset + 1)/\(chosen.count) · \(plan.title)"
                do {
                    _ = try await OpenListImportCommit.run(plan: plan, index: index, client: client, player: player, context: context) { issues in
                        importIssues[plan.id] = issues
                    }
                    completed += 1; results[plan.id] = importIssues[plan.id] == nil ? "已完成" : "已建档 · 图片未完整同步"
                } catch is CancellationError { return }
                catch { if Task.isCancelled { return }; failed.insert(plan.id); importIssues[plan.id] = [error.localizedDescription]; results[plan.id] = "未完成" }
            }
            finished = true
        }
    }
}

@MainActor enum OpenListImportCommit {
    static func run(plan: OpenListImportPlan, index: OpenListImportIndex, client: OpenListClient,
                    player: PlaybackStore, context: ModelContext, imageIssues: ([String]) -> Void = { _ in }) async throws -> Work {
        switch plan.match {
        case .ambiguous: throw OpenListImportError.ambiguous
        case .existing(let id):
            guard let previous = index.records[id],
                  let work = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })).first,
                  work.trashedAt == nil, OpenListSource.read(work.openListSource) == previous.source,
                  WorkSalesIdentityStore.identity(for: work) == previous.identity else { throw OpenListImportError.changed }
            try player.prepareOpenListSync(for: work)
            defer { player.finishOpenListSync(context: context) }
            try await OpenListAssociation.apply(source: plan.source, files: plan.files, to: work, context: context, inventory: .all, replacingSource: true, separatesRecords: true)
            return work
        case .new:
            var metadata = plan.metadata
            let issues = try await metadata.addImages(client: client, source: plan.source, files: plan.files)
            try Task.checkCancellation()
            let work = try await OpenListAssociation.create(source: plan.source, files: plan.files, context: context, metadata: metadata)
            if !issues.isEmpty { imageIssues(issues) }
            return work
        }
    }
}
