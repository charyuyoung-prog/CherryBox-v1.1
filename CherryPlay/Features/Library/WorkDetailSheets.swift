import SwiftUI
import SwiftData

enum WorkDetailPanel: String, Identifiable {
    case introduction, management, information
    var id: String { rawValue }
}

/// 播放器只在打开面板时按作品身份读取文字档案。
struct WorkInformationSheet: View {
    @Query private var works: [Work]
    @State private var overview: WorkOverview?
    @Environment(\.dismiss) private var dismiss

    let showsNavigationHeader: Bool

    init(workID: UUID, showsNavigationHeader: Bool = true) {
        self.showsNavigationHeader = showsNavigationHeader
        _works = Query(filter: #Predicate<Work> { $0.id == workID })
    }

    var body: some View {
        if let work = works.first, !work.isDeleted {
            Group {
                if let overview {
                    WorkDetailSheet(work: work, panel: .information, overview: overview, showsNavigationHeader: showsNavigationHeader)
                } else {
                    ProgressView("正在读取作品资料…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: work.overviewArchive) {
                let archive = work.overviewArchive
                let loaded = await Task.detached(priority: .userInitiated) {
                    guard let metadata = WorkMetadataArchive.read(archive) else { return WorkOverview() }
                    return WorkOverview(importFallbackTitle: metadata.importFallbackTitle,
                                        fields: metadata.fields, userFields: metadata.userFields,
                                        synopsis: metadata.synopsis, characters: metadata.characters,
                                        appreciation: metadata.appreciation)
                }.value
                guard !Task.isCancelled else { return }
                overview = loaded
            }
        } else {
            LibraryNavigationStack {
                ContentUnavailableView("作品已不可用", systemImage: "doc.questionmark")
                    .navigationTitle("作品资料").navigationBarTitleDisplayMode(.inline)
                    .toolbar(showsNavigationHeader ? .visible : .hidden, for: .navigationBar)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                    }
            }
        }
    }
}

/// 只读作品资料与两类管理入口；作品名称只出现在详情封面卡。
struct WorkDetailSheet: View {
    let work: Work
    let panel: WorkDetailPanel
    let overview: WorkOverview
    var showsNavigationHeader = true
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.dismiss) private var dismiss
    var onRoleCreated: (PickEntry) -> Void = { _ in }
    @State private var createdRole: PickEntry?
    private enum Tab: String {
        case information = "基本信息", synopsis = "剧情简介", characters = "角色介绍", appreciation = "赏析"
    }
    @State private var tab: Tab = .information
    @State private var saveError: String?
    @State private var editsTitle = false
    @State private var editsBasic = false
    @State private var editsSynopsis = false
    @State private var editsCharacters = false
    @State private var editsAppreciation = false
    @State private var reviewsMetadata = false
    @State private var updatesArtwork = false
    @State private var managesCV = false
    @State private var managesCircles = false
    @State private var managesCharacters = false
    @State private var showsDLsiteDescription = false
    @State private var collectsDLsite = false
    @State private var applyingDLsite = false

    private var title: String {
        switch panel {
        case .information, .introduction: "作品资料"
        case .management: "资料编辑"
        }
    }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch panel {
                    case .information, .introduction:
                        readOnlyInformation
                    case .management: editing
                    }
                }.padding(20).frame(maxWidth: 750).frame(maxWidth: .infinity)
            }
            .background {
                if panel == .management { HomeAtmosphere() }
                else if showsNavigationHeader { AppAtmosphere() }
            }
            .foregroundStyle(theme.palette.primaryText)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar(showsNavigationHeader ? .automatic : .hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if panel == .management {
                    ToolbarItem(placement: .principal) {
                        Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: {
                            PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                        }.accessibilityLabel("关闭").disabled(applyingDLsite)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
            }
            .interactiveDismissDisabled(applyingDLsite)
            .overlay { if applyingDLsite { ProgressView("正在归档…").padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
            .onAppear { if panel == .introduction { tab = .synopsis } }
            .alert("未能保存", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("好", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "") }
            .sheet(isPresented: $managesCharacters, onDismiss: { if let createdRole { onRoleCreated(createdRole); dismiss() } }) {
                WorkCharacterManager(work: work, overview: overview) { createdRole = $0 }
            }
            .sheet(isPresented: $managesCircles) { WorkCircleEditor(work: work, overview: overview) { dismiss() } }
            .sheet(isPresented: $managesCV) { WorkCVEditor(work: work, overview: overview) }
            .sheet(isPresented: $reviewsMetadata) { WorkMetadataReviewSheet(work: work, overview: overview) { dismiss() } }
            .sheet(isPresented: $updatesArtwork) { WorkArtworkUpdateSheet(work: work, overview: overview) }
            .sheet(isPresented: $editsTitle) { WorkTitleEditor(work: work, overview: overview) }
            .sheet(isPresented: $editsBasic) { WorkBasicInfoEditor(work: work, overview: overview) { dismiss() } }
            .sheet(isPresented: $editsSynopsis) { WorkIntroductionEditor(work: work, overview: overview, kind: .synopsis) { dismiss() } }
            .sheet(isPresented: $editsCharacters) { WorkIntroductionEditor(work: work, overview: overview, kind: .characters) { dismiss() } }
            .sheet(isPresented: $editsAppreciation) { WorkIntroductionEditor(work: work, overview: overview, kind: .appreciation) { dismiss() } }
            .sheet(isPresented: $showsDLsiteDescription) {
                if let description = overview.dlsiteDescription {
                    DLsiteDescriptionSavedSheet(work: work, description: description) { dismiss() }
                }
            }
            .sheet(isPresented: $collectsDLsite) {
                DLsiteMetadataPicker(onApply: { draft, cover, images in
                    applyingDLsite = true
                    Task {
                        defer { applyingDLsite = false; WorkArtworkUpdateStore.discard(cover); images.values.forEach { WorkArtworkUpdateStore.discard($0) } }
                        do { try await DLsiteExistingWorkStore.apply(draft, cover: cover, images: images, work: work, hasCover: overview.cover != nil, context: modelContext); dismiss() }
                        catch { saveError = error.localizedDescription }
                    }
                }, roleNames: Array(Set(WorkIntroduction.characters(from: overview.characters).map(\.name)
                    + WorkIntroduction.characters(from: work.customCharacters ?? "").map(\.name))).sorted())
            }
        }.tint(theme.palette.accent)
    }

    @ViewBuilder private var readOnlyInformation: some View {
        let rows = visibleInformation
        let synopsis = (work.customSynopsis ?? overview.synopsis).trimmingCharacters(in: .whitespacesAndNewlines)
        let characters = WorkIntroduction.characters(from: work.customCharacters ?? overview.characters)
        let appreciation = overview.appreciation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let available: [Tab] = [
            rows.isEmpty ? nil : .information,
            synopsis.isEmpty ? nil : .synopsis,
            characters.isEmpty ? nil : .characters,
            appreciation.isEmpty ? nil : .appreciation
        ].compactMap { $0 }
        if let first = available.first {
            let current = available.contains(tab) ? tab : first
            if available.count > 1 {
                Picker("作品资料", selection: Binding(get: { current }, set: { tab = $0 })) {
                    ForEach(available, id: \.self) { item in Text(item.rawValue).tag(item) }
                }.pickerStyle(.segmented)
            }
            switch current {
            case .information: information(rows)
            case .synopsis: textCard(synopsis, title: available.count == 1 ? current.rawValue : nil)
            case .characters: characterCards(characters)
            case .appreciation: textCard(appreciation, title: available.count == 1 ? current.rawValue : nil)
            }
        }
    }

    private var visibleInformation: [(key: String, value: String)] {
        let fields = overview.effectiveFields
        return informationKeys(fields).compactMap { key in
            guard let value = field(key, fields: fields)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return (key, value)
        }
    }

    private func information(_ rows: [(key: String, value: String)]) -> some View {
        WorkDetailCard(title: nil) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(rows, id: \.key) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(row.key == DLsiteMetadataDraft.officialPriceField ? DLsiteMetadataDraft.officialPriceLabel : (row.key == "声优" ? "CV" : row.key)).foregroundStyle(theme.palette.secondaryText)
                        if row.key == "购入价", let price = PurchaseStatistics.price(overview.effectiveFields[row.key]) {
                            purchaseUnit.amountLine(price).textSelection(.enabled)
                        } else {
                            Text(row.value).textSelection(.enabled)
                        }
                    }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func textCard(_ text: String, title: String?) -> some View {
        WorkDetailCard(title: title) {
            Text(workNotes(text)).font(.subheadline).lineSpacing(5).textSelection(.enabled)
        }
    }

    private func informationKeys(_ fields: [String: String]) -> [String] {
        let defaults = ["标题", "销售平台", "车牌", "社团", "声优", "发售日", "更新日", "编剧", "插画", DLsiteMetadataDraft.officialPriceField, "购入价", "购入时间"]
        return defaults + fields.keys.filter { !defaults.contains($0) && !WorkInfoEditing.isLegacySeriesField($0) && !["发售日期", "购入日期", "CV", "聲優", "平台", "币种"].contains($0) }.sorted()
    }

    private func field(_ key: String, fields: [String: String]) -> String? {
        switch key {
        case "销售平台": fields["销售平台"] ?? fields["平台"] ?? (WorkSalesIdentity.resolve(fields: fields, platform: work.salesPlatform)?.platform == WorkSalesIdentity.dlsite ? "DLsite" : nil)
        case "标题": work.displayTitle(fallback: overview.importFallbackTitle ?? "")
        case "声优": WorkCV.names(overview: overview, customCV: work.customCV, customCVAliases: work.customCVAliases).joined(separator: "、")
        case "发售日": fields["发售日"] ?? fields["发售日期"]
        case "购入时间": fields["购入时间"] ?? fields["购入日期"]
        case DLsiteMetadataDraft.officialPriceField: fields[key].flatMap { Int($0) }.map { $0.formatted() + " pt" } ?? fields[key]
        case "购入价": PurchaseStatistics.price(fields[key]).map { purchaseUnit.money($0) } ?? fields[key]
        default: fields[key]
        }
    }

    private func characterCards(_ values: [WorkCharacter]) -> some View {
        ForEach(values) { character in
            WorkDetailCard(title: character.name) {
                let fields = character.fields.filter {
                    !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !WorkRoleAppearance.isClassificationField(label: $0.label, value: $0.value)
                }
                ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                    HStack(alignment: .top) {
                        Text(field.label).foregroundStyle(theme.palette.secondaryText)
                        Text(field.value).textSelection(.enabled)
                    }.font(.subheadline)
                }
                if !character.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(workNotes(character.description)).font(.subheadline).lineSpacing(5).textSelection(.enabled)
                }
            }
        }
    }

    private var editing: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            editingSection("作品资料") {
                action("编辑作品名称", "pencil") { editsTitle = true }
                Divider()
                action("更换作品封面", "photo") { updatesArtwork = true }
                Divider()
                action("编辑基本信息", "list.bullet.rectangle") { editsBasic = true }
                Divider()
                action("编辑剧情简介", "text.alignleft") { editsSynopsis = true }
                Divider()
                action("编辑角色介绍", "person.text.rectangle") { editsCharacters = true }
                Divider()
                action("编辑赏析", "text.quote") { editsAppreciation = true }
            }
            editingSection("社团、人物与 CV") {
                action("管理社团", "building.2") { managesCircles = true }
                Divider()
                action("管理 CV", "person.wave.2") { managesCV = true }
                Divider()
                action("管理角色", "person.2") { managesCharacters = true }
            }
            if overview.dlsiteDescription != nil {
                WorkEditorAction("整理已采集内容") { showsDLsiteDescription = true }
            }
            WorkEditorAction("从 DLsite 补充资料") { collectsDLsite = true }
            WorkEditorAction("从文件更新作品信息") { reviewsMetadata = true }
        }
    }

    private func editingSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: "", titleFont: .system(size: 13),
            contentInset: 20, showsTitleSymbol: false, contentVerticalInset: 0,
            titleHorizontalInset: 0, titleMinHeight: 16, radius: 12, content: content)
    }

    private func action(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SettingsIconLabel(title, symbol: symbol, spacing: 12, columnWidth: 18, iconSize: 18, iconWeight: .medium)
                    .font(.system(size: 16))
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(theme.palette.secondaryText).accessibilityHidden(true)
            }.frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

}

private func workNotes(_ text: String) -> AttributedString {
    let clean = text.replacingOccurrences(of: #"(?m)^#{1,6}\s+"#, with: "", options: .regularExpression)
    return (try? AttributedString(markdown: clean, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(clean)
}
