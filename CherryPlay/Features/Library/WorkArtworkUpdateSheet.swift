import SwiftUI
import SwiftData

/// 仅编辑作品封面；预览与保存使用同一旋转、缩放和位置规则。
struct WorkArtworkUpdateSheet: View {
    let work: Work
    let overview: WorkOverview
    var onSaved: () -> Void = {}
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var turns = 0
    @State private var zoom = 1.0
    @State private var horizontal = 0.5
    @State private var vertical = 0.5
    @State private var prepared: PreparedWorkArtwork?
    @State private var worker: Task<PreparedWorkArtwork, Error>?
    @State private var busy = false
    @State private var adjustment: ArtworkAdjustment?
    @State private var controlBase: ArtworkAdjustment?
    @State private var selectedURL: URL?
    @State private var error: String?
    @State private var expectedArchive: Data?
    private var crop: ArtworkCrop { ArtworkCrop(turns: turns, zoom: zoom, horizontal: horizontal, vertical: vertical, layout: .greeting(4.0 / 3.0), adjustment: adjustment) }

    var body: some View {
        LibraryNavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 12) {
                            if let prepared {
                                ArtworkGestureEditor(url: prepared.file, turns: turns, zoom: zoom, horizontal: horizontal,
                                                     vertical: vertical, adjustment: $adjustment, onBaseChange: { controlBase = $0 })
                                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 16)).disabled(busy)
                                ArtworkAdjustmentControls(adjustment: $adjustment, base: controlBase).disabled(busy)
                            } else {
                                LocalArtwork(url: overview.cover, fit: true)
                                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                            }
                        }.padding(16).appGlass().id("photoPreview")
                        VStack(alignment: .leading, spacing: 12) {
                            Text("默认照片").font(.headline)
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: 12) {
                                    if let cover = overview.cover {
                                        Button { selectedURL = cover; read(cover) } label: {
                                            PickPortrait(cover: cover, silhouette: nil)
                                                .frame(width: 76, height: 76)
                                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 12)
                                                        .strokeBorder(selectedURL == cover ? theme.palette.accent : .clear, lineWidth: 3)
                                                }
                                        }.buttonStyle(.plain).disabled(busy).accessibilityLabel("来源封面")
                                    }
                                    ForEach(BuiltinCatCover.allCases) { item in
                                        Button {
                                            if let url = item.url { selectedURL = url; read(url) }
                                        } label: {
                                            PickPortrait(cover: item.url, silhouette: nil)
                                                .frame(width: 76, height: 76)
                                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 12)
                                                        .strokeBorder(item.url != nil && selectedURL == item.url ? theme.palette.accent : .clear, lineWidth: 3)
                                                }
                                        }.buttonStyle(.plain).disabled(busy || item.url == nil)
                                            .accessibilityLabel("选择猫猫封面：\(item.title)")
                                    }
                                }.padding(3)
                            }.scrollIndicators(.hidden)
                        }
                        if busy { ProgressView("正在处理图片…") }
                        let images = Array(Set(overview.artwork + [overview.cover].compactMap { $0 }))
                            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                        if !images.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("本地图片").font(.headline)
                                WorkArtworkChoices(images: images, selected: selectedURL) { url in
                                    selectedURL = url
                                    read(url)
                                }.disabled(busy)
                            }
                        }
                        if images.isEmpty { Text("本作暂无本地图片。").font(.subheadline) }
                        if let error { Text(error).foregroundStyle(.red) }
                    }.padding(20).frame(maxWidth: 700).frame(maxWidth: .infinity)
                }
                .onChange(of: prepared?.file) {
                    if prepared != nil { withAnimation { proxy.scrollTo("photoPreview", anchor: .top) } }
                }
                .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("更换作品封面").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { if let prepared { save(prepared) } }.disabled(busy || prepared == nil)
                    }
                }
                .interactiveDismissDisabled(busy)
                .onAppear { expectedArchive = work.overviewArchive }
                .task {
                    if prepared == nil, let cover = overview.cover { selectedURL = cover; read(cover) }
                }
                .onDisappear { worker?.cancel(); WorkArtworkUpdateStore.discard(prepared) }
                .alert("未能更新图片", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("好", role: .cancel) { error = nil }
                } message: { Text(error ?? "") }

            }
        }
    }

    private func read(_ url: URL) {
        WorkArtworkUpdateStore.discard(prepared); prepared = nil; busy = true
        turns = 0; zoom = 1; horizontal = 0.5; vertical = 0.5; adjustment = nil
        let task = Task.detached(priority: .userInitiated) { try WorkArtworkUpdateStore.prepare(url) }
        worker = task
        Task {
            defer { busy = false; worker = nil }
            do {
                let result = try await task.value
                if task.isCancelled { WorkArtworkUpdateStore.discard(result) }
                else { prepared = result }
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }
    private func save(_ prepared: PreparedWorkArtwork) {
        busy = true
        let selection = crop
        let task = Task.detached(priority: .userInitiated) { try WorkArtworkUpdateStore.prepareCrop(prepared, crop: selection) }
        worker = task
        Task {
            defer { busy = false; worker = nil }
            do {
                let rendered = try await task.value
                defer { WorkArtworkUpdateStore.discard(rendered) }
                guard !task.isCancelled else { throw CancellationError() }
                try await WorkArtworkUpdateStore.save(rendered, target: "cover", for: work, expectedArchive: expectedArchive, in: context)
                dismiss(); onSaved()
            } catch { self.error = error.localizedDescription }
        }
    }
}

/// 封面与人物头像共用的文件夹缩略图和选中样式。
struct WorkArtworkChoices: View {
    let images: [URL]
    let selected: URL?
    let onSelect: (URL) -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
            ForEach(images, id: \.self) { url in
                Button { onSelect(url) } label: {
                    VStack(spacing: 5) {
                        LocalArtwork(url: url, fit: true, maximumPixels: 320)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(selected == url ? theme.palette.accent : .clear, lineWidth: 3)
                            }
                        Text(url.lastPathComponent).font(.caption2).lineLimit(2)
                    }
                }.buttonStyle(.plain)
                    .accessibilityLabel("选择图片：\(url.lastPathComponent)")
                    .accessibilityAddTraits(selected == url ? .isSelected : [])
            }
        }
    }
}
