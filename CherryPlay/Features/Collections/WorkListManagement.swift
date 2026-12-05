import SwiftUI
import SwiftData

struct WorkListEditor: View {
    let list: WorkList
    let information: [UUID: LibraryWorkInfo]
    @State private var name: String
    @State private var detail: String
    @State private var selectedCover: UUID?
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(list: WorkList, information: [UUID: LibraryWorkInfo]) {
        self.list = list; self.information = information
        _name = State(initialValue: list.name); _detail = State(initialValue: list.detail)
        _selectedCover = State(initialValue: list.coverWorkID)
    }
    private var works: [Work] {
        var seen = Set<UUID>()
        return list.visibleItems.compactMap(\.work).filter { seen.insert($0.id).inserted }
    }
    var body: some View {
        LibraryNavigationStack {
            List {
                Section("名称与描述") {
                    TextField("收藏夹名称", text: $name, axis: .vertical)
                    TextField("描述（可留空）", text: $detail, axis: .vertical).lineLimit(3...8)
                }
                Section {
                    Button { selectedCover = nil } label: {
                        HStack {
                            Text("自动选择来源封面").foregroundStyle(theme.palette.primaryText)
                            Spacer()
                            CollectionSelectionMark(selected: selectedCover == nil)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityAddTraits(selectedCover == nil ? [.isSelected] : [])
                    ForEach(works) { work in
                        Button { selectedCover = work.id } label: {
                            HStack(spacing: 10) {
                                CollectionWorkLabel(title: work.displayTitle, cover: information[work.id]?.cover)
                                CollectionSelectionMark(selected: selectedCover == work.id)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityAddTraits(selectedCover == work.id ? [.isSelected] : [])
                    }
                    if works.isEmpty { Text("添加成员后可选择来源封面。").font(.caption) }
                } header: { Text("封面") } footer: { Text("名称、描述和封面统一在保存后生效，取消不更改。") }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            .collectionManagementStyle(theme)
            .navigationTitle("编辑收藏夹").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try CollectionStore.editWorkList(list, name: name, detail: detail, coverWorkID: selectedCover, context: context)
                            dismiss()
                        } catch { self.error = "未能保存。\n\(error.localizedDescription)" }
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct WorkListMembersEditor: View {
    let list: WorkList
    let information: [UUID: LibraryWorkInfo]
    let onSaved: () -> Void
    private let expectedIDs: Set<UUID>
    private var visibleEntries: [WorkListItem] { entries.filter { $0.work?.isHidden == false && $0.work?.trashedAt == nil } }
    @State private var entries: [WorkListItem]
    @State private var customOrder: Bool
    @State private var selected: Set<UUID> = []
    @State private var confirmsRemove = false
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(list: WorkList, information: [UUID: LibraryWorkInfo], onSaved: @escaping () -> Void = {}) {
        self.list = list; self.information = information; self.onSaved = onSaved
        expectedIDs = Set(list.items.map(\.id))
        _entries = State(initialValue: list.orderedItems)
        _customOrder = State(initialValue: list.usesCustomOrder)
    }

    var body: some View {
        LibraryNavigationStack {
            List {
                Section {
                    ForEach(visibleEntries) { item in
                        Button {
                            if selected.contains(item.id) { selected.remove(item.id) }
                            else { selected.insert(item.id) }
                        } label: {
                            HStack(spacing: 10) {
                                let info = item.work.flatMap { information[$0.id] }
                                CollectionWorkLabel(title: item.work?.displayTitle ?? "作品已不存在",
                                                    cover: info?.cover, actors: info?.actors ?? "")
                                CollectionSelectionMark(selected: selected.contains(item.id))
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityAddTraits(selected.contains(item.id) ? [.isSelected] : [])
                    }.onMove { source, destination in
                        var visible = visibleEntries
                        let ids = Set(visible.map(\.id))
                        visible.move(fromOffsets: source, toOffset: destination)
                        var next = 0
                        for index in entries.indices where ids.contains(entries[index].id) {
                            entries[index] = visible[next]; next += 1
                        }
                        customOrder = true
                    }
                }
                Button("恢复添加时间顺序") {
                    entries.sort {
                        $0.addedAt == $1.addedAt ? $0.id.uuidString < $1.id.uuidString : $0.addedAt < $1.addedAt
                    }
                    customOrder = false
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.environment(\.editMode, .constant(.active))
            .collectionManagementStyle(theme)
            .navigationTitle("批量编辑作品").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            guard Set(list.items.map(\.id)) == expectedIDs else { throw CollectionSaveError.foldersChanged }
                            try CollectionStore.editMembers(list, ids: entries.map(\.id), customOrder: customOrder, context: context)
                            onSaved(); dismiss()
                        } catch { self.error = "未能保存，请重试。\n\(error.localizedDescription)" }
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    HStack {
                        Button(selected.count == visibleEntries.count && !visibleEntries.isEmpty ? "取消全选" : "全选") {
                            selected = selected.count == visibleEntries.count ? [] : Set(visibleEntries.map(\.id))
                        }.disabled(visibleEntries.isEmpty)
                        Spacer()
                        Button("移除（\(selected.count)）", role: .destructive) { confirmsRemove = true }
                            .disabled(selected.isEmpty)
                    }
                }
            }
            .confirmationDialog("从收藏夹移除选中作品？", isPresented: $confirmsRemove, titleVisibility: .visible) {
                Button("移除选中作品", role: .destructive) {
                    entries.removeAll { selected.contains($0.id) }; selected = []
                }
            } message: { Text("资料库中的作品和媒体会保留。按「保存」后才应用此次移除。") }
        }
    }
}

struct WorkListWorkPicker: View {
    let list: WorkList
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var query = ""
    @State private var selected: Set<UUID> = []
    @State private var error: String?
    @State private var membership = ObservedPreparation<Set<UUID>>([])
    @State private var matchingRows: [WorkPickerRow]?

    var body: some View {
        LibraryNavigationStack {
            List {
                if works.isEmpty {
                    Text("资料库还没有作品，请先导入作品。")
                } else if matchingRows == nil {
                    ProgressView()
                } else if matchingRows?.isEmpty == true {
                    Text("没有匹配的作品。")
                }
                let rows = (matchingRows ?? []).movingToFront { selected.contains($0.id) || membership.value.contains($0.id) }
                ForEach(rows.movingToFront(where: { selected.contains($0.id) })) { row in
                    let added = membership.value.contains(row.id)
                    Button {
                        if selected.contains(row.id) { selected.remove(row.id) }
                        else { selected.insert(row.id) }
                    } label: {
                        HStack(spacing: 10) {
                            CollectionWorkLabel(title: row.title, cover: row.cover, actors: row.actors)
                            if added {
                                Text("已添加").font(.caption).foregroundStyle(theme.palette.secondaryText)
                            } else {
                                CollectionSelectionMark(selected: selected.contains(row.id))
                            }
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .disabled(added)
                    .accessibilityAddTraits(selected.contains(row.id) ? [.isSelected] : [])
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .collectionManagementStyle(theme)
            .searchable(text: $query, prompt: WorkPickerRow.searchPrompt)
            .navigationTitle("添加作品").navigationBarTitleDisplayMode(.inline)
            .prepareWorkPickerRows(works: works, query: $query, matches: $matchingRows)
            .onAppear {
                membership.connect { [list] in Set(list.items.compactMap { $0.work?.id }) }
            }
            .onDisappear { membership.disconnect() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加（\(selected.count)）") {
                        do {
                            try CollectionStore.addWorks(works.filter { selected.contains($0.id) }, to: list, context: context)
                            dismiss()
                        } catch { self.error = "未能添加作品，请重试。\n\(error.localizedDescription)" }
                    }.disabled(selected.isEmpty)
                }
            }
        }
    }

}

struct ReviewExclusionList: View {
    private enum Action: String, Identifiable {
        case add = "添加", remove = "移出"
        var id: Self { self }
    }
    let title: String
    let review: String
    @Binding var saved: String
    @Query(filter: #Predicate<Work> { $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Environment(\.appTheme) private var theme
    @State private var rows: [WorkPickerRow]?
    @State private var query = ""
    @State private var action: Action?

    var body: some View {
        let excluded = ReviewExclusions.decode(saved)
        let visible = rows?.filter { excluded.contains($0.id) } ?? []
        List {
            Section {
                if rows == nil && !works.isEmpty { ProgressView() }
                else if visible.isEmpty { Text("还没有排除的作品") }
                ForEach(visible) { row in
                    CollectionWorkLabel(title: row.title, cover: row.cover, actors: row.actors)
                        .frame(minHeight: 44)
                        .swipeActions {
                            Button("移出清单", systemImage: "minus.circle") { remove(row.id) }
                                .tint(theme.palette.accent)
                        }
                        .accessibilityAction(named: Text("移出清单")) { remove(row.id) }
                }
            } footer: {
                Text("清单里的作品会在\(review)中隐藏。")
            }
        }
        .collectionManagementStyle(theme)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .prepareWorkPickerRows(works: works, query: $query, matches: $rows)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { action = .remove } label: { PageActionSymbol(symbol: "minus") }
                    .accessibilityLabel("批量移出作品")
                    .disabled(visible.isEmpty)
                Button { action = .add } label: { PageActionSymbol(symbol: "plus") }
                    .accessibilityLabel("添加作品")
                    .disabled(rows == nil || rows?.allSatisfy { excluded.contains($0.id) } == true)
            }
        }
        .sheet(item: $action) { [rows, excluded, saved = $saved] action in
            let adding = action == .add
            let candidates = (rows ?? []).filter { excluded.contains($0.id) != adding }
            ReviewExclusionSelectionSheet(action: action.rawValue, rows: candidates) { ids in
                let current = ReviewExclusions.decode(saved.wrappedValue)
                saved.wrappedValue = ReviewExclusions.encode(adding ? current.union(ids) : current.subtracting(ids))
            }
        }
    }

    private func remove(_ id: UUID) {
        var excluded = ReviewExclusions.decode(saved)
        excluded.remove(id)
        saved = ReviewExclusions.encode(excluded)
    }
}

private struct ReviewExclusionSelectionSheet: View {
    let action: String
    let rows: [WorkPickerRow]
    let onConfirm: (Set<UUID>) -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: Set<UUID> = []

    var body: some View {
        LibraryNavigationStack {
            List {
                let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
                let matches = rows.filter { needle.isEmpty || $0.matches(needle) }
                if matches.isEmpty { Text("没有匹配的作品") }
                ForEach(matches.movingToFront { selected.contains($0.id) }) { row in
                    Button {
                        if !selected.insert(row.id).inserted { selected.remove(row.id) }
                    } label: {
                        HStack(spacing: 10) {
                            CollectionWorkLabel(title: row.title, cover: row.cover, actors: row.actors)
                            CollectionSelectionMark(selected: selected.contains(row.id))
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selected.contains(row.id) ? .isSelected : [])
                }
            }
            .collectionManagementStyle(theme)
            .searchable(text: $query, prompt: WorkPickerRow.searchPrompt)
            .navigationTitle(action + "作品").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("\(action)（\(selected.count)）") {
                        onConfirm(selected)
                        dismiss()
                    }.disabled(selected.isEmpty)
                }
            }
        }
    }
}

extension View {
    func prepareWorkPickerRows(works: [Work], query: Binding<String>,
                               matches: Binding<[WorkPickerRow]?>, enabled: Bool = true) -> some View {
        modifier(WorkPickerSearch(works: works, query: query, matches: matches, enabled: enabled))
    }
}

private struct WorkPickerSearch: ViewModifier {
    let works: [Work]
    @Binding var query: String
    @Binding var matches: [WorkPickerRow]?
    let enabled: Bool
    @State private var inputs = ObservedPreparation<[WorkPickerInput]>([])
    @State private var loadedInputs: [WorkPickerInput]?
    @State private var rows: [WorkPickerRow] = []

    func body(content: Content) -> some View {
        let request = enabled ? inputs.value : nil
        content
            .onAppear { observeWorks() }
            .onChange(of: works) { observeWorks() }
            .onChange(of: enabled) { observeWorks() }
            .onChange(of: query) { updateMatches() }
            .task(id: request) {
                guard let request, request != loadedInputs, !request.isEmpty || works.isEmpty else { return }
                guard let prepared = try? await WorkPickerRow.prepare(request),
                      !Task.isCancelled, inputs.value == request else { return }
                rows = prepared
                loadedInputs = request
                updateMatches()
            }
            .onDisappear { inputs.disconnect() }
    }

    private func observeWorks() {
        if enabled { inputs.connect { [works] in works.map(WorkPickerInput.init) } }
        else { inputs.disconnect() }
    }

    private func updateMatches() {
        guard loadedInputs != nil else { return }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = needle.isEmpty ? rows : rows.filter { $0.matches(needle) }
    }
}

private nonisolated struct WorkPickerInput: Equatable, Sendable {
    let source: HomeGreetingCatalog.Snapshot
    let title: String
    let characters: String?

    @MainActor init(_ work: Work) {
        source = HomeGreetingCatalog.Snapshot(work)
        title = work.displayTitle
        characters = work.customCharacters
    }
}

nonisolated struct WorkPickerRow: Identifiable, Sendable {
    static let searchPrompt = "搜索作品名、角色名、CV 名、社团名"
    let id: UUID
    let title: String
    let cover: URL?
    let actors: String
    let circle: String
    let statisticsFields: [String: String]
    private let roles: [String]

    fileprivate init(input: WorkPickerInput, source: PickSource) {
        id = input.source.id
        title = input.title
        let overview = source.overview
        cover = overview.cover
        actors = WorkCV.names(overview: overview, customCV: source.customCV,
                              customCVAliases: source.customCVAliases).joined(separator: "、")
        let fields = overview.effectiveFields
        circle = fields["社团"] ?? fields["サークル"] ?? ""
        statisticsFields = [
            "购入价": fields["购入价"],
            DLsiteMetadataDraft.officialPriceField: fields[DLsiteMetadataDraft.officialPriceField],
            "购入时间": fields["购入时间"] ?? fields["购入日期"],
            "发售日": fields["发售日"] ?? fields["发售日期"]
        ].compactMapValues { $0 }
        let roleFields = ["男主角", "男主", "角色姓名", "角色名", "角色"].compactMap { fields[$0] }
        let introduction = input.characters ?? overview.characters
        roles = roleFields + WorkIntroduction.characters(from: introduction).map(\.name)
    }

    func matches(_ needle: String) -> Bool {
        title.localizedStandardContains(needle)
            || actors.localizedStandardContains(needle)
            || circle.localizedStandardContains(needle)
            || roles.contains { $0.localizedStandardContains(needle) }
    }

    @concurrent fileprivate static func prepare(_ inputs: [WorkPickerInput]) async throws -> [Self] {
        let summaries = await HomeGreetingCatalog.shared.load(inputs.map(\.source), includingPeople: false)
        try Task.checkCancellation()
        let sources = Dictionary(uniqueKeysWithValues: summaries.sources.map { ($0.id, $0) })
        return try inputs.compactMap { input in
            try Task.checkCancellation()
            return sources[input.source.id].map { Self(input: input, source: $0) }
        }
    }
}
