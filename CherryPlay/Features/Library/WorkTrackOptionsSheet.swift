import SwiftUI
import SwiftData

/// 音轨操作固定在半弹窗中，完整名称可滚动阅读。
struct WorkTrackOptionsSheet: View {
    let work: Work
    let track: PresentedTrack
    let presentation: WorkPresentation?
    var onSaved: () -> Void = {}
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var choosingPlaylist = false
    @State private var editingMetadata = false
    @State private var error: String?
    @State private var contentHeight: CGFloat = 200

    private var record: Track? { work.tracks.first { $0.id == track.id && !$0.isDeleted } }
    private var canAdd: Bool { record.map { WorkVisibility.allows($0) } ?? false }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(track.title).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(theme.editorSurface,
                                    in: RoundedRectangle(cornerRadius: 20))
                    VStack(spacing: 0) {
                        Button { editingMetadata = true } label: {
                            option("编辑曲目信息", symbol: "pencil")
                        }.disabled(record == nil || presentation == nil)
                        Divider()
                        Button(action: addLater) {
                            option(record?.laterPosition == nil ? "添加到稍后再听" : "已在稍后再听中",
                                   symbol: record?.laterPosition == nil ? "bookmark" : "checkmark")
                        }.disabled(!canAdd || record?.laterPosition != nil || presentation == nil)
                        Divider()
                        Button { choosingPlaylist = true } label: {
                            option("添加到播放列表", symbol: "music.note.list")
                        }.disabled(!canAdd)
                    }.padding(.horizontal, 14)
                        .background(theme.editorSurface,
                                    in: RoundedRectangle(cornerRadius: 20))
                }.padding(16)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        contentHeight = ceil(height)
                    }
            }.background { AppAtmosphere() }
                .foregroundStyle(theme.palette.primaryText)
                .navigationTitle("音轨选项").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: {
                            PageActionSymbol(symbol: "xmark").frame(width: 44, height: 44)
                        }.accessibilityLabel("关闭音轨选项")
                    }
                }
                .sheet(isPresented: $editingMetadata) {
                    if let record, let presentation {
                        let key = (try? WorkFiles.url(for: work.mediaDirectory))?
                            .appendingPathComponent(record.relativePath).path.precomposedStringWithCanonicalMapping
                        TrackMetadataEditor(record: record, presented: track,
                            originalTags: key.flatMap { presentation.overview.trackTags[$0] } ?? []) {
                                onSaved(); dismiss()
                            }
                    }
                }
                .sheet(isPresented: $choosingPlaylist) {
                    if let record {
                        WorkTracksDestinationPicker(tracks: [record]) { dismiss() }
                    }
                }
                .alert("未能完成操作", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("好", role: .cancel) { error = nil }
                } message: { Text(error ?? "") }
        }.tint(theme.palette.accent).buttonStyle(.plain)
            .presentationDetents([.height(max(220, contentHeight + 56))])
    }

    private func option(_ title: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 24).accessibilityHidden(true)
            Text(title).font(.subheadline)
            Spacer(minLength: 0)
        }.frame(minHeight: 52).contentShape(Rectangle())
    }

    private func addLater() {
        guard canAdd, let presentation,
              let item = PlaybackQueueItem.items(for: work, presentation: presentation).first(where: { $0.id == track.id }) else {
            error = "音轨暂不可用，请返回作品重新选择。"
            return
        }
        if player.enqueueLater(item) { dismiss() }
        else { error = player.error ?? "这条音轨暂时不能加入稍后再听。" }
    }
}
