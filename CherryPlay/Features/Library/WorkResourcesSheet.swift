import SwiftUI

/// 管理来源关联与单作品导出。
struct WorkResourcesSheet: View {
    let work: Work
    var onChanged: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var exportMode: WorkCompleteExportSheet.Mode?
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    SettingsSection("关联资源", symbol: "folder", solid: true) {
                        VStack(spacing: 0) {
                            NavigationLink { LibraryInventoryView(targetWork: work) } label: { row("重新扫描", symbol: "arrow.triangle.2.circlepath") }
                            if !work.usesOpenList {
                                Divider()
                                NavigationLink { WorkFolderAssociationSheet(work: work, onSaved: onChanged) } label: { row("重新关联文件夹", symbol: "folder.badge.plus") }
                            }
                        }
                    }
                    SettingsSection("导出", symbol: "square.and.arrow.up", solid: true) {
                        Button { exportMode = .complete } label: { row("导出完整作品", symbol: "archivebox") }
                            .accessibilityIdentifier("work.export.complete")
                        Divider()
                        Button { exportMode = .archive } label: { row("导出当前作品档案", symbol: "square.and.arrow.up") }
                    }.buttonStyle(.plain)
                }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity).playbackContentPadding()
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .sheet(item: $exportMode) { WorkCompleteExportSheet(work: work, mode: $0) }
                .navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { Text("资源管理").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText) }
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }.accessibilityLabel("关闭")
                    }
                }
        }
    }
    private func row(_ text: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 18)
            Text(text).font(.subheadline); Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.palette.secondaryText)
        }.frame(minHeight: 52).contentShape(Rectangle())
    }
}
