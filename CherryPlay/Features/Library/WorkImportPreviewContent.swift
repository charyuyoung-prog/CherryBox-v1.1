import SwiftUI

/// 只展示核对资料及已有档案选项，导入决定仍由协调器处理。
struct WorkImportPreviewContent: View {
    @Bindable var importer: ImportCoordinator
    let preview: ZIPImportPreview
    let archiveOnly: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    heading("待导入作品")
                    VStack(alignment: .leading, spacing: 12) {
                        Text(preview.title).font(.system(size: 16))
                        Text(preview.identity.map { "DLsite · " + $0.code } ?? (preview.code.isEmpty ? "尚未填写车牌" : "车牌 · " + preview.code))
                            .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                        if preview.overview.importFallbackTitle != nil { note("临时名称") }
                        if preview.overview.codeFromFilename == true { note("车牌来自文件名") }
                        if importer.isImportingMetadata || preview.audioFileCount == 0 { note("纯档案") }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                        .background { HomeSettingsCardSurface(radius: 12) }
                }
                if !importer.candidates.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        heading("已有档案 · \(importer.candidates.count) 份")
                        ForEach(importer.candidates, id: \.id) { work in
                            VStack(alignment: .leading, spacing: 12) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(work.displayTitle).font(.system(size: 16))
                                    note(work.importedAt.formatted(date: .abbreviated, time: .standard))
                                    if work.trashedAt != nil { note("回收站") }
                                    else if work.isHidden { note("已隐藏") }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                secondaryButton("打开已有档案") { importer.chooseExisting(work.id) }
                                    .disabled(work.trashedAt != nil)
                                if !importer.isImportingMetadata, !archiveOnly, preview.audioFileCount > 0, WorkZIPArchiveStore.isEmpty(work) {
                                    secondaryButton("沿用此档案并导入媒体") { importer.chooseExisting(work.id, importMedia: true) }
                                } else if !importer.isImportingMetadata, !archiveOnly, preview.audioFileCount > 0, work.trashedAt == nil {
                                    note("要更新已有故事的音频，请先在「文件」App 解压。再打开故事的「资源管理」，重新扫描当前文件夹或重新关联解压后的文件夹。")
                                }
                            }.padding(20).background { HomeSettingsCardSurface(radius: 12) }
                        }

                    }
                }
                Button { importer.chooseNew(archiveOnly: preview.audioFileCount == 0) } label: {
                    Text(importer.candidates.isEmpty ? (archiveOnly || preview.audioFileCount == 0 ? "仅建立作品档案" : "导入为新作品") : "另建一份作品档案")
                        .font(.system(size: 16)).foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(theme.palette.accent, in: Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("workimport.create")
            }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
    }
    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).frame(height: 16)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).fixedSize(horizontal: false, vertical: true)
    }
    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13)).frame(maxWidth: .infinity).frame(minHeight: 40)
                .background(theme.palette.accent.opacity(0.10), in: Capsule())
        }.buttonStyle(.plain)
    }
}
