import SwiftUI
import SwiftData

/// 编辑草稿，保存后才更新首页；只引用现有人物，不改人物照片和资料。
struct HomeGreetingSettingsView: View {
    var initialEnabled: Bool? = nil
    var onSaved: ((Bool) -> Void)? = nil
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HomeGreetingPreferences.key) private var saved = ""
    @AppStorage(HomeGreetingPreferences.landscapeKey) private var savedLandscape = ""
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var draft = HomeGreetingPreferences()
    @State private var sources: [PickSource] = []
    @State private var automatic: [PickEntry] = []
    @State private var loading = true
    @State private var showsLoading = false
    @State private var loaded = false
    @State private var choosingFixedPerson = false
    @State private var previewRandomID = ""
    @State private var error: String?
    @State private var editingEntry: HomeGreetingPreferences.Entry?
    @State private var createdImages = Set<String>()

    @State private var people: [PickEntry] = []
    @State private var availableWidth: CGFloat = 320
    private var available: [HomeGreetingPreferences.Entry] { draft.available(in: Set(people.map(\.id))) }
    private var previewEntry: HomeGreetingPreferences.Entry? {
        let id = draft.source == .random ? previewRandomID : draft.fixedPersonID
        return available.first { $0.id == id }
    }
    private var canSave: Bool { draft.valid && (!draft.enabled || !loading && previewEntry != nil) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionCaption("显示设置")
                    VStack(spacing: 0) {
                        Toggle("显示人物问候", isOn: $draft.enabled)
                            .toggleStyle(SettingsCompactToggleStyle()).frame(minHeight: 52)
                        Divider()
                        HStack {
                            Text("显示方式")
                            Spacer()
                            SettingsSegmentedControl(selection: $draft.source, values: [.fixed, .random],
                                title: { $0 == .fixed ? "固定" : "随机" }, accessibilityTitle: { $0 == .fixed ? "固定" : "随机" },
                                label: "显示方式", fontSize: 14).frame(width: 156)
                        }.frame(minHeight: 52)
                        if draft.source == .fixed {
                            Divider()
                            HStack {
                                Text("固定样式")
                                Spacer(minLength: 8)
                                Button { choosingFixedPerson = true } label: {
                                    HStack(spacing: 6) {
                                        Text(draft.entries.firstIndex(where: { $0.id == draft.fixedPersonID }).map { styleTitle(draft.entries[$0], index: $0) } ?? "选择样式")
                                            .lineLimit(1)
                                        Image(systemName: "chevron.down").font(.caption2)
                                    }.frame(minHeight: 44)
                                }.disabled(draft.entries.isEmpty)
                                .background {
                                    ImmediateOptionPopover(isPresented: $choosingFixedPerson,
                                                           size: CGSize(width: fixedStyleWidth, height: min(CGFloat(draft.entries.count) * 44 + 12, 420))) {
                                        fixedStyleOptions.environment(\.appTheme, theme)
                                            .preferredColorScheme(theme == .night ? .dark : .light)
                                    }
                                }

                            }.frame(minHeight: 52)
                        }
                    }.padding(.horizontal, 20).homeGlass(radius: 12, showsFlowers: false)
                }
                Button {
                    editingEntry = .init(personID: "", message: "", styleID: UUID().uuidString, position: .right)
                } label: {
                    Text("添加样式").font(.system(size: 16))
                        .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.palette.accent, in: Capsule()).contentShape(Capsule())
                }.disabled(loading || !draft.canAddStyle || people.isEmpty)
                VStack(alignment: .leading, spacing: 8) {
                    sectionCaption("人物样式 · \(draft.entries.count)/8")
                    if showsLoading { ProgressView().frame(maxWidth: .infinity) }
                    if draft.entries.isEmpty && !loading {
                        Text("添加人物后，可编辑台词、字号、图片和台词位置。")
                            .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                            .background { HomeSettingsCardSurface(radius: 12) }
                    }
                    if draft.entries.count > HomeGreetingPreferences.styleLimit {
                        Text("旧样式已全部保留；少于8个后可继续添加。")
                            .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                    }
                    VStack(spacing: 8) {
                        ForEach(Array(draft.entries.enumerated()), id: \.element.id) { index, entry in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(styleTitle(entry, index: index))
                                        .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                    Text(entry.message.isEmpty ? "待编辑台词" : entry.message)
                                        .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                HStack(spacing: 0) {
                                    Button { editingEntry = entry } label: {
                                        styleActionSymbol("pencil")
                                    }.accessibilityLabel("编辑样式")
                                        .disabled(!people.contains(where: { $0.id == entry.personID }))
                                    Button(role: .destructive) { remove(entry.id) } label: {
                                        styleActionSymbol("minus.circle")
                                    }.accessibilityLabel("移除样式")
                                }.padding(.trailing, -10)
                            }.padding(.horizontal, 20).padding(.vertical, 12).background { HomeSettingsCardSurface(radius: 12) }
                        }
                    }.padding(8).background {
                        RoundedRectangle(cornerRadius: 24).fill(theme.palette.accent.opacity(0.045))
                    }
                }

            }
            .padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        .background { HomeAtmosphere() }
        .font(.system(size: 16)).buttonStyle(.plain)
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("人物问候").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44) }
                    .accessibilityLabel("取消")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: save) { PageActionSymbol(symbol: "checkmark", nightColor: .primary).frame(width: 44, height: 44) }
                    .accessibilityLabel("保存").disabled(!canSave)
            }
        }
        .onAppear {
            guard !loaded else { return }
            draft = .readForHome(saved, legacy: savedLandscape)
            if let initialEnabled { draft.enabled = initialEnabled }
            loaded = true
        }
        .onChange(of: available.map(\.personID), initial: true) {
            previewRandomID = draft.randomID(in: Set(people.map(\.id)), retaining: previewRandomID)
        }
        .sheet(item: $editingEntry) { entry in
            HomeGreetingImageEditor(person: people.first { $0.id == entry.personID }, entry: entry,
                                    layout: draft.layout, works: works, people: people) { editedEntry, _ in
                let savedNames = Set((HomeGreetingPreferences.read(saved).allConfiguredEntries + HomeGreetingPreferences.read(savedLandscape).allConfiguredEntries).compactMap { $0.image?.filename })
                if let filename = editedEntry.image?.filename, !savedNames.contains(filename) { createdImages.insert(filename) }
                if let index = draft.entries.firstIndex(where: { $0.id == entry.id }) {
                    draft.entries[index] = editedEntry
                } else if draft.canAddStyle {
                    draft.entries.append(editedEntry)
                    if draft.fixedPersonID.isEmpty { draft.fixedPersonID = editedEntry.id }
                }
            }
        }
        .onDisappear {
            let retained = Set((HomeGreetingPreferences.read(saved).allConfiguredEntries + HomeGreetingPreferences.read(savedLandscape).allConfiguredEntries + draft.allConfiguredEntries).compactMap { $0.image?.filename })
            for filename in createdImages where !retained.contains(filename) {
                if let url = try? HomeGreetingImage(filename: filename).url() { try? FileManager.default.removeItem(at: url) }
            }
        }
        .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
        .task(id: loading) {
            showsLoading = false
            guard loading else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard !Task.isCancelled, loading else { return }
            showsLoading = true
        }
        .task(id: works.map { HomeGreetingCatalog.Snapshot($0) }) {
            loading = true
            let snapshots = works.map { HomeGreetingCatalog.Snapshot($0) }
            let result = await HomeGreetingCatalog.shared.load(snapshots)
            guard !Task.isCancelled else { return }
            sources = result.sources; automatic = result.automatic
            rebuildPeople(); loading = false; showsLoading = false
        }
    }
    private func rebuildPeople() {
        let ids = Set(works.map(\.id))
        people = HomeGreetingPeopleCache.shared.entries(automatic: automatic, sources: sources, profiles: profiles)
            .filter { $0.workIDs.contains(where: ids.contains) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var fixedStyleWidth: CGFloat {
        let titles = draft.entries.enumerated().map { styleTitle($0.element, index: $0.offset) }
        return min(availableWidth - 40, max(160, (titles.map {
            ($0 as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .subheadline)]).width
        }.max() ?? 80) + 80))
    }
    private var fixedStyleOptions: some View {
        return CompactOptionPopover(rowCount: draft.entries.count, width: fixedStyleWidth) {
            ForEach(Array(draft.entries.enumerated()), id: \.element.id) { index, entry in
                CompactOptionRow(title: styleTitle(entry, index: index),
                                 selected: draft.fixedPersonID == entry.id, leadingCheck: true, singleLine: true) {
                    draft.fixedPersonID = entry.id; choosingFixedPerson = false
                }
            }
        }
    }
    private func styleActionSymbol(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: symbol == "pencil" ? 13 : 18, weight: .regular))
            .frame(width: 18, height: 18)
            .frame(width: 24, height: 24)
            .background(theme.palette.primaryText.opacity(0.06), in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
    private func sectionCaption(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            .frame(minHeight: 16).accessibilityAddTraits(.isHeader)
    }
    private func styleTitle(_ entry: HomeGreetingPreferences.Entry, index: Int) -> String {
        "\(index + 1) · " + (people.first { $0.id == entry.personID }?.name ?? "人物暂不可用")
    }
    private func remove(_ id: String) {
        draft.entries.removeAll { $0.id == id }
        if draft.fixedPersonID == id { draft.fixedPersonID = draft.entries.first?.id ?? "" }
    }
    private func save() {
        do {
            saved = try draft.encoded()
            onSaved?(draft.enabled)
            dismiss()
        }
        catch { self.error = "未能保存，请检查填写的内容。" }
    }
}
