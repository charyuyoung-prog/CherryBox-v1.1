import SwiftUI
import SwiftData

/// 编辑本作品已识别及关联手动角色的 CV 对应；选择保留为草稿，保存一次写入。
struct WorkRoleCVEditor: View {
    let work: Work
    let overview: WorkOverview
    let focusRoleID: String?
    @State private var choosingRole: String?
    private let expectedArchive: Data?
    private let expectedCV: String?
    private let expectedAliases: Data?
    private let expectedRoles: Data?
    @State private var assignments: [String: WorkRoleCV.Assignment]
    @State private var error: String?
    @State private var restored = false
    @State private var legacyChoices: [String: WorkLegacyCV.Choice] = [:]
    @State private var reviewsLegacy = false
    @State private var expectedManualIDs: Set<String>?
    @Query private var profiles: [PickProfile]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(work: Work, overview: WorkOverview, focusRoleID: String? = nil) {
        self.work = work; self.overview = overview
        self.focusRoleID = focusRoleID
        expectedArchive = work.overviewArchive; expectedCV = work.customCV
        expectedAliases = work.customCVAliases; expectedRoles = work.customRoleCVs
        _assignments = State(initialValue: WorkRoleCV.read(work.customRoleCVs))
    }
    private func choose(_ assignment: WorkRoleCV.Assignment?, for id: String) {
        assignments[id] = assignment; legacyChoices[id] = nil; choosingRole = nil
    }

    private var roles: [PickEntry] {
        PickCatalog.build([PickSource(id: work.id, overview: overview, customCV: expectedCV, customCVAliases: expectedAliases)])
            + WorkRoleCVStore.manualRoles(for: work, overview: overview, profiles: profiles)
    }
    private var options: [WorkRoleCV.Option] {
        WorkRoleCV.options(overview: overview, customCV: expectedCV, aliases: expectedAliases)
    }
    private var legacyRecords: [WorkLegacyCV.Record] {
        WorkLegacyCV.records(for: work, overview: overview, profiles: profiles)
    }
    var body: some View {
        let roles = self.roles
        let options = self.options
        let legacyRecords = self.legacyRecords
        let orderedLegacyChoices = roles.compactMap { legacyChoices[$0.id] }
        let draftCV = WorkLegacyCV.proposedCV(orderedLegacyChoices, overview: overview, customCV: expectedCV, customCVAliases: expectedAliases)
        let hasFocus = focusRoleID.map { id in roles.contains { $0.id == id } } ?? false
        return LibraryNavigationStack {
            Form {
                Section {
                    ForEach(roles.filter { !hasFocus || $0.id == focusRoleID }) { role in
                        VStack(alignment: .leading, spacing: 6) {
                            Button { choosingRole = role.id } label: {
                                HStack(spacing: 8) {
                                    Text(role.id.hasPrefix("manual:") ? "\(role.name)（手动角色）" : role.name)
                                    Spacer(minLength: 8)
                                    Text(assignments[role.id].map { WorkRoleCV.actor($0, overview: overview, customCV: draftCV, aliases: expectedAliases) } ?? "跟随资料对应")
                                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                                    Image(systemName: "chevron.down").font(.caption2)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .popover(isPresented: Binding(get: { choosingRole == role.id }, set: { if !$0 { choosingRole = nil } })) {
                                CompactOptionPopover(rowCount: options.count + 3, width: 180) {
                                    CompactOptionRow(title: "跟随资料对应", selected: assignments[role.id] == nil) { choose(nil, for: role.id) }
                                    CompactOptionRow(title: "未确定", selected: assignments[role.id] == .unknown) { choose(.unknown, for: role.id) }
                                    ForEach(options) { option in
                                        CompactOptionRow(title: option.title, selected: assignments[role.id] == option.assignment) { choose(option.assignment, for: role.id) }
                                    }
                                    if let old = assignments[role.id], old != .unknown, !options.contains(where: { $0.assignment == old }) {
                                        CompactOptionRow(title: "已保存对应（请核对）", selected: true) { choosingRole = nil }
                                    }
                                }
                            }
                            Text("资料对应：\(role.actor.isEmpty ? "未确定" : role.actor)")
                                .font(.caption).foregroundStyle(theme.palette.secondaryText)
                        }.padding(.vertical, 4)
                    }
                    if roles.isEmpty { Text("本作品尚无角色，请先管理关联角色或核对作品资料。") }
                } header: { Text("本作品角色") }
                    .listRowBackground(theme.editorSurface)
                if !legacyRecords.isEmpty {
                    Section {
                        Button("核对旧人物 CV") { reviewsLegacy = true }.disabled(roles.isEmpty)
                        ForEach(roles.filter { legacyChoices[$0.id] != nil }) { role in
                            if let choice = legacyChoices[role.id] {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("\(role.name) → \(WorkRoleCV.actor(choice.assignment, overview: overview, customCV: draftCV, aliases: expectedAliases))")
                                    Text("旧记录：\(choice.record.name) · \(choice.oldName)\(choice.addName ? "（补充到本作 CV）" : "")")
                                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                                    Button("取消此迁移") { legacyChoices[role.id] = nil; assignments[role.id] = nil }
                                        .font(.footnote)
                                }
                            }
                        }
                    } header: { Text("旧 CV 核对") } footer: {
                        Text("加入后仍是草稿，本页保存才生效。旧名片记录保留；取消此迁移会让该角色跟随资料对应。")
                    }
                }
                Section {
                    Button(focusRoleID == nil ? "恢复全部资料对应" : "恢复此角色资料对应") {
                        if let focusRoleID { assignments[focusRoleID] = nil; legacyChoices[focusRoleID] = nil }
                        else { assignments = [:]; legacyChoices = [:]; restored = true }
                    }
                }.listRowBackground(theme.editorSurface)
                if options.isEmpty { Section { Text("本作品尚无可用 CV，请先编辑作品 CV。").font(.footnote) } }
                if let data = expectedRoles, !WorkRoleCV.valid(data) {
                    Section { Text("旧对应记录无法读取。可取消保留，或恢复全部资料对应后保存。").foregroundStyle(.red) }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .font(.subheadline).scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .navigationTitle("角色 CV 对应").navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if expectedManualIDs == nil {
                    expectedManualIDs = Set(WorkRoleCVStore.manualRoles(for: work, overview: overview, profiles: profiles).map(\.id))
                }
            }
            .sheet(isPresented: $reviewsLegacy) {
                WorkLegacyCVSheet(records: legacyRecords, roles: roles, options: options,
                    names: WorkCV.names(overview: overview, customCV: expectedCV, customCVAliases: expectedAliases)) { choice in
                    legacyChoices[choice.roleID] = choice
                    assignments[choice.roleID] = choice.assignment
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try WorkRoleCVStore.save(assignments, for: work, overview: overview,
                                expectedArchive: expectedArchive, expectedCV: expectedCV, expectedAliases: expectedAliases,
                                expectedRoles: expectedRoles, resetInvalid: restored,
                                legacyChoices: orderedLegacyChoices, expectedManualIDs: expectedManualIDs, in: context)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(expectedManualIDs == nil)
                }
            }
        }
    }
}
