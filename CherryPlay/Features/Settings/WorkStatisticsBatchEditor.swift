import SwiftUI
import SwiftData

struct WorkStatisticsBatchEditor: View {
    private enum Field: String, CaseIterable, Identifiable {
        case circle = "社团", cv = "CV", price = "购入价", officialPrice = "DLsite原价", purchased = "购入日期", released = "发售日期"

        var id: Self { self }
        var key: String { self == .officialPrice ? DLsiteMetadataDraft.officialPriceField : WorkInfoEditing.key(rawValue) }
        var isDate: Bool { self == .purchased || self == .released }
        var contributor: ContributorRenameStore.Kind? {
            switch self {
            case .circle: .circle
            case .cv: .cv
            default: nil
            }
        }

        func currentValue(in row: WorkPickerRow) -> String {
            switch self {
            case .circle: row.circle
            case .cv: row.actors
            default: row.statisticsFields[key] ?? ""
            }
        }
    }

    @Query(filter: #Predicate<Work> { $0.trashedAt == nil && !$0.isHidden },
           sort: \Work.importedAt, order: .reverse) private var works: [Work]
    private let contributorKind: ContributorRenameStore.Kind?
    private let membershipName: String?
    @State private var initialMemberIDs: Set<UUID>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @State private var field: Field = .circle
    @State private var text = ""
    @State private var onlyMissing = false
    @State private var date = Date.now
    @State private var replaceExisting = false
    @State private var choosingExisting = false
    @State private var selected: Set<UUID> = []
    @State private var query = ""
    @State private var matches: [WorkPickerRow]?
    @State private var saving: Task<Void, Never>?
    @State private var result: String?

    init(contributorKind: ContributorRenameStore.Kind? = nil, membershipName: String? = nil, memberIDs: Set<UUID> = []) {
        self.contributorKind = contributorKind
        self.membershipName = membershipName
        _initialMemberIDs = State(initialValue: membershipName == nil ? [] : memberIDs)
        _field = State(initialValue: contributorKind == .cv ? .cv : .circle)
        _text = State(initialValue: membershipName ?? "")
        _selected = State(initialValue: membershipName == nil ? [] : memberIDs)
    }

    private var title: String {
        contributorKind == nil ? "资料快速填写" : "批量填写" + field.rawValue
    }

    private var candidates: [Work] {
        works
    }

    private var visibleRows: [WorkPickerRow]? {
        guard onlyMissing else { return matches }
        return matches?.filter { field.currentValue(in: $0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var value: String {
        field.isDate ? ListeningHistory.key(date) : text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let rows = visibleRows
        return List {
            editor
            Section {
                if rows == nil { ProgressView() }
                else if rows?.isEmpty == true { Text(onlyMissing && query.isEmpty ? "没有未填写的作品" : "没有匹配的作品") }
                ForEach((rows ?? []).movingToFront { selected.contains($0.id) }) { row in
                    workRow(row)
                }
            } header: {
                HStack {
                    Text("已选 \(selected.count) 部")
                    Spacer(minLength: 0)
                    Toggle("仅未填写", isOn: $onlyMissing)
                        .fixedSize()
                        .accessibilityLabel("仅显示未填写")
                    Button("全选") { selected.formUnion((rows ?? []).map(\.id)) }
                        .buttonStyle(.bordered).clipShape(Capsule())
                        .disabled(rows?.isEmpty != false)
                    Button("清空") { selected.removeAll() }
                        .buttonStyle(.bordered).clipShape(Capsule())
                        .disabled(selected.isEmpty)
                }
            }
        }
        .collectionManagementStyle(theme)
        .contentMargins(.top, 12, for: .scrollContent)
        .searchable(text: $query, prompt: WorkPickerRow.searchPrompt)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .prepareWorkPickerRows(works: candidates, query: $query, matches: $matches)
        .toolbar {
            if contributorKind != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("关闭")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { save() } label: { PageActionSymbol(symbol: "checkmark") }
                    .accessibilityLabel("保存")
                    .disabled((membershipName == nil ? selected.isEmpty || value.isEmpty : selected == initialMemberIDs) || saving != nil)
            }
        }
        .disabled(saving != nil)
        .onChange(of: field) {
            text = ""
            date = .now
            replaceExisting = false
            if onlyMissing { selected.removeAll() }
        }
        .onChange(of: onlyMissing) { _, enabled in
            if enabled && membershipName == nil { selected.removeAll() }
        }
        .onDisappear { saving?.cancel() }
        .sheet(isPresented: $choosingExisting) { [field, text = $text] in
            if let kind = field.contributor {
                ContributorNamePicker(kind: kind, label: field.rawValue, name: "", choosesExisting: true) { name in
                    text.wrappedValue = WorkCV.split(text.wrappedValue + "、" + name).joined(separator: "、")
                }
            }
        }
        .alert(title, isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(result ?? "")
        }
    }

    private var editor: some View {
        Section {
            if let membershipName {
                LabeledContent(field.rawValue, value: membershipName)
            } else {
                if contributorKind == nil {
                    Picker("填写项目", selection: $field) {
                        ForEach(Field.allCases) { field in Text(field.rawValue).tag(field) }
                    }
                }
                if field.isDate {
                    DatePicker(field.rawValue, selection: $date, displayedComponents: .date)
                } else {
                    TextField(field == .officialPrice ? "金额（pt）" : field.rawValue, text: $text)
                        .keyboardType(field == .officialPrice ? .numberPad : field == .price ? .decimalPad : .default)
                        .autocorrectionDisabled()
                }
                if field.contributor != nil {
                    Button { choosingExisting = true } label: {
                        WorkEditorSecondaryLabel("选择已有" + field.rawValue, symbol: "folder")
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                }
                Toggle("覆盖已有资料", isOn: $replaceExisting)
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            }
        } footer: {
            if membershipName != nil {
                Text("勾选加入，取消勾选移除。其他CV和社团保留，点保存后统一生效。")
                    .font(.footnote).foregroundStyle(theme.palette.secondaryText)
            } else if field.contributor != nil {
                Text(replaceExisting ? "所选作品的名单会替换为这次填写的名称。多个名称用「、」分隔。"
                     : "名称会追加到已有名单，多个名称用「、」分隔。")
                    .font(.footnote)
                    .foregroundStyle(theme.palette.secondaryText)
            }
        }
    }

    private func workRow(_ row: WorkPickerRow) -> some View {
        let current = field.currentValue(in: row)
        let checked = selected.contains(row.id)
        return Button {
            if !selected.insert(row.id).inserted { selected.remove(row.id) }
        } label: {
            HStack(spacing: 10) {
                CollectionWorkLabel(title: row.title, cover: row.cover, actors: current.isEmpty ? "未填写" : (field == .officialPrice ? current + " pt" : current))
                CollectionSelectionMark(selected: checked)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func save() {
        let ids = membershipName == nil ? selected : selected.symmetricDifference(initialMemberIDs)
        let inputs = candidates.filter { ids.contains($0.id) && !$0.isDeleted }.map(ContributorRenameStore.Input.init)
        guard inputs.count == ids.count else {
            result = "部分作品已变化，请重新选择。"
            return
        }
        let selectedIDs = selected
        let target = field
        let newValue = value
        let overwrite = replaceExisting
        saving = Task { @MainActor in
            defer { saving = nil }
            do {
                let updated: Int
                if let membershipName, let kind = target.contributor {
                    let plan = try await ContributorRenameStore.prepareMembership(kind: kind, inputs: inputs,
                        name: membershipName, selectedIDs: selectedIDs)
                    try ContributorRenameStore.applyBatch(plan, context: context)
                    dismiss()
                    return
                } else if let kind = target.contributor {
                    let plan = try await ContributorRenameStore.prepareBatch(kind: kind, inputs: inputs, additions: newValue, replaceExisting: overwrite)
                    try ContributorRenameStore.applyBatch(plan, context: context)
                    updated = plan.changes.count
                } else {
                    updated = try await WorkInfoEditing.saveStatisticsBatch(key: target.key, value: newValue,
                                                                           replaceExisting: overwrite, inputs: inputs, in: context)
                }
                selected.removeAll()
                result = "已更新 \(updated) 部作品，跳过 \(inputs.count - updated) 部。"
            } catch is CancellationError {
            } catch {
                result = error.localizedDescription
            }
        }
    }
}
