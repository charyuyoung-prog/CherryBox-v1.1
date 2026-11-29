import SwiftUI
import Translation
import NaturalLanguage

enum DLsiteCollectionKind: String, Identifiable {
    case images, introduction
    var id: String { rawValue }
    var title: String { self == .images ? "采集图片" : "采集介绍" }
}

struct DLsiteDescriptionSheet: View {
    var kind: DLsiteCollectionKind = .introduction
    let metadata: DLsiteMetadataDraft
    var existingRoleNames: [String] = []
    var adoptedImageIDs: Set<String> = []
    let onApply: (DLsiteDescription, [String: PreparedWorkArtwork]) -> Void
    @State private var description: DLsiteDescription?
    @State private var images: [String: PreparedWorkArtwork] = [:]
    @State private var imageCandidates: [DLsiteDescription.Element] = []
    @State private var selectedImageIDs: Set<String> = []
    @State private var viewportHeight: CGFloat = 640
    @State private var choosingImages = false
    @State private var activeImageID: String?
    @State private var projects: [DLsiteDescription.Section] = []
    @State private var worker: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var message = "正在读取网页介绍…"
    @State private var error: String?
    @State private var stopped = false
    @State private var started = false
    @State private var translatingSection: String?
    @State private var translationRequest = UUID()
    @State private var translationGeneration = UUID()
    @State private var translationSource = ""
    @State private var translationSources: [String: String] = [:]
    @State private var translationPending: Set<String> = []
    @State private var translationMessage: String?
    @State private var translationCache: [String: String] = [:]
    @State private var translationNotice: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    private var translating: Bool { translatingSection != nil }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let error, description == nil {
                        Text(error).font(.system(size: 13)).foregroundStyle(.red)
                        Button("重新获取", action: fetch).buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                    if stopped {
                        Text(description == nil ? "已停止获取" : "已停止获取，已取得的内容保留")
                            .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                        if description == nil { Button("重新获取", action: fetch).buttonStyle(.bordered).buttonBorderShape(.capsule) }
                    }
                    if description != nil {
                        if let code = description?.sharedIntroductionCode {
                            Text("图文来自译版共用的商品页 \(code)")
                                .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                        }
                        if kind == .introduction {
                            DLsiteIntroductionCollector(description: Binding(get: { description! }, set: { description = $0 }),
                                projects: $projects, roleNames: existingRoleNames, sourceCVs: metadata.voiceActors,
                                expandedReadingHeight: max(60, min(200, viewportHeight - 480)),
                                translating: translating, onTranslateAll: translateAll)
                        } else { imageFiles }
                        if kind == .introduction {
                            Text("已选 \(projects.count) 项")
                                .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                                .accessibilityIdentifier("dlsite.collection.count")
                        }
                    }
                }.font(.system(size: 16)).padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
                .scrollDismissesKeyboard(.immediately)
                .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(kind.title).font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44) }
                            .accessibilityLabel("取消").accessibilityIdentifier("dlsite.collection.cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action: apply) { PageActionSymbol(symbol: "checkmark", nightColor: .primary).frame(width: 44, height: 44) }
                            .disabled(description == nil || worker != nil || translating || (kind == .images ? selectedImageIDs.isEmpty : projects.isEmpty))
                            .accessibilityLabel("填入").accessibilityIdentifier("dlsite.collection.apply")
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if worker != nil || translating || translationNotice != nil || (error != nil && description != nil) {
                        statusBar.padding(.horizontal, 20).padding(.vertical, 8)
                    }
                }
                .background {
                    if #available(iOS 18.0, *) {
                        DLsiteCollectionTranslationDriver(sourceText: translationSource, request: translationRequest,
                            active: translating, perform: performTranslation)
                    }
                }
                .task { if !started { started = true; fetch() } }
                .onDisappear {
                    cancel(); cancelTranslation(); images.values.forEach { WorkArtworkUpdateStore.discard($0) }; images = [:]
                }
        }
    }

    private var statusBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error, description != nil { Text(error).font(.system(size: 13)).foregroundStyle(.red) }
            if worker != nil || translating {
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(translating ? (translationMessage ?? "正在翻译…") : message)
                    }.font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).frame(maxWidth: .infinity, alignment: .leading)
                    Button(translating ? "取消翻译" : "停止获取") { if translating { cancelTranslation() } else { cancel() } }
                        .font(.system(size: 16)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                        .accessibilityIdentifier("dlsite.collection.stop")
                }
            }
            if let translationNotice { Text(translationNotice).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background { statusSurface }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
    }

    @ViewBuilder private var statusSurface: some View {
        if #available(iOS 26.0, *) {
            Capsule().fill(.clear)
                .glassEffect(.regular.tint(theme.palette.accent.opacity(theme == .night ? 0.20 : 0.08)), in: Capsule())
                .overlay {
                    Capsule().fill(LinearGradient(colors: [theme.palette.accent.opacity(0.12), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
        } else {
            Capsule().fill(.ultraThinMaterial)
                .overlay {
                    Capsule().fill(LinearGradient(colors: [theme.palette.accent.opacity(0.20), theme.palette.accent.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
        }
    }

    private func cancel() { if worker != nil { stopped = true }; generation = UUID(); worker?.cancel(); worker = nil }
    private func fetch() {
        cancel(); cancelTranslation(); stopped = false; error = nil; description = nil; translationNotice = nil; translationCache = [:]
        images.values.forEach { WorkArtworkUpdateStore.discard($0) }; images = [:]
        imageCandidates = []; selectedImageIDs = []; activeImageID = nil; choosingImages = false; message = "正在读取网页介绍…"
        let id = generation
        worker = Task {
            defer { if generation == id { worker = nil } }
            do {
                let client = DLsiteMetadataClient()
                let value = try await client.fetchDescription(for: metadata)
                guard generation == id, !Task.isCancelled else { return }
                showDescription(value)
                guard kind == .images else { return }
                var totalBytes = 0
                var firstImageError: Error?
                let candidates = value.imageElements.prefix(8)
                for (index, element) in candidates.enumerated() {
                    guard let url = element.imageURL else { continue }
                    message = "正在获取图片 \(index + 1)/\(candidates.count)"
                    do {
                        let image = try await client.fetchArtwork(url)
                        guard generation == id, !Task.isCancelled else { WorkArtworkUpdateStore.discard(image); return }
                        let size = (try? image.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max
                        guard size <= 8 * 1_024 * 1_024, totalBytes + size <= 32 * 1_024 * 1_024 else {
                            WorkArtworkUpdateStore.discard(image)
                            throw WorkArtworkUpdateError.size
                        }
                        images[element.id] = image; totalBytes += size
                        if adoptedImageIDs.contains(element.id) { selectedImageIDs.insert(element.id) }
                    } catch {
                        if Task.isCancelled || generation != id { return }
                        if firstImageError == nil { firstImageError = error }
                    }
                }
                if images.count < candidates.count, let firstImageError {
                    error = "已获取 \(images.count)/\(candidates.count) 张图片。\(firstImageError.localizedDescription)"
                }
            } catch { if generation == id, !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func showDescription(_ value: DLsiteDescription) {
        description = value.textOnly
        projects = metadata.description?.sections.filter { $0.destination != nil } ?? []
        for index in description!.sections.indices { description!.sections[index].useOriginal = true }
        imageCandidates = value.imageElements
    }

    private func apply() {
        guard worker == nil, !translating, var description else { return }
        description.sections = kind == .images ? [] : projects
        guard !description.sections.contains(where: { $0.collectionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            error = "请填写要采集的内容，或填入原文。"; return
        }
        guard description.sections.allSatisfy({ $0.destination != nil }) else {
            error = "请为要采集的内容选择关联项。"; return
        }
        for index in description.sections.indices where description.sections[index].useOriginal == true {
            description.sections[index].editedText = description.sections[index].originalText
            description.sections[index].useOriginal = false
        }
        do { _ = try description.routedIntroduction() }
        catch { self.error = error.localizedDescription; return }
        let selectedImages = images.filter { selectedImageIDs.contains($0.key) }
        images.filter { !selectedImageIDs.contains($0.key) }.values.forEach { WorkArtworkUpdateStore.discard($0) }
        images = [:]
        onApply(description, selectedImages); dismiss()
    }

    private var imageFiles: some View {
        VStack(spacing: 24) {
            Button { choosingImages.toggle() } label: {
                Text(choosingImages ? "已选 \(selectedImageIDs.count) 张·结束选择" : "已选 \(selectedImageIDs.count) 张·开始选择")
                    .font(.system(size: 16))
                    .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(theme.palette.accent, in: Capsule())
            }.buttonStyle(.plain).disabled(images.isEmpty)
                .accessibilityIdentifier("dlsite.images.select")
                .accessibilityHint("长按全选或取消全选")
                .highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in toggleAllImages() })
                .accessibilityAction(named: Text("全选或取消全选")) { toggleAllImages() }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(imageCandidates.prefix(8)) { element in
                    if let image = images[element.id] {
                        Button {
                            activeImageID = element.id
                            if choosingImages { toggleImage(element.id) }
                        } label: {
                            LocalArtwork(url: image.file, fit: false, maximumPixels: 600)
                                .frame(height: 100).clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(theme.palette.accent.opacity(choosingImages && selectedImageIDs.contains(element.id) ? 0.50 : 0))
                                        .allowsHitTesting(false)
                                }
                        }.buttonStyle(.plain).accessibilityLabel(choosingImages ? "选择图片" : "预览图片")
                            .accessibilityValue(selectedImageIDs.contains(element.id) ? "已选择" : "未选择")
                            .accessibilityIdentifier("dlsite.image.thumbnail." + element.id)
                    } else {
                        Text(worker == nil ? "图片未取得" : "获取中…")
                            .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                            .frame(maxWidth: .infinity).frame(height: 100)
                    }
                }
            }
            if let id = displayedImageID, let image = images[id] {
                VStack(alignment: .leading, spacing: 8) {
                    Text("图片预览").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                        .frame(height: 16, alignment: .leading)
                    DLsiteDescriptionImage(url: image.file, cornerRadius: 12)
                        .frame(maxWidth: .infinity, maxHeight: 360)
                        .padding(20).background { HomeSettingsCardSurface(radius: 12) }
                        .accessibilityIdentifier("dlsite.image.large-preview." + id)
                }
            }
            if imageCandidates.isEmpty { Text("未找到可采集的图片").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
        }
    }
    private var displayedImageID: String? {
        if let activeImageID, images[activeImageID] != nil { return activeImageID }
        return imageCandidates.first(where: { images[$0.id] != nil })?.id
    }
    private func toggleAllImages() {
        let available = Set(images.keys)
        guard !available.isEmpty else { return }
        choosingImages = true
        selectedImageIDs = selectedImageIDs == available ? [] : available
    }
    private func toggleImage(_ id: String) {
        if !selectedImageIDs.insert(id).inserted { selectedImageIDs.remove(id) }
    }

    private func translate(_ id: String) { beginTranslation([id]) }
    private func translateAll() { beginTranslation(description?.sections.map(\.id) ?? []) }
    private func beginTranslation(_ ids: [String]) {
        guard !translating else { return }
        translationNotice = nil
        var sources: [String: String] = [:]
        for id in ids {
            guard let section = description?.sections.first(where: { $0.id == id }),
                  !section.originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let cached = translationCache[id] { fillTranslation(cached, sectionID: id) }
            else { sources[id] = section.originalText }
        }
        guard !sources.isEmpty else { return }
        translationSources = sources; translationPending = Set(sources.keys)
        translationSource = sources.keys.sorted().compactMap { sources[$0] }.joined(separator: "\n\n")
        translatingSection = sources.keys.sorted().first
        translationGeneration = UUID(); translationMessage = "准备翻译…"
        #if targetEnvironment(simulator)
        cancelTranslation()
        translationNotice = "模拟器不支持系统翻译，可填写内容或填入原文。"
        #else
        if #available(iOS 18.0, *) { translationRequest = UUID() }
        else { cancelTranslation(); translationNotice = "此设备不支持系统翻译，可填写内容或填入原文。" }
        #endif
    }

    @available(iOS 18.0, *)
    @MainActor private func performTranslation(_ session: TranslationSession) async {
        let token = translationGeneration, sources = translationSources
        guard translating, !sources.isEmpty else { return }
        do {
            if session.sourceLanguage != nil { try await session.prepareTranslation() }
            try Task.checkCancellation()
            guard token == translationGeneration else { return }
            translationMessage = "正在翻译 0/\(sources.count)"
            let requests = sources.keys.sorted().compactMap { id -> TranslationSession.Request? in
                guard let text = sources[id] else { return nil }
                return .init(sourceText: text, clientIdentifier: id)
            }
            for try await response in session.translate(batch: requests) {
                try Task.checkCancellation()
                guard token == translationGeneration else { return }
                if let id = response.clientIdentifier, let source = sources[id] {
                    _ = acceptTranslation(response.targetText, sectionID: id, source: source, token: token)
                }
            }
            if token == translationGeneration, !translationPending.isEmpty {
                translationNotice = "部分内容未完成翻译，已取得的译文保留。"
            }
        } catch {
            if token == translationGeneration, !Task.isCancelled { translationNotice = "未能完成翻译，已填入的内容保留。\n" + error.localizedDescription }
        }
        finishTranslation(token)
    }
    @discardableResult
    private func acceptTranslation(_ text: String, sectionID: String, source: String, token: UUID) -> Bool {
        guard token == translationGeneration, translating, translationPending.contains(sectionID),
              translationSources[sectionID] == source,
              description?.sections.first(where: { $0.id == sectionID })?.originalText == source else { return false }
        translationCache[sectionID] = text
        fillTranslation(text, sectionID: sectionID)
        translationPending.remove(sectionID)
        translationMessage = "正在翻译 \(translationSources.count - translationPending.count)/\(translationSources.count)"
        return true
    }
    private func finishTranslation(_ token: UUID) {
        guard token == translationGeneration else { return }
        translatingSection = nil; translationMessage = nil; translationSources = [:]; translationPending = []
    }
    private func fillTranslation(_ text: String, sectionID: String) {
        guard let index = description?.sections.firstIndex(where: { $0.id == sectionID }) else { return }
        description!.sections[index].editedText = text; description!.sections[index].useOriginal = false
        description!.translationTarget = "zh-Hans"; description!.translationEngine = "Apple Translation"
    }
    private func cancelTranslation() {
        translationGeneration = UUID(); translatingSection = nil; translationMessage = nil; translationSources = [:]; translationPending = []
    }
}

/// 翻译任务宿主随采集页存活，不随区块折叠消失；低版本保留原文／手动编辑。
@available(iOS 18.0, *)
@MainActor private struct DLsiteCollectionTranslationDriver: View {
    let sourceText: String
    let request: UUID
    let active: Bool
    let perform: @MainActor (TranslationSession) async -> Void
    @State private var configuration: TranslationSession.Configuration?
    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .translationTask(configuration) { session in await perform(session) }
            .onChange(of: request) { _, _ in
                guard active else { return }
                let language = NLLanguageRecognizer.dominantLanguage(for: sourceText)
                let source = language.flatMap { $0 == .undetermined ? nil : Locale.Language(identifier: $0.rawValue) }
                if let existing = configuration, existing.source == source { configuration?.invalidate() }
                else {
                    var next = TranslationSession.Configuration(source: source, target: .init(identifier: "zh-Hans"))
                    if #available(iOS 26.4, *) { next.preferredStrategy = .lowLatency }
                    configuration = next
                }
            }
            .onChange(of: active) { _, value in if !value { configuration = nil } }
    }
}
