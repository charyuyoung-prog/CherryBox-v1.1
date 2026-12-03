import SwiftUI
import SwiftData

/// 在同一个草稿页面勾选增减、拖动音轨或整个文件夹，保存后才生效。
struct WorkTrackOrderEditor: View {
    let work: Work
    let onSaved: ([UUID]) -> Void
    @State private var groups: [PresentedTrackGroup]
    @State private var flatTracks: [PresentedTrack]
    @State private var selected: Set<String>
    @State private var expectedPaths: Set<String>
    @State private var grouped: Bool
    @State private var editingFolders = false
    @State private var error: String?
    @State private var loading = true
    @Environment(PlaybackStore.self) private var player
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(work: Work, content: WorkPresentation, grouped: Bool, onSaved: @escaping ([UUID]) -> Void) {
        self.work = work; self.onSaved = onSaved
        _grouped = State(initialValue: grouped)
        _groups = State(initialValue: content.groups)
        let positions = Dictionary(uniqueKeysWithValues: work.sourceTracks.map { ($0.id, $0.defaultOrder) })
        _flatTracks = State(initialValue: content.groups.flatMap(\.tracks).sorted { (positions[$0.id] ?? 0) < (positions[$1.id] ?? 0) })
        _selected = State(initialValue: Set(content.groups.flatMap(\.tracks).map(\.relativePath)))
        _expectedPaths = State(initialValue: Set(content.groups.flatMap(\.tracks).map(\.relativePath)))
    }

    var body: some View {
        LibraryNavigationStack {
            List {
                Section {
                    Toggle("按文件夹显示", isOn: Binding(get: { grouped }, set: { value in
                        if value { synchronizeGroups() } else { flatTracks = groups.flatMap(\.tracks) }
                        grouped = value
                    })).frame(minHeight: 44)
                        .environment(\.layoutDirection, .leftToRight)
                    if grouped {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("排序对象").font(.caption).foregroundStyle(theme.palette.secondaryText)
                            Picker("排序对象", selection: $editingFolders) {
                                Text("音轨").tag(false)
                                Text("文件夹").tag(true)
                            }.pickerStyle(.segmented)
                        }.padding(.vertical, 4)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                } header: {
                    Text("显示与排序").font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, .leftToRight)
                }
                    .listRowBackground(theme.editorSurface)

                if grouped && editingFolders {
                    Section {
                        if loading { ProgressView("正在读取目录音频…").environment(\.layoutDirection, .leftToRight) }
                        ForEach(groups) { group in
                            HStack(spacing: 8) {
                                Button { toggle(group.tracks) } label: {
                                    HStack(spacing: 8) {
                                        Label(group.title, systemImage: "folder").font(.subheadline)
                                            .foregroundStyle(theme.palette.primaryText).lineLimit(2)
                                        Spacer(minLength: 0)
                                        Text("\(group.tracks.count) 轨").font(.caption)
                                            .foregroundStyle(theme.palette.secondaryText)
                                        Image(systemName: group.tracks.allSatisfy { selected.contains($0.relativePath) } ? "checkmark.circle.fill" : "circle")
                                    }.frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(loading)
                            }
                            .environment(\.layoutDirection, .leftToRight)
                            .accessibilityAction(named: "上移") { moveAdjacent("folder:" + group.id, by: -1) }
                            .accessibilityAction(named: "下移") { moveAdjacent("folder:" + group.id, by: 1) }
                            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                        }.onMove { offsets, destination in
                            guard !loading else { return }
                            groups.move(fromOffsets: offsets, toOffset: destination)
                        }
                    } header: { listHeading("文件夹清单") }
                        .listRowBackground(theme.editorSurface)
                } else if grouped {
                    ForEach(groups) { group in
                        Section {
                            Text(group.title).font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.palette.accent).padding(.vertical, 4)
                                .environment(\.layoutDirection, .leftToRight)
                            ForEach(group.tracks) { track in trackButton(track) }
                                .onMove { offsets, destination in
                                    guard !loading, let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
                                    groups[index].tracks.move(fromOffsets: offsets, toOffset: destination)
                                }
                        } header: {
                            if group.id == groups.first?.id { listHeading("音轨清单") }
                        }.listRowBackground(theme.editorSurface)
                    }
                    if loading { ProgressView("正在读取目录音频…").environment(\.layoutDirection, .leftToRight) }
                } else {
                    Section {
                        if loading { ProgressView("正在读取目录音频…").environment(\.layoutDirection, .leftToRight) }
                        ForEach(flatTracks) { track in trackButton(track) }
                            .onMove { offsets, destination in
                                guard !loading else { return }
                                flatTracks.move(fromOffsets: offsets, toOffset: destination)
                            }
                    } header: { listHeading("音轨清单") }
                        .listRowBackground(theme.editorSurface)
                }
            }
                .listStyle(.insetGrouped).scrollContentBackground(.hidden)
                .listSectionSpacing(24)
                .contentMargins(.top, 12, for: .scrollContent)
                .environment(\.defaultMinListRowHeight, 64)
                .environment(\.editMode, .constant(.active))
                // 原生 List 排序手柄随布局方向移到左边；行内容单独恢复从左到右，勾选仍在右边。
                .environment(\.layoutDirection, .rightToLeft)
                .font(.subheadline).textCase(nil)
                .background { AppAtmosphere() }
                .foregroundStyle(theme.palette.primaryText)
                .navigationTitle("编辑清单与顺序").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            let items = grouped ? groups.flatMap(\.tracks) : flatTracks
                            do {
                                let ids = try WorkAudioManagementStore.saveDraft(items, visiblePaths: selected, to: work, expectedPaths: expectedPaths, context: context)
                                UserDefaults.standard.set(grouped, forKey: "detail.groupTracks")
                                player.applyVisibility(); onSaved(ids); dismiss()
                            } catch { self.error = error.localizedDescription }
                        }.disabled(loading)
                    }
                }
                .alert("未能完成", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("好", role: .cancel) { error = nil }
                } message: { Text(error ?? "") }
                .task { await load() }
        }.tint(theme.palette.accent)
    }

    private func listHeading(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(theme.palette.primaryText)
            Text("拖动左侧三横线排序；右侧勾选控制显示。隐藏后可在原位置重新勾选恢复。")
                .font(.caption).foregroundStyle(theme.palette.secondaryText).lineSpacing(4)
        }.padding(.vertical, 8)
            .environment(\.layoutDirection, .leftToRight)
    }

    private func trackButton(_ track: PresentedTrack) -> some View {
        HStack(spacing: 8) {
            Button {
                if !selected.insert(track.relativePath).inserted { selected.remove(track.relativePath) }
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title).font(.subheadline).foregroundStyle(theme.palette.primaryText).lineLimit(2)
                        if !track.isAvailable { Text("媒体缺失，恢复显示后仍需补回原文件").font(.caption).foregroundStyle(theme.palette.secondaryText) }
                        else if !selected.contains(track.relativePath) { Text("已隐藏").font(.caption).foregroundStyle(theme.palette.secondaryText) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: selected.contains(track.relativePath) ? "checkmark.circle.fill" : "circle")
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(loading)
                .accessibilityValue(selected.contains(track.relativePath) ? "已选" : "未选")
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityAction(named: "上移") { moveAdjacent(track.relativePath, by: -1) }
        .accessibilityAction(named: "下移") { moveAdjacent(track.relativePath, by: 1) }
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        .listRowBackground(theme.editorSurface)
    }

    private func orderIDs(for id: String) -> [String] {
        if grouped && editingFolders { return groups.map { "folder:" + $0.id } }
        if grouped {
            return groups.first { $0.tracks.contains { $0.relativePath == id } }?.tracks.map(\.relativePath) ?? []
        }
        return flatTracks.map(\.relativePath)
    }

    private func moveAdjacent(_ id: String, by offset: Int) {
        guard !loading else { return }
        let ids = orderIDs(for: id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return }
        move(id, to: ids[index + offset])
    }

    private func move(_ source: String, to target: String) {
        if grouped && editingFolders {
            guard let from = groups.firstIndex(where: { "folder:" + $0.id == source }),
                  let to = groups.firstIndex(where: { "folder:" + $0.id == target }) else { return }
            groups.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
        } else if grouped {
            // 音轨仍只在原文件夹内排序，不改变文件路径。
            guard let group = groups.firstIndex(where: { $0.tracks.contains { $0.relativePath == source } }),
                  let from = groups[group].tracks.firstIndex(where: { $0.relativePath == source }),
                  let to = groups[group].tracks.firstIndex(where: { $0.relativePath == target }) else { return }
            groups[group].tracks.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
        } else {
            guard let from = flatTracks.firstIndex(where: { $0.relativePath == source }),
                  let to = flatTracks.firstIndex(where: { $0.relativePath == target }) else { return }
            flatTracks.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
        }
    }
    private func toggle(_ tracks: [PresentedTrack]) {
        if tracks.allSatisfy({ selected.contains($0.relativePath) }) { tracks.forEach { selected.remove($0.relativePath) } }
        else { tracks.forEach { selected.insert($0.relativePath) } }
    }
    private func synchronizeGroups() {
        // 使用读取时已经解析好的当前文件夹，不从稳定的旧记录路径重新推断。
        let membership = Dictionary(groups.flatMap { group in group.tracks.map { ($0.id, group.path) } },
                                    uniquingKeysWith: { first, _ in first })
        let titles = Dictionary(groups.map { ($0.path, $0.title) }, uniquingKeysWith: { first, _ in first })
        func folder(_ track: PresentedTrack) -> String {
            membership[track.id] ?? (track.relativePath as NSString).deletingLastPathComponent
        }
        let indexed = Dictionary(grouping: flatTracks, by: folder)
        let paths = flatTracks.map(folder)
        var seen = Set<String>()
        groups = paths.filter { seen.insert($0).inserted }.map {
            PresentedTrackGroup(path: $0, title: titles[$0] ?? ($0.isEmpty ? "作品根目录" : $0), tracks: indexed[$0] ?? [])
        }
    }
    private func load() async {
        defer { loading = false }
        do {
            // 读取已有身份、顺序和隐藏记录，不枚举音频或重读时长。
            let saved = try await TrackStore.loadPresentation(for: work, context: context, includingRemoved: true)
            guard !Task.isCancelled else { return }
            let positions = Dictionary(uniqueKeysWithValues: work.sourceTracks.map { ($0.id, $0.defaultOrder) })
            flatTracks = saved.groups.flatMap(\.tracks).sorted {
                let left = positions[$0.id] ?? 0, right = positions[$1.id] ?? 0
                return left == right ? $0.relativePath < $1.relativePath : left < right
            }
            groups = saved.groups
            selected = Set(flatTracks.map(\.relativePath)).subtracting(WorkAudioManagementStore.excludedPaths(for: work))
            expectedPaths = Set(flatTracks.map(\.relativePath))
        } catch { self.error = error.localizedDescription }
    }
}
