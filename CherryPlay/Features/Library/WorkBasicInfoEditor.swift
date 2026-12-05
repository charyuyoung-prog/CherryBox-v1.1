import SwiftUI
import SwiftData

struct WorkBasicInfoEditor: View {
    let work: Work
    let overview: WorkOverview
    let onSaved: () -> Void
    private let expectedArchive: Data?
    private let originalRows: [WorkInfoRow]
    @State private var rows: [WorkInfoRow]
    @State private var restoring = false
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    init(work: Work, overview: WorkOverview, onSaved: @escaping () -> Void) {
        self.work = work; self.overview = overview; self.onSaved = onSaved
        expectedArchive = work.overviewArchive
        _rows = State(initialValue: WorkInfoEditing.rows(overview))
        var original = overview
        original.userFields = nil
        originalRows = WorkInfoEditing.rows(original)
    }
    private func isDate(_ name: String) -> Bool {
        ["发售日", "更新日", "购入时间"].contains(WorkInfoEditing.key(name))
    }

    private func valuePlaceholder(_ name: String) -> String {
        if WorkInfoEditing.key(name) == DLsiteMetadataDraft.officialPriceField { return "金额（pt）" }
        if WorkInfoEditing.key(name) == "购入价" { return "金额（\(purchaseUnit.code)）" }
        return isDate(name) ? "日期：年-月-日" : "项目内容"
    }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ForEach($rows) { $row in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("项目名称", text: $row.name)
                                .font(.headline.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                                .padding(.horizontal, 4).accessibilityLabel("项目名称")
                            CompactEditorGroup {
                                HStack(alignment: .center, spacing: 8) {
                                    TextField(valuePlaceholder(row.name), text: $row.value, axis: .vertical)
                                        .keyboardType(WorkInfoEditing.key(row.name) == DLsiteMetadataDraft.officialPriceField ? .numberPad : .default)
                                        .lineLimit(1...5).accessibilityLabel("\(row.name)内容")
                                    Button(role: .destructive) {
                                        rows.removeAll { $0.id == row.id }; restoring = false
                                    } label: { Image(systemName: "minus.circle").frame(width: 44, height: 32) }
                                        .buttonStyle(.plain).accessibilityLabel("移除\(row.name)")
                                }
                                if isDate(row.name) {
                                    Divider()
                                    DisclosureGroup("日历选择") {
                                        DatePicker("日期", selection: Binding(
                                            get: { WorkInfoEditing.date(row.value) ?? Date() },
                                            set: { row.value = WorkInfoEditing.dateText($0); restoring = false }
                                        ), displayedComponents: .date)
                                            .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
                                            .environment(\.locale, Locale(identifier: "zh_CN"))
                                    }
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("操作").font(.headline.weight(.semibold))
                            .foregroundStyle(theme.palette.secondaryText).accessibilityAddTraits(.isHeader)
                        Menu {
                            ForEach(WorkInfoEditing.defaults, id: \.self) { name in
                                let label = name == DLsiteMetadataDraft.officialPriceField ? DLsiteMetadataDraft.officialPriceLabel : name
                                Button(label == "购入时间" ? "购入日期" : label) {
                                    rows.append(WorkInfoRow(name: label, value: "")); restoring = false
                                }
                                    .disabled(rows.contains { WorkInfoEditing.key($0.name) == name })
                            }
                        } label: { WorkEditorSecondaryLabel("添加默认项目", symbol: "plus.circle") }
                            .buttonStyle(.plain)
                        Button { rows.append(WorkInfoRow(name: "", value: "")); restoring = false } label: {
                            WorkEditorSecondaryLabel("添加自定义项目", symbol: "plus.circle")
                        }.buttonStyle(.plain)
                        Button {
                            rows = originalRows; restoring = true
                        } label: {
                            WorkEditorSecondaryLabel("恢复原始基本信息", symbol: "arrow.counterclockwise.circle")
                        }.buttonStyle(.plain)
                    }.foregroundStyle(theme.palette.accent)
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                }.padding(.horizontal, 20).padding(.vertical, 12)
                    .frame(maxWidth: 750).frame(maxWidth: .infinity)
            }.font(.system(size: 16))
                .scrollDismissesKeyboard(.interactively).background { HomeAtmosphere() }
                .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationBarTitleDisplayMode(.inline)
                .onChange(of: rows.map { $0.name + "\u{0}" + $0.value }) {
                    if rows.map({ $0.name + "\u{0}" + $0.value }) != originalRows.map({ $0.name + "\u{0}" + $0.value }) { restoring = false }
                }
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text("编辑基本信息").font(.system(size: 20, weight: .semibold)).foregroundStyle(theme.palette.primaryText)
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            do {
                                try WorkInfoEditing.save(rows, work: work, overview: overview, expectedArchive: expectedArchive,
                                    restoring: restoring, in: context)
                                onSaved(); dismiss()
                            } catch { self.error = error.localizedDescription }
                        } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("保存")
                    }
                }
        }
    }
}
