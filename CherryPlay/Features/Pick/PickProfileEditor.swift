import SwiftUI
import SwiftData

/// 编辑只改草稿；取消不写入，保存失败保留输入。
struct PickProfileEditor: View {
    let entry: PickEntry
    let profile: PickProfile?
    let works: [Work]
    @State private var detachedSource: PickEntry?
    @State private var expectedProfile: PickEntriesCache.ProfileState?
    @State private var sourceArchive: Data?
    @State private var sourceReady: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var fieldNameWidth: CGFloat = 88
    @State private var sourceID: UUID?
    @State private var name: String
    @State private var introduction: String
    @State private var fields: [FieldDraft]
    @State private var detailLayout: PickProfileLayout
    @State private var draggedSectionID: String?
    private let sectionDragType = "com.sophie.CherryPlay.person-section-draft-order"
    @State private var portrait: String
    @State private var error: String?
    @State private var saving = false
    @State private var saveTask: Task<Void, Never>?
    @State private var confirmingReset = false
    @State private var showingSources = false
    @State private var restoredSource = false

    private struct FieldDraft: Identifiable {
        let id = UUID()
        var label: String
        var value: String
        var isDefaultOccupation = false
        var field: PickProfileField { PickProfileField(label: label, value: value) }
        var fieldToSave: PickProfileField? {
            if isDefaultOccupation, label == PickProfileField.occupationLabel,
               value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            return field
        }
    }

    private static func drafts(for fields: [PickProfileField], layout: PickProfileLayout) -> [FieldDraft] {
        let defaultOccupation = fields.contains(where: \.isOccupation)
            ? nil : PickProfileField(label: PickProfileField.occupationLabel, value: "")
        let editableFields = fields + [defaultOccupation].compactMap { $0 }
        return layout.displayFields(editableFields).map {
            FieldDraft(label: $0.label, value: $0.value, isDefaultOccupation: $0 == defaultOccupation)
        }
    }
    init(entry: PickEntry, profile: PickProfile?, works: [Work]) {
        self.entry = entry; self.profile = profile; self.works = works
        _expectedProfile = State(initialValue: profile.map(PickEntriesCache.ProfileState.init))
        _sourceArchive = State(initialValue: profile?.archivedEntryData)
        _sourceReady = State(initialValue: !entry.sources.isEmpty || profile?.archivedEntryData == nil)
        let current = entry.applying(profile)
        _sourceID = State(initialValue: entry.sources.contains(where: { $0.id == profile?.sourceWorkID }) ? profile?.sourceWorkID : nil)
        _name = State(initialValue: current.name)
        _introduction = State(initialValue: current.introduction)
        _detailLayout = State(initialValue: current.detailLayout)
        _fields = State(initialValue: Self.drafts(for: current.fields, layout: current.detailLayout))
        _portrait = State(initialValue: profile?.silhouette ?? "")
    }
    private var source: PickEntry { detachedSource ?? entry.usingSource(sourceID) }
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        fields.allSatisfy { !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    settingsGroup("姓名") {
                        TextField("姓名或昵称", text: $name, axis: .vertical).frame(minHeight: 44)
                    }
                    settingsGroup("资料来源") {
                        Button { showingSources.toggle() } label: {
                            HStack(spacing: 12) {
                                Text("资料来源")
                                Spacer(minLength: 8)
                                Text(detachedSource != nil ? "已保存摘录" : (sourceID == nil ? "自动" : "已指定作品"))
                                    .foregroundStyle(theme.palette.secondaryText)
                                Image(systemName: "chevron.down").font(.caption)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(!sourceReady)
                            .popover(isPresented: $showingSources, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                                CompactOptionPopover(rowCount: entry.sources.count + 1, width: 280, minimumHeight: 176) {
                                    CompactOptionRow(title: detachedSource != nil ? "已保存的来源摘录" : "自动 · 优先较晚发售作品", selected: sourceID == nil) {
                                        sourceID = nil; showingSources = false
                                    }
                                    ForEach(entry.sources) { item in
                                        CompactOptionRow(title: works.first { $0.id == item.id }?.displayTitle ?? "来源作品", selected: sourceID == item.id) {
                                            sourceID = item.id; showingSources = false
                                        }
                                    }
                                }
                            }
                            .onChange(of: sourceID) { old, new in updateSource(from: old, to: new) }
                        Text(works.first { $0.id == source.sourceWorkID }?.displayTitle ?? (detachedSource != nil ? "已保存的来源摘录" : "暂无来源资料"))
                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    }
                    Button { confirmingReset = true } label: {
                        WorkEditorSecondaryLabel("恢复当前来源的文字资料", symbol: "arrow.counterclockwise.circle")
                    }.buttonStyle(.plain)
                        .disabled(!sourceReady || entry.sources.isEmpty && detachedSource == nil)
                    settingsGroup("CV 关联") {
                        Text(source.actor.isEmpty ? "未确定" : source.actor).font(.subheadline)
                        Text(detachedSource != nil ? "当前没有关联作品，CV 保留自已保存的来源摘录。" : "读取当前来源作品的角色 CV 对应。在作品 → 更多 → 资料编辑 → 角色 CV 对应中修改；此处只展示关联。")
                            .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    }
                    settingsGroup("人物资料") {
                        HStack(spacing: 8) {
                            Text("字段名").frame(width: fieldNameWidth, alignment: .leading)
                            Text("内容")
                        }.font(.caption).foregroundStyle(theme.palette.secondaryText)
                        ForEach($fields) { field in
                            let id = field.wrappedValue.id
                            HStack(alignment: .top, spacing: 4) {
                                fieldRow(field)
                                orderMenu(label: field.wrappedValue.label.isEmpty ? "资料" : field.wrappedValue.label,
                                          canMoveUp: id != fields.first?.id, canMoveDown: id != fields.last?.id) { offset in
                                    guard let index = fields.firstIndex(where: { $0.id == id }),
                                          fields.indices.contains(index + offset) else { return }
                                    fields.swapAt(index, index + offset)
                                    detailLayout.usesCustomFieldOrder = true
                                }
                            }
                            if id != fields.last?.id { Divider() }
                        }
                    }
                    Button { fields.append(FieldDraft(label: "", value: "")) } label: {
                        WorkEditorSecondaryLabel("添加资料", symbol: "plus.circle")
                    }.buttonStyle(.plain)
                    settingsGroup("人物介绍") {
                        TextField("写下人物介绍或你的记录", text: $introduction, axis: .vertical).lineLimit(6...16)
                    }
                    sectionOrder
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }.disabled(saving).font(.subheadline).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                    .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }.background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("编辑人物资料").navigationBarTitleDisplayMode(.inline)
            .task {
                guard entry.sources.isEmpty, let data = sourceArchive else { sourceReady = true; return }
                let id = entry.id
                let value = await Task.detached(priority: .utility) { DetachedPickArchive.read(data)?.entry(id: id) }.value
                guard !Task.isCancelled else { return }
                detachedSource = value; sourceReady = true
            }
            .interactiveDismissDisabled(saving)
            .onDisappear { saveTask?.cancel() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { saveTask?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard !saving else { return }
                        saving = true; error = nil
                        saveTask = Task {
                            defer { saving = false; saveTask = nil }
                            do {
                                try await PickProfileStore.save(entry: entry, sourceWorkID: sourceID, name: name,
                                    fields: fields.compactMap(\.fieldToSave), introduction: introduction,
                                    silhouette: portrait.isEmpty ? nil : portrait, resetToSource: restoredSource,
                                    detailLayout: detailLayout, expected: expectedProfile, in: context)
                                dismiss()
                            } catch is CancellationError { }
                            catch { self.error = "未能保存，请重试。\n\(error.localizedDescription)" }
                        }
                    }.disabled(saving || !valid || !sourceReady)
                }
            }
            .confirmationDialog("用当前来源替换草稿中的文字？", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("恢复来源文字", role: .destructive) {
                    name = source.name; introduction = source.introduction
                    detailLayout.usesCustomFieldOrder = false
                    fields = Self.drafts(for: source.fields, layout: detailLayout)
                    restoredSource = true
                }
            }
        }
    }

    private var sectionOrder: some View {
        let sections = detailLayout.sections
        let allowedIDs = Set(sections.map(\.rawValue))
        return settingsGroup("介绍页顺序") {
            ForEach(sections, id: \.self) { section in
                HStack {
                    Text(section.title)
                    Spacer()
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 16)).foregroundStyle(theme.palette.secondaryText)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .onDrag {
                            draggedSectionID = section.rawValue
                            return NSItemProvider(item: section.rawValue as NSString, typeIdentifier: sectionDragType)
                        }.accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .onDrop(of: [sectionDragType], delegate: DraftOrderDrop(
                    draggedID: $draggedSectionID, targetID: section.rawValue, allowedIDs: allowedIDs
                ) { source in
                    if let dragged = PickProfileLayout.Section(rawValue: source) { moveSection(dragged, to: section) }
                })
                .accessibilityElement(children: .combine)
                .accessibilityActions {
                    if section != sections.first {
                        Button("上移") { moveAdjacentSection(section, by: -1) }
                    }
                    if section != sections.last {
                        Button("下移") { moveAdjacentSection(section, by: 1) }
                    }
                }
                if section != sections.last { Divider() }
            }
        }
    }

    private func moveSection(_ source: PickProfileLayout.Section, to target: PickProfileLayout.Section) {
        guard !saving, let from = detailLayout.sections.firstIndex(of: source),
              let to = detailLayout.sections.firstIndex(of: target), from != to else { return }
        withAnimation {
            detailLayout.sections.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
        }
    }

    private func moveAdjacentSection(_ section: PickProfileLayout.Section, by offset: Int) {
        let sections = detailLayout.sections
        guard let index = sections.firstIndex(of: section), sections.indices.contains(index + offset) else { return }
        moveSection(section, to: sections[index + offset])
    }

    @ViewBuilder private func fieldRow(_ field: Binding<FieldDraft>) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                TextField("字段名", text: field.label).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                HStack(spacing: 8) {
                    TextField("内容", text: field.value, axis: .vertical).frame(minHeight: 44)
                    deleteField(field.wrappedValue)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                TextField("字段名", text: field.label).font(.subheadline.weight(.semibold))
                    .frame(width: fieldNameWidth, alignment: .leading).frame(minHeight: 44)
                    .accessibilityLabel("资料名称")
                TextField("内容", text: field.value, axis: .vertical).frame(minHeight: 44)
                    .accessibilityLabel("\(field.wrappedValue.label)的内容")
                deleteField(field.wrappedValue)
            }
        }
    }
    private func orderMenu(label: String, canMoveUp: Bool, canMoveDown: Bool, move: @escaping (Int) -> Void) -> some View {
        Menu {
            Button("上移", systemImage: "arrow.up") { move(-1) }.disabled(!canMoveUp)
            Button("下移", systemImage: "arrow.down") { move(1) }.disabled(!canMoveDown)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(theme.palette.accent)
        .accessibilityLabel("调整\(label)顺序")
        .disabled(!canMoveUp && !canMoveDown)
    }

    private func deleteField(_ field: FieldDraft) -> some View {
        Button(role: .destructive) { fields.removeAll { $0.id == field.id } } label: {
            Image(systemName: "trash").font(.subheadline).frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel("删除\(field.label.isEmpty ? "这项资料" : field.label)")
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 12) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func updateSource(from old: UUID?, to new: UUID?) {
        let previous = detachedSource ?? entry.usingSource(old), next = detachedSource ?? entry.usingSource(new)
        if name == previous.name && (profile?.customName == nil || restoredSource) { name = next.name }
        if introduction == previous.introduction && (profile?.customIntroduction == nil || restoredSource) { introduction = next.introduction }
        if !detailLayout.usesCustomFieldOrder && fields.compactMap(\.fieldToSave) == detailLayout.displayFields(previous.fields) && (profile?.customFields == nil || restoredSource) {
            fields = Self.drafts(for: next.fields, layout: detailLayout)
        }
    }
}
