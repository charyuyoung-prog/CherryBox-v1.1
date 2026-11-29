import SwiftUI
import SwiftData

/// 选择、排序和新建保留为草稿；已有标签编辑复用标签库，独立保存并同步关联人物。
struct PickTagEditor: View {
    let entry: PickEntry
    let suggestions: [PickTag]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @Environment(\.pickTagLibrary) private var tagLibrary
    @Environment(\.pickTagOrder) private var tagOrder
    @Environment(\.deletedPickTags) private var deletedTags
    @State private var selected: [PickTag]
    @State private var created: [PickTag] = []
    @State private var category: PickTagCategory?
    @State private var search = ""
    @State private var creating = false
    @State private var sorting = false
    @State private var editingTag: PickTag?
    @State private var error: String?

    init(entry: PickEntry, suggestions: [PickTag]) {
        self.entry = entry
        self.suggestions = suggestions
        _selected = State(initialValue: entry.tags)
    }

    private var knownTags: [PickTag] { PickTags.unique(Array(tagLibrary.values) + suggestions + entry.tags + created + PickTags.builtIn).filter { !deletedTags.contains($0.id) } }
    private var available: [PickTag] {
        let ids = Set(selected.map(\.id))
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return PickTagLibraryStore.ordered(knownTags.filter {
            !ids.contains($0.id) && (category == nil || $0.category == category)
                && (query.isEmpty || $0.name.localizedStandardContains(query))
        }, order: tagOrder)
    }

    var body: some View {
        // 分类分组复用本次结果，避免每个分类重新合并、筛选和排序全部候选。
        let availableTags = available
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("已选标签 · \(selected.count)").font(.headline)
                            Spacer()
                            if PickTagCategory.allCases.contains(where: { group in selected.filter { $0.category == group }.count > 1 }) {
                                Button("排序") { sorting = true }.font(.subheadline)
                                    .frame(minHeight: 44).contentShape(Rectangle()).padding(.vertical, -10)
                            }
                        }
                        if selected.isEmpty {
                            Text("从下方选择标签").font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(PickTagCategory.allCases) { group in
                                    let tags = selected.filter { $0.category == group }
                                    if !tags.isEmpty {
                                        tagGroup(categoryTexts.title(group)) {
                                            PickTagLayout {
                                                ForEach(tags) { tag in
                                                    tagChoice(tag, isSelected: true)
                                                        .contextMenu {
                                                            Button("编辑标签", systemImage: "pencil") {
                                                                editingTag = PickTagLibraryStore.resolved(tag, definitions: tagLibrary)
                                                            }
                                                            Button("向前移动", systemImage: "arrow.left") { move(tag, by: -1) }
                                                                .disabled(tags.first?.id == tag.id)
                                                            Button("向后移动", systemImage: "arrow.right") { move(tag, by: 1) }
                                                                .disabled(tags.last?.id == tag.id)
                                                        }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Divider()
                        Text("点 × 移除；长按标签可编辑。")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                        Text("编辑标签会单独保存，并同步所有关联人物；本页保存仅应用当前人物的选择与排序。")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("可选标签").font(.headline)
                            Spacer()
                            Button("新建", systemImage: "plus") { creating = true }
                                .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle()).padding(.vertical, -10)
                        }
                        HStack {
                            Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                            TextField("搜索标签", text: $search)
                        }.padding(12).background(theme.palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                categoryChoice("全部", value: nil)
                                ForEach(PickTagCategory.allCases) { categoryChoice(categoryTexts.title($0), value: $0) }
                            }
                        }.scrollIndicators(.hidden)
                        if availableTags.isEmpty {
                            Text(search.isEmpty ? "没有未选的标签，可点击新建" : "没有匹配的标签")
                                .font(.subheadline).foregroundStyle(theme.palette.secondaryText).padding(.vertical, 8)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(PickTagCategory.allCases) { group in
                                    let tags = availableTags.filter { $0.category == group }
                                    if !tags.isEmpty {
                                        tagGroup(categoryTexts.title(group)) {
                                            PickTagLayout { ForEach(tags) { tagChoice($0, isSelected: false) } }
                                        }
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                    if let error { Text(error).font(.subheadline).foregroundStyle(.red) }
                }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20).frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("标签管理").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try PickProfileStore.saveTags(selected, newlyCreated: created, for: entry, in: context)
                            dismiss()
                        } catch { self.error = "未能保存标签。\n\(error.localizedDescription)" }
                    }
                }
            }
            .sheet(isPresented: $creating) {
                PickTagCreateSheet(knownTags: knownTags) { tag in
                    created.append(tag)
                    selected.append(tag)
                }
            }
            .sheet(item: $editingTag) { original in
                PickTagLibraryEditor(tag: original) { tag in
                    if let index = selected.firstIndex(where: { $0.id == original.id }) {
                        selected[index] = tag
                        selected = PickTags.unique(selected)
                    }
                    created.removeAll { $0.id == original.id }
                }
            }
            .sheet(isPresented: $sorting) { orderSheet }
        }
    }

    private func tagGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(theme.palette.accent)
            content()
        }
    }

    private func categoryChoice(_ title: String, value: PickTagCategory?) -> some View {
        Button { category = value } label: {
            Text(title).font(.caption.weight(category == value ? .semibold : .regular))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(theme.palette.accent.opacity(category == value ? 0.18 : 0.05), in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(category == value ? .isSelected : [])
    }

    private func tagChoice(_ tag: PickTag, isSelected: Bool) -> some View {
        Button {
            if isSelected { selected.removeAll { $0.id == tag.id } }
            else { selected.append(tag) }
        } label: {
            PickTagBadge(tag: tag, symbol: isSelected ? "xmark" : "plus")
                .padding(.vertical, 9).contentShape(Rectangle()).padding(.vertical, -9)
        }.buttonStyle(.plain).accessibilityLabel("\(isSelected ? "移除" : "选择")\(tag.name)")
    }

    private var orderSheet: some View {
        LibraryNavigationStack {
            List {
                ForEach(PickTagCategory.allCases) { group in
                    let tags = selected.filter { $0.category == group }
                    if !tags.isEmpty {
                        Section(categoryTexts.title(group)) {
                            ForEach(tags) { tag in
                                HStack {
                                    PickTagBadge(tag: tag)
                                    Spacer()
                                    Button { move(tag, by: -1) } label: { Image(systemName: "arrow.up").frame(width: 44, height: 44) }
                                        .buttonStyle(.borderless).disabled(tags.first?.id == tag.id).accessibilityLabel("前移\(tag.name)")
                                    Button { move(tag, by: 1) } label: { Image(systemName: "arrow.down").frame(width: 44, height: 44) }
                                        .buttonStyle(.borderless).disabled(tags.last?.id == tag.id).accessibilityLabel("后移\(tag.name)")
                                }.listRowBackground(theme.editorSurface)
                            }.onMove { offsets, destination in
                                var reordered = tags
                                reordered.move(fromOffsets: offsets, toOffset: destination)
                                replaceOrder(reordered, in: group)
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("标签排序").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { sorting = false } } }
        }
    }

    private func replaceOrder(_ tags: [PickTag], in category: PickTagCategory) {
        let indices = selected.indices.filter { selected[$0].category == category }
        guard indices.count == tags.count else { return }
        for (index, tag) in zip(indices, tags) { selected[index] = tag }
    }

    private func move(_ tag: PickTag, by delta: Int) {
        var tags = selected.filter { $0.category == tag.category }
        guard let index = tags.firstIndex(where: { $0.id == tag.id }), tags.indices.contains(index + delta) else { return }
        tags.swapAt(index, index + delta)
        replaceOrder(tags, in: tag.category)
    }

}

/// 新建当前人物的标签草稿；外层保存后才写入。
private struct PickTagCreateSheet: View {
    let knownTags: [PickTag]
    let add: (PickTag) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @State private var name = ""
    @State private var category: PickTagCategory = .identity
    @State private var color: PickTagColor?
    init(knownTags: [PickTag], add: @escaping (PickTag) -> Void) {
        self.knownTags = knownTags
        self.add = add
    }

    private var tag: PickTag { PickTag(category: category, name: name.trimmingCharacters(in: .whitespacesAndNewlines), color: color) }
    private var duplicate: Bool { knownTags.contains { $0.id == tag.id } }
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("标签名称", text: $name).font(.subheadline).padding(.vertical, 8)
                        Picker("分类", selection: $category) {
                            ForEach(PickTagCategory.allCases) { Text(categoryTexts.title($0)).tag($0) }
                        }.pickerStyle(.segmented)
                    }.padding(14)
                        .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("颜色").font(.subheadline.weight(.semibold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                            colorChoice(nil)
                            ForEach(PickTagColor.allCases) { colorChoice($0) }
                        }
                        if !tag.name.isEmpty { PickTagBadge(tag: tag, usesLibraryColor: false) }
                    }.padding(14)
                        .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                    if duplicate { Text("这个标签已存在，请返回标签库选择。") .font(.subheadline).foregroundStyle(theme.palette.secondaryText) }
                }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20).frame(maxWidth: 700).frame(maxWidth: .infinity)
            }.background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("新建标签").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("添加") { add(tag); dismiss() }.disabled(tag.name.isEmpty || duplicate)
                    }
                }
        }
    }
    private func colorChoice(_ value: PickTagColor?) -> some View {
        Button { color = value } label: {
            VStack(spacing: 4) {
                Circle().fill(value?.ink(for: theme) ?? theme.palette.accent).frame(width: 26, height: 26)
                    .overlay { if color == value { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(theme == .day ? .white : .black) } }
                Text(value?.title ?? "主题").font(.caption2)
            }.frame(maxWidth: .infinity, minHeight: 52)
        }.buttonStyle(.plain).accessibilityLabel(value?.title ?? "主题色").accessibilityAddTraits(color == value ? .isSelected : [])
    }
}
