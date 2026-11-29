import SwiftUI
import SwiftData

/// 先选择目标并核对，再一次保存；不按同名或 CV 自动归并。
struct PickMergeSheet: View {
    let source: PickEntry
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var preparedPeople = PreparedPeople()
    @State private var sources: [PickSource] = []
    @State private var automaticEntries: [PickEntry] = []
    @State private var loading = true
    @State private var failed = 0
    @State private var query = ""
    @State private var targetID: String?
    @State private var error: String?
    @State private var confirming = false

    private var entries: [PickEntry] {
        preparedPeople.entries
    }
    private var candidates: [PickEntry] {
        entries.filter { $0.id != source.id &&
            (query.isEmpty || $0.name.localizedStandardContains(query) || $0.creditedActors.joined().localizedStandardContains(query)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var target: PickEntry? { entries.first { $0.id == targetID } }
    private var currentSource: PickEntry? { entries.first { $0.id == source.id } }

    var body: some View {
        LibraryNavigationStack {
            List {
                Section {
                    Text("将「\(source.name)」归并到选择的名片。")
                    Text("作品、收藏和标签合并。目标保留自己的姓名、介绍和照片；原名片资料保留在归并记录里。")
                        .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                }.listRowBackground(theme.editorSurface)
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                        TextField("搜索角色名或 CV", text: $query)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }.buttonStyle(.plain).accessibilityLabel("清除搜索")
                        }
                    }.frame(minHeight: 44)
                }.listRowBackground(theme.editorSurface)
                Section("选择保留的名片") {
                    if loading { ProgressView("正在读取人物…") }
                    ForEach(candidates) { entry in
                        Button { targetID = entry.id } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.name).font(.subheadline.weight(.medium))
                                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    Text((entry.creditedActors.isEmpty ? "CV 未确定" : "CV · " + entry.creditedActors.joined(separator: "、")) + " · \(entry.workIDs.count) 部作品")
                                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: targetID == entry.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(targetID == entry.id ? theme.palette.accent : theme.palette.secondaryText)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityValue(targetID == entry.id ? "已选" : "未选")
                            .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                    }
                    if !loading && candidates.isEmpty { Text("没有可选择的名片").foregroundStyle(theme.palette.secondaryText) }
                }.listRowBackground(theme.editorSurface)
                if let target {
                    Section("核对归并") {
                        LabeledContent("保留名片", value: target.name)
                        LabeledContent("归并后作品", value: "\(Set(target.workIDs + source.workIDs).count) 部")
                        if !Set(target.workIDs).isDisjoint(with: source.workIDs) {
                            Text("两张名片包含相同作品，请先核对角色对应。")
                                .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                        }
                    }.listRowBackground(theme.editorSurface)
                }
                if failed > 0 { Section { Text("\(failed) 部作品资料无法读取，请先处理后再归并。") } }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .listStyle(.insetGrouped).listSectionSpacing(16).textCase(nil).font(.subheadline)
            .contentMargins(.top, 12, for: .scrollContent)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("归并到已有名片").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("归并") { confirming = true }
                        .disabled(loading || failed > 0 || target == nil || currentSource == nil ||
                            !Set(target?.workIDs ?? []).isDisjoint(with: source.workIDs))
                }
            }
            .confirmationDialog("保留「\(target?.name ?? "")」并归并当前人物？", isPresented: $confirming, titleVisibility: .visible) {
                Button("确认归并") {
                    do {
                        guard let currentSource, let target else { throw PickMergeError.unavailable }
                        try PickMergeStore.merge(currentSource, into: target, in: context)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
            }
            .preparePeople(preparedPeople, automatic: automaticEntries, sources: sources, profiles: profiles)
            .task {
                let result = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(works))
                guard !Task.isCancelled else { return }
                sources = result.sources; automaticEntries = result.automatic; failed = result.unreadableSources; loading = false
            }
        }
    }
}

/// 原人物的用户整理记录只读保留，便于归并后核对冲突内容。
struct PickMergeRecordsView: View {
    let targetID: String
    @Query private var profiles: [PickProfile]
    @Environment(\.appTheme) private var theme
    private struct PreparedRecord: Identifiable, Equatable {
        let person: PickEntry
        let originalName: String?
        var id: String { person.id }
    }
    @State private var preparedRecords = ObservedPreparation([PreparedRecord]())
    init(targetID: String) {
        self.targetID = targetID
        _profiles = Query(filter: #Predicate<PickProfile> { $0.mergedIntoCatalogID == targetID })
    }
    var body: some View {
        List {
            ForEach(preparedRecords.value) { record in
                let profile = record.person
                Section(profile.name) {
                    if let name = record.originalName { LabeledContent("原姓名", value: name) }
                    LabeledContent("原最爱", value: profile.isFavorite ? "是" : "否")
                    if !profile.actor.isEmpty { LabeledContent("旧 CV 记录", value: profile.actor) }
                    PickPortrait(cover: nil, silhouette: profile.silhouette, photo: profile.photo,
                                photoURL: profile.photoURL, builtinAdjustment: profile.builtinAdjustment)
                        .frame(width: 140, height: 170).clipShape(RoundedRectangle(cornerRadius: 12))
                    let tags = profile.tags
                    if !tags.isEmpty { PickTagLayout { ForEach(tags) { PickTagBadge(tag: $0) } } }
                    if !profile.fields.isEmpty {
                        let fields = profile.fields
                        ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                            LabeledContent(field.label, value: field.value)
                        }
                    }
                    if !profile.introduction.isEmpty { Text(profile.introduction).textSelection(.enabled) }
                }
            }
        }.scrollContentBackground(.hidden).background { AppAtmosphere() }
            .prepareObserved(preparedRecords, input: profiles.map(\.persistentModelID)) { [profiles] in
                profiles.sorted { $0.catalogID < $1.catalogID }.map { profile in
                    PreparedRecord(person: PickEntry(id: profile.catalogID, name: profile.customName ?? profile.automaticIdentityName ?? "原人物",
                              actor: profile.customActor ?? "", circle: "", workIDs: []).applying(profile), originalName: profile.customName)
                }
            }
            .foregroundStyle(theme.palette.primaryText).navigationTitle("归并记录").navigationBarTitleDisplayMode(.inline)
    }
}
