import SwiftUI

/// 明确选择旧记录、目标角色及本作写法，只向外层返回草稿。
struct WorkLegacyCVSheet: View {
    let records: [WorkLegacyCV.Record]
    let roles: [PickEntry]
    let options: [WorkRoleCV.Option]
    let names: [String]
    let onApply: (WorkLegacyCV.Choice) -> Void
    @State private var recordID = ""
    @State private var oldName = ""
    @State private var roleID = ""
    @State private var assignment: WorkRoleCV.Assignment?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    private var record: WorkLegacyCV.Record? { records.first { $0.id == recordID } }
    private var choice: WorkLegacyCV.Choice? {
        guard let record, record.names.contains(oldName), roles.contains(where: { $0.id == roleID }),
              let assignment else { return nil }
        let add = !options.contains { $0.assignment == assignment }
        guard !add || (!names.contains(oldName) && assignment == .added(oldName)) else { return nil }
        return WorkLegacyCV.Choice(record: record, oldName: oldName, roleID: roleID, assignment: assignment, addName: add)
    }
    var body: some View {
        LibraryNavigationStack {
            Form {
                Section("旧人物记录") {
                    Picker("人物", selection: $recordID) {
                        Text("请选择").tag("")
                        ForEach(records) { record in Text(record.name).tag(record.id) }
                    }
                    if let record {
                        Text(record.actor).font(.footnote).foregroundStyle(theme.palette.secondaryText)
                        if record.mergedInto != nil { Text("来自归并前的名片").font(.caption).foregroundStyle(theme.palette.secondaryText) }
                        Picker("旧 CV", selection: $oldName) {
                            Text("请选择一位").tag("")
                            ForEach(record.names, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                Section("本作品对应") {
                    Picker("角色", selection: $roleID) {
                        Text("请选择").tag("")
                        ForEach(roles) { Text($0.name).tag($0.id) }
                    }
                    Picker("本作 CV", selection: $assignment) {
                        Text("请选择").tag(Optional<WorkRoleCV.Assignment>.none)
                        ForEach(options) { Text($0.title).tag(Optional($0.assignment)) }
                        if !oldName.isEmpty, !names.contains(oldName) {
                            Text("补充：\(oldName)").tag(Optional(WorkRoleCV.Assignment.added(oldName)))
                        }
                    }
                }
                if let choice {
                    Section("加入草稿前核对") {
                        Text("\(choice.record.name) · \(choice.oldName)")
                        Text("对应角色：\(roles.first { $0.id == choice.roleID }?.name ?? "")")
                        Text(choice.addName ? "将补充本作 CV：\(choice.oldName)" : "本作 CV：\(options.first { $0.assignment == choice.assignment }?.title ?? "")")
                        Text("将替换该角色当前草稿对应，其他角色保留。旧名片记录保留。")
                            .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    }
                }
            }
            .tint(theme.palette.accent)
            .navigationTitle("核对旧人物 CV").navigationBarTitleDisplayMode(.inline)
            .onChange(of: recordID) { oldName = ""; assignment = nil }
            .onChange(of: oldName) { assignment = nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入草稿") { if let choice { onApply(choice); dismiss() } }.disabled(choice == nil)
                }
            }
        }
    }
}
