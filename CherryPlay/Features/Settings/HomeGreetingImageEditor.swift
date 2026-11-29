import SwiftUI

/// 打开时直接预览人物原图；只有实际修改并保存时才生成问候图片副本。
struct HomeGreetingImageEditor: View {
    let people: [PickEntry]
    let works: [Work]
    private let styleID: String?
    private let layout: HomeGreetingPreferences.Layout
    @State private var personID: String
    @State private var position: HomeGreetingPreferences.Position
    @State private var message: String
    @State private var fontSize: Double
    @State private var alignment: HomeGreetingPreferences.TextAlignment
    @State private var image: HomeGreetingImage?
    @State private var defaultAdjustment: ArtworkAdjustment?
    @State private var adjustedDefault = false
    @State private var choosingPerson = false
    @State private var choosingWorkImage = false
    @State private var busy = false
    @State private var error: String?
    @State private var created = Set<String>()
    @State private var confirmedFilename: String?
    @State private var active = true
    @FocusState private var editingMessage: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    let onSave: (HomeGreetingPreferences.Entry, HomeGreetingPreferences.Layout) -> Void

    init(person: PickEntry?, entry: HomeGreetingPreferences.Entry, layout: HomeGreetingPreferences.Layout,
         works: [Work], people: [PickEntry] = [],
         onSave: @escaping (HomeGreetingPreferences.Entry, HomeGreetingPreferences.Layout) -> Void) {
        self.people = people.isEmpty ? person.map { [$0] } ?? [] : people
        self.works = works; self.layout = layout; self.onSave = onSave; styleID = entry.styleID ?? entry.id
        _personID = State(initialValue: person?.id ?? entry.personID)
        _position = State(initialValue: entry.resolvedPosition)
        _message = State(initialValue: String(entry.message.prefix(HomeGreetingPreferences.messageLimit)))
        _fontSize = State(initialValue: entry.resolvedFontSize)
        _alignment = State(initialValue: entry.resolvedAlignment)
        _image = State(initialValue: entry.image)
        _defaultAdjustment = State(initialValue: person?.photo?.adjustment ?? person?.builtinAdjustment)
    }
    private var person: PickEntry? { people.first { $0.id == personID } }
    private var workTitles: [UUID: String] { Dictionary(uniqueKeysWithValues: works.map { ($0.id, $0.displayTitle) }) }
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        preview.padding(8).background {
                            RoundedRectangle(cornerRadius: 12).fill(.ultraThinMaterial).opacity(0.08)
                            RoundedRectangle(cornerRadius: 12).fill(theme.palette.accent.opacity(0.045))
                        }
                        HStack(spacing: 8) {
                            Button { editingMessage = false; choosingPerson = true } label: {
                                HStack(spacing: 4) {
                                    Text(person?.name ?? "人物选择").lineLimit(1).minimumScaleFactor(0.8)
                                }.frame(maxWidth: .infinity)
                            }.accessibilityLabel("更换人物")
                            Button { editingMessage = false; choosingWorkImage = true } label: {
                                HStack(spacing: 4) {
                                    Text("作品图片").lineLimit(1).minimumScaleFactor(0.8)
                                }.frame(maxWidth: .infinity)
                            }.disabled(person == nil)
                            Button {
                                if let image { self.image = HomeGreetingImage(filename: image.filename) }
                                else { defaultAdjustment = person?.photo?.adjustment ?? person?.builtinAdjustment; adjustedDefault = false }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("重置调整").lineLimit(1).minimumScaleFactor(0.8)
                                }.frame(maxWidth: .infinity)
                            }.disabled(image == nil && !adjustedDefault)
                        }.buttonStyle(DetailCategoryActionStyle(height: 40)).disabled(busy)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        caption("台词 · \(message.count)/50")
                        TextField("问候语或台词", text: $message, axis: .vertical)
                            .focused($editingMessage).textFieldStyle(.plain).lineLimit(1...3)
                            .font(.system(size: 16)).padding(.horizontal, 20).padding(.vertical, 16)
                            .frame(minHeight: 52, alignment: .leading)
                            .background {
                                if theme == .day { RoundedRectangle(cornerRadius: 12).fill(.white) }
                                else { HomeSettingsCardSurface(radius: 12) }
                            }
                            .onChange(of: message) { message = String(message.prefix(HomeGreetingPreferences.messageLimit)) }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        caption("样式")
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                Text("字号")
                                Spacer(minLength: 0)
                                InlineProgressSlider(value: Binding(get: { fontSize - 12 }, set: { fontSize = min(28, max(12, ($0 + 12).rounded())) }),
                                    upperBound: 16, color: UIColor(theme.palette.accent),
                                    onEditingChanged: { if $0 { editingMessage = false } }, onEditingCancelled: {}, valueLabel: { "\(Int(($0 + 12).rounded()))pt" })
                                    .frame(maxWidth: 240).frame(height: 32).accessibilityLabel("台词字号")
                                    .accessibilityValue("\(Int(fontSize))pt")
                            }.font(.system(size: 16)).frame(minHeight: 52)
                            Divider()
                            HStack(spacing: 12) {
                                Text("位置")
                                Spacer(minLength: 0)
                                SettingsSegmentedControl(selection: $position, values: HomeGreetingPreferences.Position.allCases,
                                    title: { $0.title }, accessibilityTitle: { $0.title }, label: "台词位置", fontSize: 14)
                                    .frame(maxWidth: 240)
                            }.frame(minHeight: 52)
                            Divider()
                            HStack(spacing: 12) {
                                Text("对齐")
                                Spacer(minLength: 0)
                                SettingsSegmentedControl(selection: $alignment, values: HomeGreetingPreferences.TextAlignment.allCases,
                                    title: { $0.title }, accessibilityTitle: { $0.title }, label: "台词对齐", fontSize: 14,
                                    symbol: { $0.symbol })
                                    .frame(maxWidth: 240)
                            }.frame(minHeight: 52)
                        }.font(.system(size: 16)).padding(.horizontal, 20).homeGlass(radius: 12, showsFlowers: false)
                    }
                    if busy { ProgressView().frame(maxWidth: .infinity) }
                }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent).buttonStyle(.plain)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text("编辑问候").font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary) }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44) }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { PageActionSymbol(symbol: "checkmark", nightColor: .primary).frame(width: 44, height: 44) }
                        .accessibilityLabel("保存").disabled(busy || person == nil)
                }
            }
            .sheet(isPresented: $choosingPerson) {
                HomeGreetingPersonPicker(people: people, workTitles: workTitles, selection: $personID)
                    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            }
            .onChange(of: personID) {
                image = nil; defaultAdjustment = person?.photo?.adjustment ?? person?.builtinAdjustment; adjustedDefault = false
            }
            .sheet(isPresented: $choosingWorkImage) {
                GreetingWorkImages(works: works.filter { person?.workIDs.contains($0.id) == true }) { url in
                    Task {
                        busy = true
                        defer { busy = false }
                        do {
                            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
                            image = try await store(data)
                            adjustedDefault = false
                        } catch { self.error = "未能读取作品图片，请选择其他图片。" }
                    }
                }
            }
            .onDisappear {
                active = false
                for filename in created where filename != confirmedFilename {
                    if let url = try? HomeGreetingImage(filename: filename).url() { try? FileManager.default.removeItem(at: url) }
                }
            }
            .alert("未能保存图片", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    @ViewBuilder private var preview: some View {
        if let person {
            HomeGreetingCard(person: person, message: message.isEmpty ? "在这里预览你的台词" : message,
                layout: layout, image: image, fontSize: fontSize, position: position, messageAlignment: alignment, editsImage: true,
                editingAdjustment: Binding(get: { image?.adjustment }, set: { image?.adjustment = $0 }),
                defaultEditingAdjustment: Binding(get: { defaultAdjustment }, set: { defaultAdjustment = $0; adjustedDefault = true }), showsBorder: false, cornerRadius: 6)
                .disabled(busy)
        } else {
            Text("选择人物后预览问候").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                .frame(maxWidth: .infinity).frame(height: 218).homeGlass(radius: 12, showsFlowers: false)
        }
    }
    private func caption(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).frame(minHeight: 16)
    }
    private func store(_ data: Data) async throws -> HomeGreetingImage {
        let result = try await Task.detached(priority: .userInitiated) { try HomeGreetingImage.store(data) }.value
        guard active && !Task.isCancelled else {
            if let url = try? result.url() { try? FileManager.default.removeItem(at: url) }
            throw CancellationError()
        }
        created.insert(result.filename)
        return result
    }
    private func save() async {
        guard let person, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if image == nil && adjustedDefault {
                let sourceURL = person.photoURL ?? (person.silhouette == nil ? person.cover : nil)
                let asset = person.silhouette ?? PickSilhouette.short.rawValue
                let data = try await Task.detached(priority: .userInitiated) {
                    if let sourceURL { return try Data(contentsOf: sourceURL) }
                    guard let data = UIImage(named: asset)?.pngData() else { throw CocoaError(.fileReadCorruptFile) }
                    return data
                }.value
                var stored = try await store(data); stored.adjustment = defaultAdjustment; image = stored
            }
            guard active else { return }
            confirmedFilename = image?.filename
            onSave(.init(personID: person.id, message: message, image: image, fontSize: fontSize, styleID: styleID, position: position, alignment: alignment), layout)
            dismiss()
        } catch { self.error = "未能保存图片调整，请重试。" }
    }
}

private struct GreetingWorkImages: View {
    let works: [Work]
    let select: (URL) -> Void
    @State private var images: [HomeGreetingWorkImage] = []
    @State private var loading = true
    var body: some View {
        Group {
            if loading { ProgressView("正在查找作品图片") }
            else { HomeGreetingWorkImagePicker(images: images, select: select) }
        }.task {
            let folders = works.map { ($0.displayTitle, $0.mediaDirectory) }
            let result = await Task.detached(priority: .userInitiated) { HomeGreetingWorkImage.collect(folders) }.value
            guard !Task.isCancelled else { return }
            images = result; loading = false
        }
    }
}
