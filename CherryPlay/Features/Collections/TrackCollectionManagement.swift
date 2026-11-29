import SwiftUI
import SwiftData

struct TrackCollectionEditor: View {
    let list: TrackCollection
    let covers: [UUID: URL]
    @State private var name: String
    @State private var detail: String
    @State private var selectedCover: UUID?
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(list: TrackCollection, covers: [UUID: URL]) {
        self.list = list; self.covers = covers
        _name = State(initialValue: list.name); _detail = State(initialValue: list.detail)
        _selectedCover = State(initialValue: list.coverWorkID)
    }
    private var works: [Work] {
        var seen = Set<UUID>()
        return list.visibleItems.compactMap { $0.track?.work }.filter { seen.insert($0.id).inserted }
    }
    var body: some View {
        LibraryNavigationStack {
            List {
                Section("名称与描述") {
                    TextField("播放列表名称", text: $name, axis: .vertical)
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
                                CollectionWorkLabel(title: work.displayTitle, cover: covers[work.id])
                                CollectionSelectionMark(selected: selectedCover == work.id)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityAddTraits(selectedCover == work.id ? [.isSelected] : [])
                    }
                    if works.isEmpty { Text("添加成员后可选择来源封面。").font(.caption) }
                } header: { Text("封面") } footer: { Text("名称、描述和封面统一在保存后生效，取消不更改。") }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            .collectionManagementStyle(theme)
            .navigationTitle("编辑播放列表").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try CollectionStore.editTrackCollection(list, name: name, detail: detail, coverWorkID: selectedCover, context: context)
                            dismiss()
                        } catch { self.error = "未能保存。\n\(error.localizedDescription)" }
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct TrackCollectionMembersEditor: View {
    let list: TrackCollection
    let onSaved: () -> Void
    private let expectedIDs: Set<UUID>
    let covers: [UUID: URL]
    private var visibleEntries: [TrackCollectionItem] {
        return entries.filter { $0.track.map { WorkVisibility.allows($0) } ?? false }
    }
    @State private var entries: [TrackCollectionItem]
    @State private var selected: Set<UUID> = []
    @State private var confirmsRemove = false
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(list: TrackCollection, covers: [UUID: URL], onSaved: @escaping () -> Void = {}) {
        self.list = list; self.covers = covers; self.onSaved = onSaved
        expectedIDs = Set(list.items.map(\.id))
        _entries = State(initialValue: list.orderedItems)
    }
    var body: some View {
        LibraryNavigationStack {
            List {
                ForEach(visibleEntries) { item in
                    if let track = item.track {
                        Button {
                            if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
                        } label: {
                            HStack(spacing: 10) {
                                CollectionTrackLabel(track: track, cover: track.work.flatMap { covers[$0.id] })
                                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                }.onMove { source, destination in
                    var visible = visibleEntries
                    let ids = Set(visible.map(\.id))
                    visible.move(fromOffsets: source, toOffset: destination)
                    var next = 0
                    for index in entries.indices where ids.contains(entries[index].id) {
                        entries[index] = visible[next]; next += 1
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.environment(\.editMode, .constant(.active))
            .collectionManagementStyle(theme)
            .navigationTitle("批量编辑音轨").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            guard Set(list.items.map(\.id)) == expectedIDs else { throw CollectionSaveError.foldersChanged }
                            try CollectionStore.editTrackMembers(list, ids: entries.map(\.id), context: context)
                            onSaved(); dismiss()
                        }
                        catch { self.error = "未能保存。\n\(error.localizedDescription)" }
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    HStack {
                        Button(selected.count == visibleEntries.count && !visibleEntries.isEmpty ? "取消全选" : "全选") {
                            selected = selected.count == visibleEntries.count ? [] : Set(visibleEntries.map(\.id))
                        }.disabled(visibleEntries.isEmpty)
                        Spacer()
                        Button("移除（\(selected.count)）", role: .destructive) { confirmsRemove = true }.disabled(selected.isEmpty)
                    }
                }
            }
            .confirmationDialog("从播放列表移除选中音轨？", isPresented: $confirmsRemove, titleVisibility: .visible) {
                Button("移除选中音轨", role: .destructive) { entries.removeAll { selected.contains($0.id) }; selected = [] }
            } message: { Text("资料库中的音轨会保留，按「保存」后生效。") }
        }
    }
}

struct TrackDestinationPicker: View {
    let track: Track
    @Query(sort: \TrackCollection.position) private var lists: [TrackCollection]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var error: String?
    var body: some View {
        let addedIDs = Set(track.collectionItems.compactMap { $0.collection?.id })
        let destinations = lists.movingToFront { addedIDs.contains($0.id) }
        return LibraryNavigationStack {
            List {
                if lists.isEmpty { Text("请先新建播放列表。") }
                ForEach(destinations) { list in
                    let added = addedIDs.contains(list.id)
                    Button {
                        do { try CollectionStore.addTracks([track], to: list, context: context); dismiss() }
                        catch { self.error = "未能添加。\n\(error.localizedDescription)" }
                    } label: {
                        HStack { Text(list.name); Spacer(); if added { Text("已添加").font(.caption).foregroundStyle(.secondary) } }
                    }.disabled(added)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("添加到播放列表").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
