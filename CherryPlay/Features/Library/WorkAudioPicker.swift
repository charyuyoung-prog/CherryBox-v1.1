import SwiftUI
import SwiftData

/// 从故事清单选择要加入播放列表的音轨。
struct WorkAudioPicker: View {
    let work: Work
    let onSaved: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var groups: [PresentedTrackGroup] = []
    @State private var selected = Set<UUID>()
    @State private var loading = true
    @State private var error: String?
    @State private var destination = false
    @ScaledMetric(relativeTo: .subheadline) private var trackTitleSize: CGFloat = 13

    private var items: [PresentedTrack] { groups.flatMap(\.tracks) }

    var body: some View {
        LibraryNavigationStack {
            List {
                if loading { ProgressView("正在读取音频…") }
                else if items.isEmpty { Text("没有可加入的音轨。") }
                ForEach(groups) { group in
                    Section(group.title) {
                        ForEach(group.tracks) { item in
                            Button {
                                if !selected.insert(item.id).inserted { selected.remove(item.id) }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(item.title)
                                        .font(.system(size: trackTitleSize))
                                        .foregroundStyle(theme.palette.primaryText)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.subheadline)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityValue(selected.contains(item.id) ? "已选" : "未选")
                                .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                        }
                    }.listRowBackground(theme.editorSurface)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .listStyle(.insetGrouped).listSectionSpacing(16)
            .navigationTitle("加入播放列表").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("下一步") { destination = true }.disabled(selected.isEmpty)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button(selected.count == items.count && !items.isEmpty ? "取消全选" : "全选") {
                        selected = selected.count == items.count ? [] : Set(items.map(\.id))
                    }.disabled(items.isEmpty)
                }
            }
            .task {
                do {
                    let content = try await TrackStore.loadPresentation(for: work, context: context)
                    guard !Task.isCancelled else { return }
                    groups = content.groups.compactMap { group in
                        var copy = group
                        copy.tracks = group.tracks.filter { WorkVisibility.allowsAudio(path: $0.relativePath, in: work) }
                        return copy.tracks.isEmpty ? nil : copy
                    }
                    selected = Set(items.map(\.id))
                } catch { self.error = error.localizedDescription }
                loading = false
            }
            .sheet(isPresented: $destination) {
                WorkTracksDestinationPicker(tracks: work.sourceTracks.filter { selected.contains($0.id) }.sorted { $0.defaultOrder < $1.defaultOrder }) {
                    onSaved(); dismiss()
                }
            }
        }.tint(theme.palette.accent)
    }
}

struct WorkTracksDestinationPicker: View {
    let tracks: [Track]
    let onSaved: () -> Void
    @Query(sort: \TrackCollection.position) private var lists: [TrackCollection]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var creating = false
    @State private var name = ""

    private var addedIDs: Set<UUID> {
        guard let first = tracks.first else { return [] }
        let initial = Set(first.collectionItems.compactMap { $0.collection?.id })
        return tracks.dropFirst().reduce(into: initial) { result, track in
            result.formIntersection(track.collectionItems.compactMap { $0.collection?.id })
        }
    }

    var body: some View {
        let completedIDs = addedIDs
        let destinations = lists.movingToFront { completedIDs.contains($0.id) }
        return LibraryNavigationStack {
            List {
                Button("新建播放列表", systemImage: "plus") { creating = true }
                ForEach(destinations) { list in
                    let added = completedIDs.contains(list.id)
                    Button {
                        do { try CollectionStore.addTracks(tracks, to: list, context: context); dismiss(); onSaved() }
                        catch { self.error = error.localizedDescription }
                    } label: {
                        HStack {
                            Label(list.name, systemImage: "music.note.list")
                            Spacer()
                            if added { Text("已添加").font(.caption).foregroundStyle(.secondary) }
                        }.frame(minHeight: 44)
                    }.disabled(added)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("选择播放列表").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } } }
            .alert("新建播放列表", isPresented: $creating) {
                TextField("名称", text: $name)
                Button("取消", role: .cancel) { name = "" }
                Button("创建") {
                    do { try CollectionStore.create(name: name, kind: .tracks, context: context); name = "" }
                    catch { self.error = error.localizedDescription }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}
