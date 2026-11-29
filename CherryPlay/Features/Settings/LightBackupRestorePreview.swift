import SwiftUI
import SwiftData

struct LightBackupRestorePreview: View {
    @Bindable var backup: BackupCoordinator
    let plan: LightBackupRestore.Plan
    let context: ModelContext
    let player: PlaybackStore
    @Environment(\.appTheme) private var theme
    @State private var confirmsChanges = false
    @State private var confirmsConflicts = false
    var body: some View {
        LibraryNavigationStack {
            List {
                Section("恢复方式") {
                    Picker("选择方式", selection: Binding(get: { backup.lightMode }, set: {
                        confirmsChanges = false; confirmsConflicts = false
                        backup.changeLightMode($0, context: context)
                    })) { ForEach(LightBackupRestore.Mode.allCases) { Text($0.rawValue).tag($0) } }
                    Text(plan.mode == .replace ? "整份档案以备份为准，作为新的一份使用。原音视频文件保留，之后可重新关联。" : "根据整份备份更新现有档案：新增、更新，并删除备份中已不存在的整理项。已有作品的媒体位置保留。")
                        .font(.subheadline)
                }.listRowBackground(theme.editorSurface)
                Section("本次改动") {
                    Text(plan.summary)
                    Text("备份时间：\(plan.manifest.createdAt.formatted(date: .abbreviated, time: .shortened))")
                    Text("包含必要图片，不包含音视频。恢复也会同步备份中的设置。")
                        .font(.caption)
                    Toggle("确认按以上方式恢复，包括列出的删除", isOn: $confirmsChanges)
                }.listRowBackground(theme.editorSurface)
                if !plan.conflicts.isEmpty {
                    Section("重名或已有资料 · 二次确认") {
                        ForEach(plan.conflicts, id: \.self) { Text($0).font(.subheadline) }
                        Text("确认后使用备份中的内容；相同名称不会擅自合并成一条记录。")
                            .font(.caption)
                        Toggle("已核对冲突，确认更新以上资料或图片", isOn: $confirmsConflicts)
                    }.listRowBackground(theme.editorSurface)
                }
            }
            .font(.subheadline).scrollContentBackground(.hidden).background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("轻量档案恢复").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { backup.discard() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("恢复") { Task { await backup.restore(context: context, player: player) } }
                        .disabled(!confirmsChanges || (!plan.conflicts.isEmpty && !confirmsConflicts))
                }
            }
        }
    }
}
