import SwiftUI
import SwiftData

/// 从作品管理角色关联；每次操作单独保存，取消新建不产生名片。
struct WorkCharacterManager: View {
    let work: Work
    let overview: WorkOverview
    var onCreated: (PickEntry) -> Void = { _ in }
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var sources: [PickSource] = []
    @State private var automaticEntries: [PickEntry] = []
    @State private var query = ""
    @State private var filter: RoleFilter = .all
    @State private var titles: [UUID: String] = [:]
    @State private var searchableWorks: [UUID: [String]] = [:]
    @State private var created: PickEntry?
    private enum RoleFilter: String, CaseIterable {
        case all = "全部", matched = "有匹配作品", unmatched = "无匹配作品"
    }
    private struct Candidate: Identifiable, Equatable {
        let entry: PickEntry
        let workTitles: [String]
        let searchFields: [String]
        let actors: String
        var id: String { entry.id }
    }
    @State private var loading = true
    @State private var failures = 0
    @State private var creating = false
    @State private var choosingExisting = false
    @State private var error: String?
    @State private var saving = false
    @State private var saveTask: Task<Void, Never>?
    @State private var editsRoleCV = false
    @State private var focusRoleID: String?
    private struct PreparedRoleIndex: Equatable {
        var linked: [PickEntry] = []
        var candidates: [Candidate] = []
    }
    @State private var preparedIndex = ObservedPreparation(PreparedRoleIndex())
    private struct PreparationInput: Equatable {
        let automatic: [PickEntry]
        let sources: [PickEntriesCache.SourceState]
        let profiles: [PersistentIdentifier]
        let titles: [UUID: String]
        let searchableWorks: [UUID: [String]]
    }

    /// 一次页面更新只合并一次来源，关联集合不在每个角色的筛选闭包中重建。
    static func roleIndex(sources: [PickSource], profiles: [PickProfile], workID: UUID, preparedAutomatic: [PickEntry]? = nil) -> (entries: [PickEntry], linkedIDs: Set<String>) {
        let automatic = preparedAutomatic ?? PickCatalog.build(sources)
        let entries = PickProfileStore.entries(automatic: automatic, sources: sources, profiles: profiles, forManagement: true)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let linkedIDs = Set(PickProfileStore.entries(automatic: automatic, sources: sources, profiles: profiles)
            .filter { $0.workIDs.contains(workID) }.map(\.id))
        return (entries, linkedIDs)
    }
    private struct CatalogRequest: Equatable {
        let snapshots: [HomeGreetingCatalog.Snapshot]
        let titles: [String]
    }
    private var signature: CatalogRequest {
        CatalogRequest(snapshots: HomeGreetingCatalog.Snapshot.unique(works),
                       titles: works.flatMap { [$0.customTitle, $0.officialTitle] })
    }

    var body: some View {
        let index = preparedIndex.value
        return LibraryNavigationStack {
            Form {
                Group {
                if loading {
                    Section { ProgressView("正在读取角色…") }
                } else {
                    Section("当前作品角色 · \(index.linked.count) 位") {
                        let linked = index.linked
                        if linked.isEmpty { Text("尚未关联角色").foregroundStyle(theme.palette.secondaryText) }
                        ForEach(linked) { entry in row(entry, linked: true) }
                    }.listRowBackground(theme.editorSurface)
                    Section {
                        Button("新建角色并关联本作", systemImage: "person.crop.rectangle.badge.plus") { creating = true }
                            .frame(minHeight: 44)
                        Button("关联已有角色", systemImage: "person.crop.rectangle.stack") {
                            query = ""; filter = .all; choosingExisting = true
                        }.frame(minHeight: 44)
                    } footer: {
                        Text("角色关联后可设置本作 CV。移除关联不会删除角色名片。关联操作立即生效。")
                    }.listRowBackground(theme.editorSurface)
                    if failures > 0 {
                        Section { Text("\(failures) 部作品资料暂时无法读取，角色列表可能不完整。")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText) }
                    }
                }
                }.disabled(saving)
            }
            .font(.subheadline).textCase(nil).listSectionSpacing(16)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .tint(theme.palette.accent).foregroundStyle(theme.palette.primaryText)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text("管理角色").font(.headline).foregroundStyle(theme.palette.primaryText) }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { saveTask?.cancel(); dismiss() } }
            }
            .prepareObserved(preparedIndex, input: PreparationInput(automatic: automaticEntries,
                sources: sources.map { PickEntriesCache.SourceState($0) }, profiles: profiles.map(\.persistentModelID), titles: titles, searchableWorks: searchableWorks)) {
                [sources, profiles, workID = work.id, automaticEntries, titles, searchableWorks] in
                Self.prepareIndex(sources: sources, profiles: profiles, workID: workID, automatic: automaticEntries,
                                  titles: titles, searchableWorks: searchableWorks)
            }
            .onDisappear { saveTask?.cancel() }
            .task(id: signature) { await load() }
            .sheet(isPresented: $choosingExisting) { existingRolePicker }
            .sheet(isPresented: $creating, onDismiss: {
                if let created { onCreated(created); dismiss() }
            }) {
                PickProfileCreateSheet(requiredWork: work) { created = $0 }
            }
            .sheet(isPresented: $editsRoleCV) { WorkRoleCVEditor(work: work, overview: overview, focusRoleID: focusRoleID) }
            .alert("未能保存关联", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private static func prepareIndex(sources: [PickSource], profiles: [PickProfile], workID: UUID, automatic: [PickEntry],
                                     titles: [UUID: String], searchableWorks: [UUID: [String]]) -> PreparedRoleIndex {
        let index = roleIndex(sources: sources, profiles: profiles, workID: workID, preparedAutomatic: automatic)
        let linked = index.entries.filter { index.linkedIDs.contains($0.id) }
        let candidates = index.entries.filter { !index.linkedIDs.contains($0.id) }.map { entry in
            let actors = entry.creditedActors
            let workTitles = entry.workIDs.compactMap { titles[$0] }
            var searchFields = [entry.name, entry.circle]
            searchFields.append(contentsOf: entry.sources.map(\.name))
            searchFields.append(contentsOf: actors)
            searchFields.append(contentsOf: workTitles)
            for workID in entry.workIDs {
                searchFields.append(contentsOf: searchableWorks[workID] ?? [])
            }
            return Candidate(entry: entry, workTitles: workTitles, searchFields: searchFields, actors: actors.joined(separator: "、"))
        }
        return PreparedRoleIndex(linked: linked, candidates: candidates)
    }

    private func row(_ entry: PickEntry, linked: Bool, candidate: Candidate? = nil) -> some View {
        HStack(spacing: 12) {
            PickPortrait(cover: entry.cover, silhouette: entry.silhouette, photo: entry.photo,
                         photoURL: entry.photoURL, builtinAdjustment: entry.builtinAdjustment)
                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.name).font(.subheadline.weight(.medium)).foregroundStyle(theme.palette.primaryText)
                if let candidate {
                    Text(candidate.workTitles.isEmpty ? "无匹配作品" : "匹配作品 · " + candidate.workTitles.joined(separator: "、"))
                        .lineLimit(2)
                }
                let actor = linked ? (entry.actor(in: work.id) ?? "") : (candidate?.actors ?? "")
                Text(actor.isEmpty ? (linked ? "本作 CV 未确定" : "CV 未确定") : (linked ? "本作 CV · " : "CV · ") + actor)
            }.font(.caption).foregroundStyle(theme.palette.secondaryText)
            Spacer(minLength: 8)
            if linked {
                Button("设置 CV") { focusRoleID = entry.id; editsRoleCV = true }
                    .font(.caption).frame(minWidth: 44, minHeight: 44).buttonStyle(.borderless)
                    .accessibilityLabel("设置本作品 CV 对应：\(entry.name)")
            }
            Button {
                guard !saving else { return }
                saving = true; error = nil
                saveTask = Task {
                    defer { saving = false; saveTask = nil }
                    do {
                        try await PickProfileStore.setLinked(!linked, work: work, entry: entry, in: context)
                        if !linked { choosingExisting = false }
                    } catch is CancellationError { }
                    catch { self.error = error.localizedDescription }
                }
            } label: {
                Image(systemName: linked ? "minus.circle" : "plus.circle")
                    .frame(width: 44, height: 44)
            }.buttonStyle(.borderless).disabled(saving)
                .accessibilityLabel("\(linked ? "移除关联" : "关联角色")：\(entry.name)")
        }.listRowBackground(theme.editorSurface)
    }

    private var existingRolePicker: some View {
        let index = preparedIndex.value
        return LibraryNavigationStack {
            Form {
                Section {
                    Picker("快速筛选", selection: $filter) {
                        ForEach(RoleFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Section("已有角色") {
                    let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    let available = index.candidates.filter { candidate in
                        let matched = !candidate.workTitles.isEmpty
                        guard filter == .all || (filter == .matched) == matched else { return false }
                        return search.isEmpty || candidate.searchFields.contains { $0.localizedStandardContains(search) }
                    }
                    if available.isEmpty { Text("没有符合条件的角色").foregroundStyle(theme.palette.secondaryText) }
                    ForEach(available) { row($0.entry, linked: false, candidate: $0) }
                }.listRowBackground(theme.editorSurface)
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .font(.subheadline).textCase(nil).listSectionSpacing(16)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .tint(theme.palette.accent).foregroundStyle(theme.palette.primaryText)
            .navigationTitle("关联已有角色").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "作品名、角色名、CV 名、社团名")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { saveTask?.cancel(); choosingExisting = false }
                }
            }
        }
    }

    private func load() async {
        loading = true
        let result = await HomeGreetingCatalog.shared.load(signature.snapshots, includingInformation: true)
        guard !Task.isCancelled else { return }
        titles = Dictionary(works.map { work in
            let title = work.displayTitle
            return (work.id, title.isEmpty ? "未命名作品" : title)
        }, uniquingKeysWith: { first, _ in first })
        searchableWorks = result.information.mapValues { info in
            [info.actors, info.circle]
        }
        sources = result.sources; automaticEntries = result.automatic; failures = result.unreadableSources; loading = false
    }
}
