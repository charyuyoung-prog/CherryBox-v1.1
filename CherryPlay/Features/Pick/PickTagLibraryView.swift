import SwiftUI
import SwiftData

/// 标签本身与关联人物统一管理，不改变角色列表筛选。
struct PickTagLibraryView: View {
    let entries: [PickEntry]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @Query private var records: [PickTagLibraryRecord]
    @Query private var profiles: [PickProfile]
    @Environment(\.modelContext) private var context
    @State private var category: PickTagCategory = .identity
    @State private var query = ""
    @State private var editingTag: PickTag?
    @State private var creating = false
    @State private var sorting = false
    @State private var editingCategory = false
    @State private var memberTag: PickTag?
    @State private var deletingTag: PickTag?
    @State private var confirmsDelete = false
    @State private var error: String?
    private var surface: Color { theme.editorSurface }
    private struct PreparedTags: Equatable {
        var entries: [PickEntry] = []
        var options: [PickTag] = []
        var counts: [String: Int] = [:]
    }
    @State private var prepared = ObservedPreparation(PreparedTags())
    private struct Input: Equatable {
        let entries: [PickEntry]
        let profiles: [PersistentIdentifier]
        let records: [PersistentIdentifier]
    }
    var body: some View {
        let currentEntries = prepared.value.entries
        let categoryTags = prepared.value.options.filter { $0.category == category }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = categoryTags.filter { needle.isEmpty || $0.name.localizedStandardContains(needle) }
        let counts = prepared.value.counts
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("编辑标签名称、分类与颜色，或直接管理关联人物。")
                        .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    Picker("标签分类", selection: $category) {
                        ForEach(PickTagCategory.allCases) { Text(categoryTexts.title($0)).tag($0) }
                    }.pickerStyle(.segmented)
                        .onChange(of: category) { query = "" }
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                        TextField("搜索标签", text: $query, prompt: Text(categoryTexts.description(category)))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }.accessibilityLabel("清除搜索")
                        }
                    }.font(.subheadline).padding(.horizontal, 14).frame(minHeight: 44)
                        .background(surface, in: RoundedRectangle(cornerRadius: 12))
                    HStack {
                        Text("\(categoryTexts.title(category)) · \(categoryTags.count) 个标签").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("编辑分类", systemImage: "pencil") { editingCategory = true }
                            .font(.subheadline).buttonStyle(.bordered).clipShape(Capsule())
                        Button("排序", systemImage: "arrow.up.arrow.down") { sorting = true }
                            .font(.subheadline).frame(minHeight: 44).disabled(categoryTags.count < 2)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(results) { tag in
                            HStack(spacing: 12) {
                                Button { editingTag = tag } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        PickTagBadge(tag: tag)
                                        Text("关联 \(counts[tag.id, default: 0]) 位人物")
                                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                }.accessibilityLabel("编辑标签\(tag.name)")
                                Button { memberTag = tag } label: {
                                    Text("管理人物").font(.footnote).frame(minWidth: 44, minHeight: 44)
                                        .foregroundStyle(theme.palette.accent)
                                }.accessibilityLabel("管理\(tag.name)的关联人物")
                                Button(role: .destructive) { deletingTag = tag; confirmsDelete = true } label: {
                                    Image(systemName: "trash").frame(width: 44, height: 44)
                                }.accessibilityLabel("删除标签\(tag.name)")
                            }.padding(.horizontal, 14).padding(.vertical, 8)
                            if tag.id != results.last?.id { Divider().padding(.horizontal, 14) }
                        }
                        if results.isEmpty {
                            Text("没有匹配的标签").font(.subheadline)
                                .foregroundStyle(theme.palette.secondaryText).padding(14)
                        }
                    }.background(surface, in: RoundedRectangle(cornerRadius: 16))
                }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                    .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent).buttonStyle(.plain)
            .prepareObserved(prepared, input: Input(entries: entries, profiles: profiles.map(\.persistentModelID), records: records.map(\.persistentModelID))) {
                [entries, profiles, records] in
                let tags = Dictionary(profiles.map { ($0.catalogID, PickTags.read($0.customTags)) }, uniquingKeysWith: { first, _ in first })
                let current = entries.map { original in
                    var entry = original
                    if let tags = tags[entry.id] { entry.tags = tags }
                    return entry
                }
                let options = PickTagLibraryStore.options(entries: current, data: records.first?.definitions,
                    deletedData: records.first?.deletedTagIDs, orderData: records.first?.tagOrder)
                let counts = current.reduce(into: [String: Int]()) { counts, entry in
                    for tag in entry.tags { counts[tag.id, default: 0] += 1 }
                }
                return PreparedTags(entries: current, options: options, counts: counts)
            }
            .navigationTitle("管理标签库").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("新增标签", systemImage: "plus") { creating = true }
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .sheet(isPresented: $editingCategory) { PickTagCategoryEditor(category: category, texts: categoryTexts) }
            .sheet(item: $editingTag) { tag in PickTagLibraryEditor(tag: tag) }
            .sheet(isPresented: $sorting) { PickTagLibraryOrderEditor(category: category, tags: categoryTags) }
            .sheet(isPresented: $creating) { PickTagLibraryEditor(category: category) }
            .sheet(item: $memberTag) { tag in PickTagMembershipEditor(tag: tag, entries: currentEntries) }
            .confirmationDialog("删除标签", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("删除标签", role: .destructive) {
                    guard let tag = deletingTag else { return }
                    do { try PickTagLibraryStore.deleteTag(tag, in: context); deletingTag = nil }
                    catch { self.error = "未能删除标签。\n\(error.localizedDescription)" }
                }
                Button("取消", role: .cancel) { deletingTag = nil }
            } message: {
                Text("“\(deletingTag?.name ?? "")”将从标签库和关联人物中移除，人物及其他资料保留。")
            }
            .alert("标签库提示", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
}

/// 进入时拍下整个分类的顺序；搜索不缩小排序范围，取消不写入。
private struct PickTagLibraryOrderEditor: View {
    let category: PickTagCategory
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @State private var tags: [PickTag]
    @State private var error: String?
    init(category: PickTagCategory, tags: [PickTag]) {
        self.category = category
        _tags = State(initialValue: tags)
    }
    var body: some View {
        LibraryNavigationStack {
            List {
                Section {
                    ForEach(tags) { tag in
                        HStack {
                            PickTagBadge(tag: tag)
                            Spacer()
                            Button { move(tag, by: -1) } label: { Image(systemName: "arrow.up").frame(width: 44, height: 44) }
                                .buttonStyle(.borderless).disabled(tags.first?.id == tag.id).accessibilityLabel("前移\(tag.name)")
                            Button { move(tag, by: 1) } label: { Image(systemName: "arrow.down").frame(width: 44, height: 44) }
                                .buttonStyle(.borderless).disabled(tags.last?.id == tag.id).accessibilityLabel("后移\(tag.name)")
                        }.listRowBackground(theme.editorSurface)
                    }.onMove { tags.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("调整整个\(categoryTexts.title(category))分类的候选顺序，不改变人物已选标签的排列。")
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("\(categoryTexts.title(category))标签排序").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do { try PickTagLibraryStore.saveOrder(tags.map(\.id), category: category, in: context); dismiss() }
                        catch { self.error = "未能保存顺序，请重新打开排序页。\n\(error.localizedDescription)" }
                    }
                }
            }
        }
    }
    private func move(_ tag: PickTag, by delta: Int) {
        guard let index = tags.firstIndex(where: { $0.id == tag.id }), tags.indices.contains(index + delta) else { return }
        tags.swapAt(index, index + delta)
    }
}

struct PickTagLibraryEditor: View {
    let tag: PickTag?
    let onSaved: (PickTag) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @State private var name: String
    @State private var category: PickTagCategory
    @State private var color: PickTagColor?
    @State private var error: String?

    init(tag: PickTag? = nil, category: PickTagCategory = .identity, onSaved: @escaping (PickTag) -> Void = { _ in }) {
        self.tag = tag
        self.onSaved = onSaved
        _name = State(initialValue: tag?.name ?? "")
        _category = State(initialValue: tag?.category ?? category)
        _color = State(initialValue: tag?.color)
    }
    private var preview: PickTag {
        PickTag(category: category, name: name.trimmingCharacters(in: .whitespacesAndNewlines), color: color)
    }
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("标签名称", text: $name).font(.subheadline).frame(minHeight: 44)
                        Picker("分类", selection: $category) {
                            ForEach(PickTagCategory.allCases) { Text(categoryTexts.title($0)).tag($0) }
                        }.pickerStyle(.segmented)
                    }.padding(14).background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                    if !preview.name.isEmpty { PickTagBadge(tag: preview, usesLibraryColor: false) }
                    Text("保存后，所有关联人物的标签名称、分类和颜色一起更新。此修改立即保存，不随人物标签选择页的取消撤销。")
                        .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    VStack(spacing: 0) {
                        colorRow(nil)
                        ForEach(PickTagColor.allCases) { value in
                            Divider().padding(.horizontal, 14)
                            colorRow(value)
                        }
                    }.background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                    .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent).buttonStyle(.plain)
            .navigationTitle(tag == nil ? "新增标签" : "编辑标签").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try PickTagLibraryStore.saveTag(preview, replacing: tag, in: context)
                            onSaved(preview)
                            dismiss()
                        }
                        catch { self.error = "未能保存标签，请重试。\n\(error.localizedDescription)" }
                    }.disabled(preview.name.isEmpty)
                }
            }
        }
    }
    private func colorRow(_ value: PickTagColor?) -> some View {
        Button { color = value } label: {
            HStack(spacing: 12) {
                Circle().fill(value?.ink(for: theme) ?? theme.palette.accent).frame(width: 20, height: 20)
                Text(value?.title ?? "跟随主题").font(.subheadline)
                Spacer()
                if color == value { Image(systemName: "checkmark").foregroundStyle(theme.palette.accent) }
            }.frame(minHeight: 44).padding(.horizontal, 14).padding(.vertical, 4).contentShape(Rectangle())
        }.accessibilityAddTraits(color == value ? .isSelected : [])
    }
}

private struct PickTagLibraryKey: EnvironmentKey {
    static let defaultValue: [String: PickTag] = [:]
}
private struct PickTagOrderKey: EnvironmentKey {
    static let defaultValue: [String: [String]] = [:]
}
private struct DeletedPickTagsKey: EnvironmentKey {
    static let defaultValue: Set<String> = []
}
extension EnvironmentValues {
    var pickTagOrder: [String: [String]] {
        get { self[PickTagOrderKey.self] }
        set { self[PickTagOrderKey.self] = newValue }
    }
    var deletedPickTags: Set<String> {
        get { self[DeletedPickTagsKey.self] }
        set { self[DeletedPickTagsKey.self] = newValue }
    }
    var pickTagLibrary: [String: PickTag] {
        get { self[PickTagLibraryKey.self] }
        set { self[PickTagLibraryKey.self] = newValue }
    }
}

private struct PickTagCategoryTextsKey: EnvironmentKey {
    static let defaultValue = PickTagCategoryTexts()
}
extension EnvironmentValues {
    var pickTagCategoryTexts: PickTagCategoryTexts {
        get { self[PickTagCategoryTextsKey.self] }
        set { self[PickTagCategoryTextsKey.self] = newValue }
    }
}

struct PickTagCategoryEditor: View {
    let category: PickTagCategory
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var title: String
    @State private var description: String
    @State private var error: String?
    init(category: PickTagCategory, texts: PickTagCategoryTexts) {
        self.category = category
        _title = State(initialValue: texts.title(category))
        _description = State(initialValue: texts.description(category))
    }
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("标题").font(.subheadline.weight(.semibold))
                        TextField("分类标题", text: $title).font(.subheadline).frame(minHeight: 44)
                        Divider()
                        Text("描述").font(.subheadline.weight(.semibold))
                        TextField("分类描述", text: $description, axis: .vertical)
                            .font(.subheadline).lineLimit(2...5).frame(minHeight: 44)
                    }.padding(14).background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                    Button("恢复默认", systemImage: "arrow.counterclockwise") {
                        title = category.title
                        description = category.searchPrompt
                    }.buttonStyle(.bordered).clipShape(Capsule())
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                    .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("编辑分类").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        do {
                            try PickTagLibraryStore.saveCategory(category, title: title, description: description, in: context)
                            dismiss()
                        } catch { self.error = "未能保存分类。\n\(error.localizedDescription)" }
                    } label: { PageActionSymbol(symbol: "checkmark") }
                    .accessibilityLabel("保存").disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
