import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 新建和编辑共用资料草稿；新建只在保存时插入，取消不产生档案。
struct WorkTitleEditor: View {
    let work: Work
    let overview: WorkOverview
    private let onCreated: ((Work) -> Void)?
    private let audioURLs: [URL]
    private let expectedTitle: String
    private let expectedArchive: Data?
    private let initialDisplayTitle: String
    @State private var title: String
    @State private var cv = ""
    @State private var circle = ""
    @State private var cover: PreparedWorkArtwork?
    @State private var showingCV = false
    @State private var showingCoverPicker = false
    @State private var busy = false
    @State private var imageWorker: Task<PreparedWorkArtwork, Error>?
    @State private var saveWorker: Task<Void, Never>?
    @State private var existingCVs: [String] = []
    @State private var cvLoadError: String?
    @State private var error: String?
    @State private var showingDLsite = false
    @State private var collection: DLsiteCollectionKind?
    @State private var metadata: DLsiteMetadataDraft?
    @State private var sourceCoverFile: URL?
    @State private var filledTitle: String?
    @State private var filledCV: String?
    @State private var descriptionImages: [String: PreparedWorkArtwork] = [:]
    @State private var duplicateMessage: String?
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.setPlaybackInputActive) private var setPlaybackInputActive
    @FocusState private var focusedField: String?
    private var isManualCreation: Bool { onCreated != nil && audioURLs.isEmpty }

    init(work: Work, overview: WorkOverview, onCreated: ((Work) -> Void)? = nil, audioURLs: [URL] = []) {
        self.work = work; self.overview = overview; self.onCreated = onCreated
        self.audioURLs = audioURLs
        expectedTitle = work.customTitle; expectedArchive = work.overviewArchive
        initialDisplayTitle = work.displayTitle
        _title = State(initialValue: audioURLs.isEmpty ? work.displayTitle : (audioURLs.count == 1 ? audioURLs[0].deletingPathExtension().lastPathComponent : "新作品"))
    }

    init(audioURLs: [URL] = [], onCreated: @escaping (Work) -> Void) {
        self.init(work: Work(customTitle: ""), overview: WorkOverview(), onCreated: onCreated, audioURLs: audioURLs)
    }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                if isManualCreation {
                    manualContent
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("作品名称 · 必填").font(.headline)
                            TextField("输入作品名称", text: $title, axis: .vertical)
                                .font(.system(size: 16)).lineLimit(2...5).padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(theme.editorSurface,
                                            in: RoundedRectangle(cornerRadius: 16))
                                .accessibilityIdentifier("workdraft.title")
                        }
                        if onCreated != nil {
                            creationOptions
                            if !audioURLs.isEmpty {
                                Text("所选 \(audioURLs.count) 个音频将加入同一部作品，原文件保留。")
                                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                                ForEach(Array(audioURLs.enumerated()), id: \.offset) { _, url in
                                    Text(url.lastPathComponent).font(.caption).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        if onCreated != nil {
                            Text("名称必填，CV 和封面可稍后补齐。剧情简介与角色介绍可在建档后编辑，取消不会创建作品。")
                                .font(.caption).foregroundStyle(theme.palette.secondaryText)
                        }
                        if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    }
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                    .frame(maxWidth: 700).frame(maxWidth: .infinity)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: focusedField) { _, field in setPlaybackInputActive(field != nil) }
            .background {
                if isManualCreation { HomeAtmosphere() } else { AppAtmosphere() }
            }.foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(onCreated == nil ? "编辑作品名称" : (audioURLs.isEmpty ? "手动建档" : "从音频建立作品"))
                        .font(isManualCreation ? .system(size: 20, weight: .semibold) : .headline)
                        .foregroundStyle(isManualCreation && theme != .day ? Color.primary : theme.palette.primaryText)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { focusedField = nil; dismiss() } label: {
                        if isManualCreation { toolbarIcon("xmark") } else { Text("取消") }
                    }.disabled(busy).accessibilityLabel("取消").accessibilityIdentifier("workdraft.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { focusedField = nil; save() } label: {
                        if isManualCreation { toolbarIcon("checkmark") } else { Text("保存") }
                    }
                    .disabled(busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("保存").accessibilityIdentifier("workdraft.save")
                }
            }
            .interactiveDismissDisabled(busy)
            .sheet(isPresented: $showingCV) {
                ManualWorkCVPicker(names: existingCVs, selection: $cv, loadError: cvLoadError)
            }
            .sheet(isPresented: $showingDLsite) {
                DLsiteMetadataPicker { draft, image, images in
                    metadata = draft
                    if circle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { circle = draft.circle ?? "" }
                    descriptionImages = images
                    if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = draft.title ?? ""; filledTitle = title }
                    if WorkCV.split(cv).isEmpty { cv = draft.voiceActors.joined(separator: "、"); filledCV = cv }
                    if cover == nil { cover = image; sourceCoverFile = image?.file }
                    else { WorkArtworkUpdateStore.discard(image) }
                }
            }
            .sheet(item: $collection) { kind in
                if let metadata {
                    DLsiteDescriptionSheet(kind: kind, metadata: metadata, adoptedImageIDs: Set(descriptionImages.keys)) { value, images in
                        if kind == .images {
                            descriptionImages.values.forEach { WorkArtworkUpdateStore.discard($0) }
                            descriptionImages = images
                        } else { self.metadata?.description = value }
                    }
                }
            }
            .alert("已有相同 RJ 档案", isPresented: Binding(get: { duplicateMessage != nil }, set: { if !$0 { duplicateMessage = nil } })) {
                Button("返回检查", role: .cancel) { duplicateMessage = nil }
                Button("仍另建一份") { duplicateMessage = nil; save(allowDuplicate: true) }
            } message: { Text(duplicateMessage ?? "") }
            .onChange(of: title) { if title != filledTitle { filledTitle = nil } }
            .onChange(of: cv) { if cv != filledCV { filledCV = nil } }
            .fileImporter(isPresented: $showingCoverPicker, allowedContentTypes: [.image]) { result in
                switch result {
                case .success(let url): readCover(url)
                case .failure(let error): self.error = error.localizedDescription
                }
            }
            .onDisappear {
                setPlaybackInputActive(false)
                imageWorker?.cancel(); saveWorker?.cancel()
                WorkArtworkUpdateStore.discard(cover)
                descriptionImages.values.forEach { WorkArtworkUpdateStore.discard($0) }
            }
        }
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        PageActionSymbol(symbol: symbol, nightColor: .primary).frame(width: 44, height: 44)
    }

    private func manualCaption(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .regular)).foregroundStyle(theme.palette.secondaryText)
            .frame(height: 16, alignment: .leading).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var manualFieldSurface: some View {
        if theme == .day { RoundedRectangle(cornerRadius: 14).fill(.white) }
        else { HomeSettingsCardSurface(radius: 14) }
    }

    private var manualContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            manualDLsiteOptions
            VStack(alignment: .leading, spacing: 8) {
                manualCaption("作品名称 · 必填")
                TextField("输入作品名称", text: $title, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...5)
                    .focused($focusedField, equals: "title")
                    .padding(.horizontal, 20).padding(.vertical, 14).frame(minHeight: 52)
                    .background { manualFieldSurface }
                    .accessibilityIdentifier("workdraft.title")
            }
            VStack(alignment: .leading, spacing: 8) {
                manualCaption("CV · 选填")
                Button(action: chooseCV) {
                    HStack(spacing: 8) {
                        Text(WorkCV.split(cv).isEmpty ? "选择或填写 CV" : WorkCV.split(cv).joined(separator: "、"))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            .foregroundStyle(theme.palette.secondaryText)
                    }.padding(.horizontal, 20).frame(minHeight: 52)
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                        .background { manualFieldSurface }
                }.buttonStyle(.plain).disabled(busy).accessibilityIdentifier("workdraft.cv")
            }
            VStack(alignment: .leading, spacing: 8) {
                manualCaption("社团 · 选填")
                TextField("社团名称", text: $circle)
                    .textFieldStyle(.plain).focused($focusedField, equals: "circle")
                    .submitLabel(.done).onSubmit { focusedField = nil }
                    .padding(.horizontal, 20).frame(minHeight: 52)
                    .background { manualFieldSurface }.accessibilityIdentifier("workdraft.circle")
            }
            VStack(alignment: .leading, spacing: 8) {
                manualCaption("封面 · 选填")
                Button {
                    focusedField = nil; showingCoverPicker = true
                } label: {
                    Group {
                        if let cover {
                            LocalArtwork(url: cover.file, fit: true)
                        } else {
                            ZStack {
                                manualFieldSurface
                                Text("选择本地图片").font(.system(size: 13, weight: .regular))
                                    .foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                    }
                    .aspectRatio(4.0 / 3.0, contentMode: .fit).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain).disabled(busy)
                .accessibilityLabel(cover == nil ? "选择本地图片" : "重新选择本地图片")
                .accessibilityIdentifier("workdraft.cover")
                if cover != nil {
                    HStack {
                        Spacer()
                        Button("移除图片", role: .destructive) { WorkArtworkUpdateStore.discard(cover); cover = nil }
                            .font(.system(size: 13)).frame(minHeight: 44).disabled(busy)
                    }
                }
            }
            if busy { ProgressView("正在处理…") }
            if let error { Text(error).font(.system(size: 13)).foregroundStyle(.red) }
        }
        .font(.system(size: 16, weight: .regular))
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 20)
        .frame(maxWidth: 640).frame(maxWidth: .infinity).playbackContentPadding()
    }

    private var manualDLsiteOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let metadata {
                manualCaption("DLsite · " + metadata.code)
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        collectionButton("采集图片", id: "workdraft.collect.images") { collection = .images }
                        collectionButton("采集介绍", id: "workdraft.collect.introduction") { collection = .introduction }
                    }
                    collectionButton("移除采集资料", id: "workdraft.collect.remove", action: removeMetadata)
                }.disabled(busy)
            } else {
                Button { focusedField = nil; showingDLsite = true } label: {
                    Text("从 DLsite 填入").font(.system(size: 16, weight: .regular))
                        .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.palette.accent, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).disabled(busy).accessibilityIdentifier("workdraft.dlsite")
            }
        }
    }

    private func collectionButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 16, weight: .regular))
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(theme.palette.accent.opacity(0.10), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }

    private func chooseCV() {
        focusedField = nil
        do {
            let works = try context.fetch(FetchDescriptor<Work>())
            existingCVs = Array(Set(works.filter { !$0.isDeleted && $0.trashedAt == nil }.flatMap { work in
                WorkCV.names(overview: WorkMetadataArchive.read(work.overviewArchive)?.applying(to: WorkOverview()) ?? WorkOverview(), customCV: work.customCV, customCVAliases: work.customCVAliases)
            })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            cvLoadError = nil
        } catch { existingCVs = []; cvLoadError = "未能读取已有 CV，可先手动填写。" }
        showingCV = true
    }

    private func removeMetadata() {
        if let filledTitle, title == filledTitle { title = "" }
        if let filledCV, cv == filledCV { cv = "" }
        if cover?.file == sourceCoverFile { WorkArtworkUpdateStore.discard(cover); cover = nil }
        sourceCoverFile = nil; filledTitle = nil; filledCV = nil; metadata = nil
        descriptionImages.values.forEach { WorkArtworkUpdateStore.discard($0) }; descriptionImages = [:]
    }

    private var creationOptions: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("CV · 选填").font(.headline)
                Button(action: chooseCV) {
                    HStack {
                        Text(WorkCV.split(cv).isEmpty ? "选择或填写 CV" : WorkCV.split(cv).joined(separator: "、"))
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
                }.buttonStyle(.plain).disabled(busy)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("社团 · 选填").font(.headline)
                TextField("社团名称", text: $circle).autocorrectionDisabled().font(.subheadline).padding(14)
                    .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: 16))
            }.disabled(busy)
            VStack(alignment: .leading, spacing: 8) {
                Text("封面 · 选填").font(.headline)
                LocalArtwork(url: cover?.file, fit: true)
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .frame(maxWidth: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                HStack {
                    Button(cover == nil ? "选择本地图片" : "重新选择", systemImage: "photo") { showingCoverPicker = true }
                    Spacer()
                    if cover != nil {
                        Button("移除", role: .destructive) { WorkArtworkUpdateStore.discard(cover); cover = nil }
                    }
                }.font(.subheadline).frame(minHeight: 44).disabled(busy)
            }
            if busy { ProgressView("正在处理…") }
        }
    }

    private func readCover(_ url: URL) {
        error = nil; busy = true
        let task = Task.detached(priority: .userInitiated) { try WorkArtworkUpdateStore.prepare(url) }
        imageWorker = task
        Task {
            defer { busy = false; imageWorker = nil }
            do {
                let result = try await task.value
                guard !task.isCancelled else { WorkArtworkUpdateStore.discard(result); return }
                WorkArtworkUpdateStore.discard(cover)
                cover = result
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }

    private func save(allowDuplicate: Bool = false) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if let onCreated {
            guard !busy else { return }
            busy = true; error = nil
            saveWorker = Task {
                defer { busy = false; saveWorker = nil }
                do {
                    let created = try await LibraryStore.createManualWork(title: clean, cv: cv, cover: cover, audioURLs: audioURLs,
                                                                          metadata: metadata, allowDuplicate: allowDuplicate, descriptionImages: descriptionImages, circle: circle, in: context)
                    onCreated(created)
                    dismiss()
                } catch is CancellationError { }
                catch WorkTitleError.duplicate(let count) { duplicateMessage = WorkTitleError.duplicate(count).localizedDescription }
                catch { self.error = "未能建档。\n\(error.localizedDescription)" }
            }
            return
        }
        guard !work.isDeleted, work.trashedAt == nil, work.customTitle == expectedTitle,
              work.overviewArchive == expectedArchive else {
            error = "作品信息已变化，请重新打开编辑页。"; return
        }
        let previous = work.customTitle
        work.customTitle = clean == initialDisplayTitle ? expectedTitle : clean
        do {
            try context.save()
            player.refreshWorkTitle(for: work)
            dismiss()
        } catch {
            work.customTitle = previous
            self.error = "未能保存。\n\(error.localizedDescription)"
        }
    }
}

/// 这里只修改新作品的草稿；已有 CV 复用姓名，不新建人物名片。
private struct ManualWorkCVPicker: View {
    let names: [String]
    @Binding var selection: String
    let loadError: String?
    @State private var draft = ""
    @State private var query = ""
    @State private var loaded = false
    @FocusState private var focusedField: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.setPlaybackInputActive) private var setPlaybackInputActive

    private var selected: [String] { WorkCV.split(draft) }
    private var matches: [String] { names.filter { query.isEmpty || $0.localizedStandardContains(query) } }

    var body: some View {
        let selectedNames = Set(selected)
        let results = matches
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        caption("CV · 选填")
                        TextField("填写 CV，多位用顿号分隔", text: $draft, axis: .vertical)
                            .textFieldStyle(.plain).lineLimit(1...5)
                            .focused($focusedField, equals: "draft")
                            .padding(.horizontal, 20).padding(.vertical, 14).frame(minHeight: 52)
                            .background { fieldSurface }
                            .accessibilityIdentifier("workdraft.cv.input")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        caption("已有 CV")
                        VStack(alignment: .leading, spacing: 12) {
                            TextField("搜索已有 CV", text: $query)
                                .textFieldStyle(.plain).focused($focusedField, equals: "query")
                                .submitLabel(.done).onSubmit { focusedField = nil }
                                .padding(.horizontal, 20).frame(minHeight: 52)
                                .background { fieldSurface }
                                .accessibilityIdentifier("workdraft.cv.search")
                            VStack(alignment: .leading, spacing: 0) {
                                if let loadError {
                                    Text(loadError).font(.system(size: 13)).foregroundStyle(.red).padding(.vertical, 16)
                                }
                                if results.isEmpty {
                                    Text(query.isEmpty ? "暂无已有 CV" : "暂无匹配")
                                        .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                }
                                ForEach(results, id: \.self) { name in
                                    Button { toggle(name) } label: {
                                        HStack(spacing: 8) {
                                            Text(name)
                                            Spacer(minLength: 8)
                                            if selectedNames.contains(name) {
                                                Image(systemName: "checkmark").foregroundStyle(theme.palette.accent)
                                            }
                                        }.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain).accessibilityIdentifier("workdraft.cv.name." + name)
                                    .accessibilityValue(selectedNames.contains(name) ? "已选择" : "未选择")
                                    if name != results.last { Divider() }
                                }
                            }
                            .padding(.horizontal, 20).frame(maxWidth: .infinity, alignment: .leading)
                            .background { fieldSurface }
                        }
                    }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("workdraft.cv.existing")
                }
                .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 20)
                .frame(maxWidth: 640).frame(maxWidth: .infinity).playbackContentPadding()
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: focusedField) { _, field in setPlaybackInputActive(field != nil) }
            .onDisappear { setPlaybackInputActive(false) }
            .background { HomeAtmosphere() }
            .font(.system(size: 16, weight: .regular))
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .onAppear { if !loaded { draft = selection; loaded = true } }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("手动建档").font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { focusedField = nil; dismiss() } label: { toolbarIcon("xmark") }
                        .accessibilityLabel("取消").accessibilityIdentifier("workdraft.cv.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { focusedField = nil; selection = selected.joined(separator: "、"); dismiss() } label: { toolbarIcon("checkmark") }
                        .accessibilityLabel("完成").accessibilityIdentifier("workdraft.cv.done")
                }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .regular)).foregroundStyle(theme.palette.secondaryText)
            .frame(height: 16, alignment: .leading).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var fieldSurface: some View {
        if theme == .day { RoundedRectangle(cornerRadius: 14).fill(.white) }
        else { HomeSettingsCardSurface(radius: 14) }
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        PageActionSymbol(symbol: symbol, nightColor: .primary).frame(width: 44, height: 44)
    }

    private func toggle(_ name: String) {
        var values = selected
        if values.contains(name) { values.removeAll { $0 == name } }
        else { values.append(name) }
        draft = values.joined(separator: "、")
    }
}
