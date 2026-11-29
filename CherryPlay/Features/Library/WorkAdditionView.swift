import SwiftUI
import UniformTypeIdentifiers

/// 作品页与设定共用的正式添加入口，渠道直接调用现有导入流程。
struct WorkAdditionView: View {
    let onClose: () -> Void
    let onManual: () -> Void
    @Environment(\.showHome) private var showHome
    @Environment(\.appTheme) private var theme
    @State private var exportingTemplate = false
    @State private var exportError: String?
    private let templateDocument = WorkFolderTemplateDocument(text: WorkMetadataText.template)
    @ScaledMetric(relativeTo: .body) private var rowHeight = 52.0
    @ScaledMetric(relativeTo: .body) private var iconWidth = 18.0
    @ScaledMetric(relativeTo: .footnote) private var cardSpacing = 48.0
    @ScaledMetric(relativeTo: .footnote) private var captionHeight = 16.0
    @ScaledMetric(relativeTo: .footnote) private var captionSpacing = 8.0

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: max(0, cardSpacing - captionHeight - captionSpacing)) {
                    section("导入作品") {
                        NavigationLink {
                            PendingWorkScanView(archiveOnly: false)
                        } label: { row("扫描资料库", symbol: "folder") }
                            .accessibilityIdentifier("addition.mediaScan")
                        Divider()
                        NavigationLink { [onClose, showHome] in OpenListConnectionView(onImportFinished: { onClose(); showHome() }) } label: { row("从 OpenList 导入", symbol: "cloud") }
                            .accessibilityIdentifier("addition.cloud")
                    }
                    section("仅建立档案") {
                        Button(action: onManual) { row("手动填写 / DLsite", symbol: "square.and.pencil") }
                            .accessibilityIdentifier("addition.manual")
                        Divider()
                        NavigationLink {
                            PendingWorkScanView(archiveOnly: true)
                        } label: { row("扫描资料库（不导入媒体）", symbol: "doc.text.magnifyingglass") }
                            .accessibilityIdentifier("addition.archiveScan")
                    }
                    WorkEditorAction("导出标准文件夹模板") { exportingTemplate = true }
                        .accessibilityIdentifier("addition.exportTemplate")
                }
                .frame(maxWidth: 640, alignment: .leading).padding(20).frame(maxWidth: .infinity)
            }
            .background { HomeAtmosphere() }
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("添加作品").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                    }.accessibilityLabel("返回").accessibilityIdentifier("addition.close")
                }
            }
        }
        .buttonStyle(.plain).foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .fileExporter(isPresented: $exportingTemplate, document: templateDocument,
                      contentType: .folder, defaultFilename: "作品文件夹模板") { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        .alert("未能导出模板", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("好", role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: "", titleFont: .system(size: 13, weight: .regular),
            titleSpacing: captionSpacing, contentInset: 20, showsTitleSymbol: false,
            contentVerticalInset: 0, titleHorizontalInset: 0, titleMinHeight: captionHeight, radius: 12, content: content)
    }

    private func row(_ title: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            SettingsIconLabel(title, symbol: symbol, spacing: 12, columnWidth: iconWidth, iconSize: iconWidth, iconWeight: .medium)
                .font(.system(size: 16, weight: .regular))
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                .accessibilityHidden(true)
        }.frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading).contentShape(Rectangle())
    }

}

/// 添加作品与资料编辑共用的独立操作按钮。
struct WorkEditorAction: View {
    let title: String
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 16, weight: .regular))
                .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(theme.palette.accent, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}

/// 资料编辑中的次要操作沿用淡色胶囊，可用于按钮和菜单入口。
struct WorkEditorSecondaryLabel: View {
    let title: String
    let symbol: String?
    @Environment(\.appTheme) private var theme

    init(_ title: String, symbol: String? = nil) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Group {
            if let symbol { Label(title, systemImage: symbol) }
            else { Text(title) }
        }
        .font(.system(size: 16, weight: .regular))
        .foregroundStyle(theme.palette.accent)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(theme.palette.accent.opacity(0.10), in: Capsule())
        .contentShape(Capsule())
    }
}
