import SwiftUI
import Translation
import UIKit

/// 按网页标题分块；一块一个翻译操作，归档仍使用作品原有剧情／角色字段。
struct DLsiteDescriptionContent: View {
    @Binding var description: DLsiteDescription
    let imageURLs: [String: URL]
    var selection: Binding<Set<String>>? = nil
    var roleNames: [String] = []
    @Binding var translating: Bool
    @Environment(\.appTheme) private var theme
    @State private var previewImage: DescriptionPreviewImage?
    @State private var translationRequest: String?
    @State private var namingSection: String?
    @State private var roleName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let omitted = description.omittedImageCount, omitted > 0 {
                Text("\(omitted) 张图片未采集。")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
            if #available(iOS 18.0, *) {
                DLsiteTranslationControls(description: $description, busy: $translating, request: $translationRequest)
            } else {
                Text("此设备暂不支持系统翻译，可直接修改归档文字。")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
            ForEach($description.sections) { $section in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        if let selection {
                            Button {
                                if selection.wrappedValue.contains(section.id) { selection.wrappedValue.remove(section.id) }
                                else { selection.wrappedValue.insert(section.id) }
                            } label: {
                                Image(systemName: selection.wrappedValue.contains(section.id) ? "checkmark.circle.fill" : "circle")
                                    .frame(minWidth: 32, minHeight: 32)
                            }.buttonStyle(.plain).disabled(translating)
                                .accessibilityLabel("采纳此块").accessibilityValue(selection.wrappedValue.contains(section.id) ? "已采纳" : "未采纳")
                                .accessibilityIdentifier("dlsite.adopt." + section.id)
                        }
                        Text(section.title.isEmpty ? "原文片段" : section.title).font(.headline)
                        Spacer(minLength: 0)
                        if #available(iOS 18.0, *) {
                            Button("翻译", systemImage: "translate") { translationRequest = section.id }
                                .font(.caption).buttonStyle(.bordered)
                                .disabled(translating || section.moduleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .accessibilityIdentifier("dlsite.translate." + section.id)
                        }
                    }
                    if selection?.wrappedValue.contains(section.id) ?? true {
                        Picker("关联（选填）", selection: Binding(get: { section.destination?.rawValue ?? "none" }, set: { section.destination = DLsiteDescription.Section.Destination(rawValue: $0) })) {
                            Text("不关联").tag("none")
                            Text("剧情介绍").tag("synopsis")
                            Text("角色介绍").tag("character")
                        }.pickerStyle(.menu).disabled(translating)
                            .accessibilityIdentifier("dlsite.destination." + section.id)
                    }
                    if section.destination == .character && (selection?.wrappedValue.contains(section.id) ?? true) {
                        Menu(section.characterName?.isEmpty == false ? section.characterName! : "角色1") {
                            ForEach(availableRoleNames, id: \.self) { name in Button(name) { section.characterName = name } }
                            Button("新增角色") {
                                var number = 1
                                while availableRoleNames.contains("角色\(number)") { number += 1 }
                                section.characterName = "角色\(number)"
                            }
                            Button("填写姓名…") { roleName = section.characterName ?? ""; namingSection = section.id }
                        }.buttonStyle(.bordered).disabled(translating)
                            .accessibilityIdentifier("dlsite.role." + section.id)
                    }
                    if !section.originalText.isEmpty {
                        Text("原文").font(.caption).foregroundStyle(theme.palette.secondaryText)
                        Text(section.originalText).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    if selection?.wrappedValue.contains(section.id) ?? true {
                        Picker("填入内容", selection: Binding(get: { section.useOriginal ?? (section.editedText == nil) }, set: { section.useOriginal = $0 })) {
                            Text("原文").tag(true)
                            Text("译文").tag(false)
                        }.pickerStyle(.segmented).disabled(translating)
                            .accessibilityIdentifier("dlsite.textChoice." + section.id)
                    }
                    if section.useOriginal != true && ((selection?.wrappedValue.contains(section.id) ?? true) || section.editedText != nil) {
                        Text("译文").font(.caption).foregroundStyle(theme.palette.secondaryText)
                        TextField("译文（选填）", text: Binding(get: {
                            section.editedText ?? ([section.translatedTitle].compactMap { $0 } + section.elements.compactMap(\.translatedText)).joined(separator: "\n\n")
                        }, set: { section.editedText = $0.isEmpty ? nil : $0 }), axis: .vertical)
                            .lineLimit(3...12).padding(12).background(theme.palette.surface, in: RoundedRectangle(cornerRadius: 12))
                            .disabled(translating).accessibilityIdentifier("dlsite.archive." + section.id)
                    }

                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
            }
            Link("查看 DLsite 原页面", destination: description.sourceURL).font(.subheadline)
        }.font(.subheadline).sheet(item: $previewImage) { image in DescriptionImagePreview(url: image.url) }
        .alert("角色姓名", isPresented: Binding(get: { namingSection != nil }, set: { if !$0 { namingSection = nil } })) {
            TextField("姓名（选填）", text: $roleName)
            Button("取消", role: .cancel) { namingSection = nil }
            Button("确定") {
                if let index = description.sections.firstIndex(where: { $0.id == namingSection }) {
                    let name = roleName.trimmingCharacters(in: .whitespacesAndNewlines)
                    description.sections[index].characterName = name.isEmpty ? nil : name
                }
                namingSection = nil
            }
        }

    }
    private var availableRoleNames: [String] {
        var result: [String] = []
        for name in roleNames + ["角色1", "角色2"] + description.sections.compactMap(\.characterName) where !name.isEmpty {
            if !result.contains(name) { result.append(name) }
        }
        return result
    }

}

struct DescriptionPreviewImage: Identifiable {
    let url: URL
    var id: URL { url }
}

/// 在App内解码并用原生滚动视图缩放，不依赖系统文件预览服务。
struct DescriptionImagePreview: View {
    let url: URL
    @State private var image: DecodedArtworkThumbnail?
    @State private var loadedInput: ArtworkLoadInput?
    @State private var finished = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    var body: some View {
        let input = ArtworkLoadInput(url: url, pixels: 2048)
        LibraryNavigationStack {
            ZStack {
                AppAtmosphere()
                if loadedInput == input, let image { DescriptionZoomView(image: image.image).artworkPrivacy() }
                else if finished { ContentUnavailableView("未能读取图片", systemImage: "photo") }
                else { ProgressView("正在读取图片…") }
            }.navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .tint(theme.palette.accent).foregroundStyle(theme.palette.primaryText)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text("介绍图片").font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { PageActionSymbol(symbol: "checkmark", nightColor: .primary).frame(width: 44, height: 44) }
                            .accessibilityLabel("完成")
                    }
                }
                .task(id: input) {
                    let request = await input.request()
                    guard !Task.isCancelled else { return }
                    image = nil; finished = false
                    let loaded: DecodedArtworkThumbnail?
                    if let request { loaded = await ArtworkThumbnailCache.load(request) }
                    else { loaded = nil }
                    guard !Task.isCancelled else { return }
                    image = loaded; loadedInput = input; finished = true
                }
        }
    }
}

private struct DescriptionZoomView: UIViewRepresentable {
    let image: CGImage
    func makeUIView(context: Context) -> DescriptionZoomScrollView { DescriptionZoomScrollView() }
    func updateUIView(_ view: DescriptionZoomScrollView, context: Context) { view.show(image) }
}

private final class DescriptionZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let picture = UIImageView()
    private var original: CGImage?
    private var lastSize = CGSize.zero
    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self; backgroundColor = .clear
        showsHorizontalScrollIndicator = false; showsVerticalScrollIndicator = false
        picture.contentMode = .scaleAspectFit; addSubview(picture)
        accessibilityIdentifier = "dlsite.zoom"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func show(_ image: CGImage) {
        guard original !== image else { return }
        original = image; picture.image = UIImage(cgImage: image)
        picture.frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        contentSize = picture.bounds.size; lastSize = .zero; setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if let original, bounds.size != lastSize, bounds.width > 0, bounds.height > 0 {
            lastSize = bounds.size
            let fit = min(bounds.width / CGFloat(original.width), bounds.height / CGFloat(original.height))
            minimumZoomScale = fit; maximumZoomScale = fit * 6
            setZoomScale(fit, animated: false)
        }
        picture.center = CGPoint(x: max(bounds.width, contentSize.width) / 2, y: max(bounds.height, contentSize.height) / 2)
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { setNeedsLayout() }
}

struct DLsiteDescriptionImage: View {
    let url: URL
    var cornerRadius: CGFloat = 16
    @State private var ratio: CGFloat = 4.0 / 3.0
    var body: some View {
        let input = ArtworkLoadInput(url: url, pixels: 64)
        LocalArtwork(url: url, fit: true, maximumPixels: 2048)
            .aspectRatio(ratio, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .task(id: input) {
                guard let request = await input.request(),
                      let image = await ArtworkThumbnailCache.load(request), !Task.isCancelled else { return }
                ratio = CGFloat(image.image.width) / CGFloat(max(1, image.image.height))
            }
    }
}

@available(iOS 18.0, *)
private struct DLsiteTranslationControls: View {
    @Binding var description: DLsiteDescription
    @Binding var busy: Bool
    @Binding var request: String?
    @State private var configuration: TranslationSession.Configuration?
    @State private var generation = UUID()
    @State private var pendingSection: DLsiteDescription.Section?
    @State private var message: String?
    @Environment(\.appTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if busy { HStack { ProgressView("正在翻译这一块…"); Button("取消翻译") { cancel() } } }
            if let message { Text(message).font(.caption).foregroundStyle(theme.palette.secondaryText) }
        }
        .translationTask(configuration) { session in
            let id = generation
            guard let section = pendingSection else { return }
            do {
                let result = try await session.translate(section.moduleText)
                try Task.checkCancellation()
                guard generation == id, let index = description.sections.firstIndex(where: { $0.id == section.id }), description.sections[index] == section else { return }
                description.sections[index].editedText = result.targetText
                description.sections[index].useOriginal = false
                description.translationTarget = "zh-Hans"; description.translationEngine = "Apple Translation"
                message = "这一块已翻译，可修改归档文字。"
            } catch {
                if generation == id, !Task.isCancelled { message = "未能完成翻译，归档文字已保留。\n" + error.localizedDescription }
            }
            if generation == id { busy = false }
        }
        .onChange(of: request) { _, value in
            guard let value, !busy, let section = description.sections.first(where: { $0.id == value }) else { return }
            request = nil
            #if targetEnvironment(simulator)
            message = "此设备暂不支持系统翻译，可直接修改归档文字。"
            #else
            pendingSection = section; generation = UUID(); busy = true; message = nil
            if configuration == nil { configuration = .init(source: nil, target: .init(identifier: "zh-Hans")) }
            else { configuration?.invalidate() }
            #endif
        }
        .onDisappear { cancel() }
    }
    private func cancel() { generation = UUID(); configuration = nil; busy = false }
}
