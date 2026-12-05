import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 无角色资料的作品也可手动关联；不按CV猜测人物身份或合并实录作品。
struct PickProfileCreateSheet: View {
    let requiredWork: Work?
    let onCreated: (PickEntry) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Query private var works: [Work]
    @State private var name = ""
    @State private var occupation = ""
    @State private var portrait = (PickSilhouette.allCases.randomElement() ?? .short).rawValue
    @State private var portraitAdjustment: ArtworkAdjustment?
    @State private var editingBuiltinPortrait = false
    @State private var selectedIDs = Set<UUID>()
    @State private var query = ""
    @State private var error: String?
    @State private var saving = false
    @State private var saveTask: Task<Void, Never>?
    @State private var options: [WorkRoleCV.Option] = []
    @State private var roleCV: WorkRoleCV.Assignment?
    @State private var pickingImage = false
    @State private var imageTask: Task<Void, Never>?
    @State private var localThumbnail: DecodedArtworkThumbnail?
    @State private var localImage: PreparedWorkArtwork?
    @State private var selectedImageURL: URL?
    @State private var folderImages: [URL] = []
    @State private var loadingFolderImages = true
    @State private var folderImageError: String?
    @State private var sourceIntroductions: [WorkCharacter] = []
    @State private var introduction = ""
    @State private var hasIntroduction = false

    init(requiredWork: Work? = nil, onCreated: @escaping (PickEntry) -> Void = { _ in }) {
        self.requiredWork = requiredWork
        self.onCreated = onCreated
        if let id = requiredWork?.id {
            _works = Query(filter: #Predicate<Work> { $0.id == id })
        } else {
            _works = Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse)
        }
    }

    var body: some View {
        LibraryNavigationStack {
            Form {
                Group {
                Section("人物名片") {
                    TextField("姓名或昵称", text: $name, axis: .vertical)
                    TextField(PickProfileField.occupationLabel, text: $occupation, axis: .vertical)
                    if requiredWork != nil {
                        Picker("CV", selection: $roleCV) {
                            Text("自动匹配").tag(nil as WorkRoleCV.Assignment?)
                            Text("未确定").tag(Optional(WorkRoleCV.Assignment.unknown))
                            ForEach(options) { option in
                                Text(option.title).tag(Optional(option.assignment))
                            }
                        }
                    }
                }
                if !sourceIntroductions.isEmpty {
                    Section("角色介绍") {
                        Menu {
                            ForEach(sourceIntroductions) { role in
                                Button(role.name) {
                                    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = role.name }
                                    introduction = role.description
                                    hasIntroduction = true
                                }
                            }
                            if hasIntroduction {
                                Divider()
                                Button("清除引用", role: .destructive) {
                                    introduction = ""
                                    hasIntroduction = false
                                }
                            }
                        } label: {
                            WorkEditorSecondaryLabel("引用角色介绍", symbol: "text.alignleft")
                        }.buttonStyle(.plain)
                        if hasIntroduction {
                            TextField("角色介绍", text: $introduction, axis: .vertical)
                                .lineLimit(3...10)
                                .accessibilityLabel("角色介绍正文")
                        }
                    }
                }
                portraitSection
                Section {
                    if let requiredWork {
                        Text(requiredWork.displayTitle).foregroundStyle(theme.palette.primaryText)
                    } else {
                    TextField("搜索作品", text: $query).autocorrectionDisabled()
                    ForEach(works.filter { query.isEmpty || $0.displayTitle.localizedStandardContains(query) }) { work in
                        Button {
                            if selectedIDs.contains(work.id) { selectedIDs.remove(work.id) }
                            else { selectedIDs.insert(work.id) }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: selectedIDs.contains(work.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(theme.palette.accent)
                                Text(work.displayTitle).foregroundStyle(theme.palette.primaryText)
                            }.padding(.vertical, 4)
                        }.accessibilityAddTraits(selectedIDs.contains(work.id) ? .isSelected : [])
                    }
                    }
                } header: { Text(requiredWork == nil ? "关联作品 · 已选 \(selectedIDs.count) 部" : "关联当前作品") }
                footer: { if requiredWork == nil { Text("至少选择一部作品") } }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                }.disabled(saving)
            }
            .tint(theme.palette.accent)
            .navigationTitle(requiredWork == nil ? "新建人物名片" : "新建角色").navigationBarTitleDisplayMode(.inline)
            .task(id: requiredWork?.mediaDirectory) {
                if let directory = requiredWork?.mediaDirectory { await loadFolderImages(directory) }
            }
            .task(id: requiredWork.map { HomeGreetingCatalog.Snapshot($0) }) {
                guard let work = requiredWork else { return }
                let loaded = await HomeGreetingCatalog.shared.load([HomeGreetingCatalog.Snapshot(work)], includingPeople: false)
                guard !Task.isCancelled else { return }
                let overview = loaded.sources.first?.overview ?? WorkOverview()
                options = WorkRoleCV.options(overview: overview, customCV: work.customCV, aliases: work.customCVAliases)
                sourceIntroductions = WorkIntroduction.characters(from: work.customCharacters ?? overview.characters)
                    .filter { !$0.description.isEmpty }
                if let roleCV, roleCV != .unknown, !options.contains(where: { $0.assignment == roleCV }) {
                    self.roleCV = nil
                }
            }
            .interactiveDismissDisabled(saving)
            .fileImporter(isPresented: $pickingImage, allowedContentTypes: [.image]) { result in
                switch result {
                case .success(let url): loadImage(url)
                case .failure(let failure): error = failure.localizedDescription
                }
            }
            .onDisappear {
                saveTask?.cancel()
                imageTask?.cancel()
                WorkArtworkUpdateStore.discard(localImage)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { saveTask?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard !saving else { return }
                        let selected = requiredWork.map { [$0] } ?? works.filter { selectedIDs.contains($0.id) }
                        saving = true; error = nil
                        saveTask = Task {
                            defer { saving = false; saveTask = nil }
                            do {
                                let entry = try await PickProfileStore.create(name: name, works: selected, silhouette: portrait,
                                    builtinAdjustment: portraitAdjustment, localImage: localImage?.file, roleCV: roleCV,
                                    introduction: hasIntroduction ? introduction : nil, occupation: occupation, in: context)
                                onCreated(entry)
                                dismiss()
                            } catch is CancellationError { }
                            catch { self.error = "未能创建名片。\n\(error.localizedDescription)" }
                        }
                    }.disabled(saving || imageTask != nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (requiredWork == nil && selectedIDs.isEmpty))
                }
            }
        }
    }

    private var portraitSection: some View {
        Section("人物头像") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Group {
                        if let localThumbnail {
                            Image(uiImage: UIImage(cgImage: localThumbnail.image))
                                .resizable().scaledToFill()
                                .frame(width: 80, height: 80)
                                .artworkPrivacy()
                        } else {
                            PickPortrait(cover: nil, silhouette: portrait, builtinAdjustment: portraitAdjustment)
                        }
                    }
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                    Text(localImage?.filename ?? "内置头像")
                        .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                        .lineLimit(2)
                }
                if requiredWork != nil {
                    Divider()
                    folderPortraitChoices
                }
                HStack(spacing: 8) {
                    Button { if imageTask == nil { pickingImage = true } } label: {
                        WorkEditorSecondaryLabel("选择本地图片", symbol: "photo")
                    }
                    Button {
                        guard imageTask == nil else { return }
                        if let localImage {
                            WorkArtworkUpdateStore.discard(localImage)
                            self.localImage = nil
                            localThumbnail = nil
                            selectedImageURL = nil
                            editingBuiltinPortrait = true
                        } else {
                            editingBuiltinPortrait.toggle()
                        }
                    } label: {
                        WorkEditorSecondaryLabel(editingBuiltinPortrait ? "收起内置头像" : "内置头像")
                    }
                }.buttonStyle(.plain)
                if editingBuiltinPortrait {
                    PickPortraitChoices(choice: $portrait, adjustment: $portraitAdjustment)
                }
            }.padding(.vertical, 4)
        }
    }

    @ViewBuilder private var folderPortraitChoices: some View {
        Text("作品文件夹").font(.caption.weight(.medium))
            .foregroundStyle(theme.palette.secondaryText)
            .accessibilityAddTraits(.isHeader)
        if loadingFolderImages {
            ProgressView("正在读取作品图片…")
        } else if let folderImageError {
            Text(folderImageError).font(.caption).foregroundStyle(theme.palette.secondaryText)
        } else if folderImages.isEmpty {
            Text("暂无可选图片").font(.caption).foregroundStyle(theme.palette.secondaryText)
        } else {
            WorkArtworkChoices(images: folderImages, selected: selectedImageURL, onSelect: loadImage)
        }
    }

    private func loadFolderImages(_ directory: String) async {
        loadingFolderImages = true
        folderImages = []
        folderImageError = nil
        let worker = Task.detached(priority: .utility) {
            guard !directory.isEmpty else { return [URL]() }
            let root = try WorkFiles.scanURL(for: directory)
            let usage = try WorkMediaUsage.scan(root: root)
            if usage.directoryMissing { throw CocoaError(.fileReadNoSuchFile) }
            return usage.files(of: .images)
                .filter { WorkArtworkUpdateStore.supportedExtensions.contains(URL(fileURLWithPath: $0.path).pathExtension.lowercased()) }
                .map { root.appendingPathComponent($0.path) }
        }
        do {
            let images = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            folderImages = images
        } catch is CancellationError { return }
        catch {
            guard !Task.isCancelled else { return }
            folderImageError = "暂时无法读取作品文件夹"
        }
        loadingFolderImages = false
    }

    private func loadImage(_ url: URL) {
        guard imageTask == nil, !saving else { return }
        error = nil
        imageTask = Task {
            defer { imageTask = nil }
            let worker = Task.detached(priority: .userInitiated) { try WorkArtworkUpdateStore.prepare(url) }
            do {
                let prepared = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                var adopted = false
                defer { if !adopted { WorkArtworkUpdateStore.discard(prepared) } }
                let input = ArtworkLoadInput(url: prepared.file, pixels: 320)
                guard let request = await input.request(),
                      let thumbnail = await ArtworkThumbnailCache.load(request) else { throw WorkArtworkUpdateError.format }
                guard !Task.isCancelled else { return }
                let previous = localImage
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    localImage = prepared
                    localThumbnail = thumbnail
                    selectedImageURL = url
                    editingBuiltinPortrait = false
                }
                adopted = true
                WorkArtworkUpdateStore.discard(previous)
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }
}
