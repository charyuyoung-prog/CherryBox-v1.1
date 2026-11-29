import SwiftUI
import SwiftData

struct TrackCollectionTrackPicker: View {
    let list: TrackCollection
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query(sort: \Track.lastListenedAt, order: .reverse) private var tracks: [Track]
    @State private var showsRecent = true
    @State private var query = ""
    // 选择顺序就是追加顺序；浏览不同作品时保留选择。
    @State private var selected: [Track] = []
    @State private var error: String?
    @State private var covers: [UUID: URL] = [:]
    @State private var matchingWorks: [WorkPickerRow]?
    @State private var worksByID: [UUID: Work] = [:]
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    private var existing: Set<UUID> { Set(list.items.compactMap { $0.track?.id }) }
    private var recent: [Track] {
        return tracks.filter { WorkVisibility.allows($0) && $0.lastListenedAt != nil && $0.work != nil && matches($0.relativePath, $0.work?.displayTitle ?? "") }
    }
    private func matches(_ texts: String...) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty || texts.contains { $0.localizedStandardContains(needle) }
    }

    var body: some View {
        LibraryNavigationStack {
            List {
                Picker("添加来源", selection: $showsRecent) {
                    Text("最近听过").tag(true)
                    Text("作品一览").tag(false)
                }.pickerStyle(.segmented)
                if showsRecent {
                    let selectedIDs = Set(selected.map(\.id))
                    let existingIDs = existing
                    let recentTracks = recent
                        .movingToFront { existingIDs.contains($0.id) }
                        .movingToFront { selectedIDs.contains($0.id) }
                    if recentTracks.isEmpty { Text(query.isEmpty ? "还没有听过的音轨，可以从作品一览添加。" : "没有匹配的音轨。") }
                    ForEach(recentTracks) { track in
                        TrackSelectionRow(track: track, cover: track.work.flatMap { covers[$0.id] }, existing: existingIDs, selected: $selected)
                    }
                } else {
                    if works.isEmpty {
                        Text("资料库还没有作品，请先导入作品。")
                    } else if matchingWorks == nil {
                        ProgressView()
                    } else if matchingWorks?.isEmpty == true {
                        Text("没有匹配的作品。")
                    }
                    ForEach(matchingWorks ?? []) { row in
                        if let work = worksByID[row.id] {
                            NavigationLink { [work, existing, selection = $selected] in
                                CollectionWorkTracksPicker(work: work, existing: existing, selected: selection)
                            } label: {
                                HStack(spacing: 12) {
                                    LocalArtwork(url: row.cover).frame(width: 72, height: 54)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(row.title).foregroundStyle(theme.palette.primaryText)
                                        Text(row.actors.isEmpty ? "CV 未填写" : row.actors)
                                            .font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .font(.subheadline).textCase(nil).listSectionSpacing(16)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .searchable(text: $query, prompt: showsRecent ? "搜索音轨或作品名称" : WorkPickerRow.searchPrompt)
            .navigationTitle("添加音轨").navigationBarTitleDisplayMode(.inline)
            .prepareWorkPickerRows(works: works, query: $query, matches: $matchingWorks, enabled: !showsRecent)
            .onChange(of: works, initial: true) {
                worksByID = Dictionary(works.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }
            .task(id: HomeGreetingCatalog.Snapshot.unique(works)) {
                let loaded = await loadCollectionCovers(HomeGreetingCatalog.Snapshot.unique(works))
                guard !Task.isCancelled else { return }
                covers = loaded
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { addButton }
            }
            // 作品页中也能确认整个草稿，不需要返回顶部才保存。
            .safeAreaInset(edge: .bottom) {
                if !selected.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if let error { Text(error).font(.caption).foregroundStyle(.red) }
                        HStack { Text("已选择 \(selected.count) 轨"); Spacer(); addButton }
                    }.padding().background(.regularMaterial)
                }
            }
        }
    }

    private var addButton: some View {
        Button("添加（\(selected.count)）") {
            do {
                try CollectionStore.addTracks(selected, to: list, context: context)
                dismiss()
            } catch { self.error = "未能添加音轨，请重试。\n\(error.localizedDescription)" }
        }.disabled(selected.isEmpty)
    }
}

private struct CollectionWorkTracksPicker: View {
    let work: Work
    let existing: Set<UUID>
    @Binding var selected: [Track]
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @State private var presentation: WorkPresentation?
    @State private var tracksByID: [UUID: Track] = [:]
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            if loading { ProgressView("读取作品音轨…") }
            else if let presentation {
                if presentation.trackCount == 0 { Text("这部作品没有可添加的音轨。") }
                let selectedHere = selected.filter { tracksByID[$0.id] != nil }
                let selectedIDs = Set(selectedHere.map(\.id))
                if !selectedHere.isEmpty {
                    Section("已选音轨") {
                        ForEach(selectedHere) { track in
                            TrackSelectionRow(track: track, cover: presentation.overview.cover, existing: existing, selected: $selected)
                        }
                    }
                }
                ForEach(presentation.groups) { group in
                    let remaining = group.tracks.filter { !selectedIDs.contains($0.id) }
                    if !remaining.isEmpty {
                        Section(group.title) {
                            ForEach(remaining) { item in
                                if let track = tracksByID[item.id] {
                                    TrackSelectionRow(track: track, cover: presentation.overview.cover, existing: existing, selected: $selected)
                                }
                            }
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .font(.subheadline).textCase(nil).listSectionSpacing(16)
        .scrollContentBackground(.hidden).background { AppAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .navigationTitle(work.displayTitle).navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let loaded = try await TrackStore.loadPresentation(for: work, context: context)
                guard !Task.isCancelled else { return }
                let visible = WorkVisibility.presentation(loaded, for: work)
                let visibleIDs = Set(visible.groups.flatMap { $0.tracks.map(\.id) })
                tracksByID = Dictionary(uniqueKeysWithValues: work.tracks.filter { visibleIDs.contains($0.id) }.map { ($0.id, $0) })
                presentation = visible
                loading = false
            } catch is CancellationError { }
            catch { self.error = "未能读取音轨，请返回后重试。\n\(error.localizedDescription)"; loading = false }
        }
    }
}

private struct TrackSelectionRow: View {
    let track: Track
    let cover: URL?
    let existing: Set<UUID>
    @Binding var selected: [Track]

    var body: some View {
        Button {
            if let index = selected.firstIndex(where: { $0.id == track.id }) { selected.remove(at: index) }
            else { selected.append(track) }
        } label: {
            HStack(spacing: 12) {
                CollectionTrackLabel(track: track, cover: cover)
                if existing.contains(track.id) { Text("已添加").font(.caption).foregroundStyle(.secondary) }
                else { Image(systemName: selected.contains(where: { $0.id == track.id }) ? "checkmark.circle.fill" : "circle") }
            }.contentShape(Rectangle())
        }.disabled(existing.contains(track.id))
            .accessibilityAddTraits(selected.contains(where: { $0.id == track.id }) ? [.isSelected] : [])
    }
}
