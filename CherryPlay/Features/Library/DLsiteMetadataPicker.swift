import SwiftUI

/// 仅预览公开资料。填入前不改父页草稿，不创建作品；关闭清理本页临时封面。
struct DLsiteMetadataPicker: View {
    let onApply: (DLsiteMetadataDraft, PreparedWorkArtwork?, [String: PreparedWorkArtwork]) -> Void
    var roleNames: [String] = []
    @State private var input = ""
    @State private var result: DLsiteMetadataDraft?
    @State private var cover: PreparedWorkArtwork?
    @State private var error: String?
    @State private var coverWarning: String?
    @State private var worker: Task<Void, Never>?
    @State private var requestID = UUID()
    @State private var collection: DLsiteCollectionKind?
    @State private var descriptionImages: [String: PreparedWorkArtwork] = [:]
    @FocusState private var inputFocused: Bool
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.setPlaybackInputActive) private var setPlaybackInputActive

    private var fetching: Bool { worker != nil }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        caption("RJ／BJ 编号或商品链接 · 必填")
                        TextField("输入编号或粘贴 DLsite 链接", text: $input)
                            .textFieldStyle(.plain)
                            .font(.system(size: 16, weight: .regular))
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .keyboardType(.asciiCapable).focused($inputFocused)
                            .padding(.horizontal, 20).frame(minHeight: 52)
                            .background { fieldSurface }
                            .disabled(fetching).accessibilityIdentifier("dlsite.input")
                    }
                    Button(action: fetch) {
                        Text(fetching ? "正在获取…" : "获取公开资料")
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(theme.palette.accent, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain)
                        .disabled(fetching || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("dlsite.fetch")
                    if fetching {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("正在读取资料与封面").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                            Spacer()
                            Button("停止获取", action: cancel).font(.system(size: 16)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                        }
                    }
                    if let error { Text(error).font(.system(size: 13)).foregroundStyle(.red).accessibilityIdentifier("dlsite.error") }
                    if let result {
                        preview(result)
                        HStack {
                            Button("采集图片", systemImage: "photo") { collection = .images }
                            Button("采集介绍", systemImage: "text.alignleft") { collection = .introduction }
                        }.buttonStyle(.bordered).font(.system(size: 16)).disabled(fetching)
                        if let description = result.description, !description.sections.isEmpty {
                            HStack {
                                Text("介绍 \(description.sections.count) 块")
                                Spacer()
                                Button("移除介绍") { self.result?.description = nil }
                            }.font(.system(size: 13))
                        }
                        if !descriptionImages.isEmpty {
                            HStack {
                                Text("图片 \(descriptionImages.count) 张")
                                Spacer()
                                Button("移除图片") { discardDescriptionImages() }
                            }.font(.system(size: 13))
                        }

                    }
                }.font(.system(size: 16)).padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: inputFocused) { _, focused in setPlaybackInputActive(focused) }
            .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("DLsite 资料采集").font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44) }
                        .accessibilityLabel("取消").accessibilityIdentifier("dlsite.cancel")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: apply) { PageActionSymbol(symbol: "checkmark", nightColor: .primary).frame(width: 44, height: 44) }
                        .disabled(result == nil || fetching)
                        .accessibilityLabel("填入草稿").accessibilityIdentifier("dlsite.apply")
                }
            }
            .sheet(item: $collection) { kind in
                if let result {
                    DLsiteDescriptionSheet(kind: kind, metadata: result, existingRoleNames: roleNames, adoptedImageIDs: Set(descriptionImages.keys)) { value, images in
                        if kind == .images { discardDescriptionImages(); descriptionImages = images }
                        else { self.result?.description = value }
                    }
                }
            }
            .onChange(of: input) { result = nil; coverWarning = nil; error = nil; WorkArtworkUpdateStore.discard(cover); cover = nil; discardDescriptionImages() }
            .onDisappear { setPlaybackInputActive(false); cancel(); WorkArtworkUpdateStore.discard(cover); cover = nil; discardDescriptionImages() }
        }
    }

    private func preview(_ draft: DLsiteMetadataDraft) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            caption("公开资料预览")
            Text(draft.code).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            value("标题", draft.title)
            value("社团", draft.circle)
            value("CV", draft.voiceActors.isEmpty ? nil : draft.voiceActors.joined(separator: "、"))
            value("发售日", draft.releaseDate)
            if let price = draft.officialPriceJPY { value(DLsiteMetadataDraft.officialPriceLabel, price.formatted() + " pt") }
            if !draft.scenarioWriters.isEmpty { value("编剧", draft.scenarioWriters.joined(separator: "、")) }
            if !draft.illustrators.isEmpty { value("插画", draft.illustrators.joined(separator: "、")) }
            if let cover {
                LocalArtwork(url: cover.file, fit: true).aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if let coverWarning { Text(coverWarning).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
            if !draft.missingFields.isEmpty {
                Text("来源未提供：" + draft.missingFields.joined(separator: "、") + "。可稍后手动补齐。")
                    .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            }
            Text("来源：DLsite · \(draft.code)").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background { if theme == .day { RoundedRectangle(cornerRadius: 12).fill(.white) } else { HomeSettingsCardSurface(radius: 12) } }
    }

    private func value(_ label: String, _ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            Text(text ?? "未提供").fixedSize(horizontal: false, vertical: true)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .regular))
            .foregroundStyle(theme.palette.secondaryText).frame(height: 16, alignment: .leading)
    }

    @ViewBuilder private var fieldSurface: some View {
        if theme == .day { RoundedRectangle(cornerRadius: 14).fill(.white) }
        else { HomeSettingsCardSurface(radius: 14) }
    }

    private func apply() {
        guard !fetching, let result else { return }
        inputFocused = false
        let transferred = cover; cover = nil
        let images = descriptionImages; descriptionImages = [:]
        onApply(result, transferred, images)
        dismiss()
    }

    private func cancel() { requestID = UUID(); worker?.cancel(); worker = nil }
    private func discardDescriptionImages() { descriptionImages.values.forEach { WorkArtworkUpdateStore.discard($0) }; descriptionImages = [:] }

    private func fetch() {
        inputFocused = false
        cancel()
        WorkArtworkUpdateStore.discard(cover); cover = nil
        discardDescriptionImages()
        result = nil; error = nil; coverWarning = nil
        let id = requestID, requested = input
        worker = Task {
            defer { if requestID == id { worker = nil } }
            do {
                let client = DLsiteMetadataClient()
                let draft = try await client.fetch(requested)
                guard !Task.isCancelled, requestID == id else { return }
                var image: PreparedWorkArtwork?
                var warning: String?
                do { image = try await client.fetchCover(for: draft) }
                catch { warning = "封面未能获取，可保留文字资料并选择本地图片。" }
                guard !Task.isCancelled, requestID == id else { WorkArtworkUpdateStore.discard(image); return }
                cover = image; coverWarning = warning; result = draft
            } catch {
                guard !Task.isCancelled, requestID == id else { return }
                self.error = error.localizedDescription
            }
        }
    }
}
