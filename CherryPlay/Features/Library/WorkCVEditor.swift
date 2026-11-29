import SwiftUI
import SwiftData

struct WorkCVEditor: View {
    let work: Work
    let overview: WorkOverview
    var body: some View { WorkContributorEditor(work: work, overview: overview, kind: .cv) }
}

struct WorkCircleEditor: View {
    let work: Work
    let overview: WorkOverview
    let onSaved: () -> Void
    var body: some View { WorkContributorEditor(work: work, overview: overview, kind: .circle, onSaved: onSaved) }
}

private struct WorkContributorEditor: View {
    let work: Work
    let overview: WorkOverview
    let kind: ContributorRenameStore.Kind
    var onSaved: () -> Void = {}
    private let expected: ContributorRenameStore.Input
    private let initial: WorkCV.EditingDraft
    private struct Contributor: Identifiable, Equatable {
        let id = UUID()
        let source: String?
        let isOriginal: Bool
        var name: String
    }
    private struct Editor: Identifiable {
        let id: UUID
        let choosesExisting: Bool
    }
    @State private var contributors: [Contributor]
    @State private var operation: Editor?
    @State private var allWorks = false
    @State private var restoring = false
    @State private var confirming = false
    @State private var plan: ContributorRenameStore.Plan?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(work: Work, overview: WorkOverview, kind: ContributorRenameStore.Kind, onSaved: @escaping () -> Void = {}) {
        self.work = work
        self.overview = overview
        self.kind = kind
        self.onSaved = onSaved
        expected = .init(work)
        let initial = kind == .cv ? WorkCV.editingDraft(overview: overview, customCV: work.customCV, customCVAliases: work.customCVAliases)
            : WorkCV.EditingDraft(rows: WorkCV.split(overview.effectiveFields["社团"] ?? "").map { .init(original: $0, name: $0) }, additions: "")
        self.initial = initial
        _contributors = State(initialValue: initial.rows.map { .init(source: $0.original, isOriginal: true, name: $0.name) }
            + WorkCV.split(initial.additions).map { .init(source: $0, isOriginal: false, name: $0) })
    }

    private var label: String { kind == .cv ? "CV" : "社团" }
    private var canSync: Bool {
        !restoring && contributors.contains { row in
            guard let source = row.source, !row.name.isEmpty else { return false }
            let old = row.isOriginal ? initial.rows.first { $0.original == source }?.name : source
            return old?.isEmpty == false && old != row.name
        }
    }

    var body: some View {
        LibraryNavigationStack {
            Form {
                Section("当前" + label) {
                    if restoring {
                        let names = kind == .cv ? WorkCV.names(overview: overview, customCV: nil) : WorkCV.split(overview.fields["社团"] ?? "")
                        Text(names.isEmpty ? "未填写" : names.joined(separator: "、"))
                    } else {
                        if contributors.allSatisfy({ $0.name.isEmpty }) { Text("未填写").foregroundStyle(theme.palette.secondaryText) }
                        ForEach(contributors.filter { !$0.name.isEmpty }) { row in
                            HStack {
                                Text(row.name)
                                Spacer()
                                Menu {
                                    Button("修改名称", systemImage: "pencil") { operation = Editor(id: row.id, choosesExisting: false) }
                                    Button("归入已有" + label, systemImage: "folder") { operation = Editor(id: row.id, choosesExisting: true) }
                                    Button("移除", systemImage: "minus.circle", role: .destructive) { change(row.id, to: "") }
                                } label: {
                                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                                }.accessibilityLabel("管理\(row.name)")
                            }
                        }
                    }
                }
                if canSync {
                    Section {
                        Toggle("同步修改其他含同名\(label)的作品", isOn: $allWorks)
                    }
                }
                Section {
                    VStack(spacing: 8) {
                        if !restoring {
                            Menu {
                                Button("填写名称", systemImage: "pencil") { operation = Editor(id: UUID(), choosesExisting: false) }
                                Button("选择已有" + label, systemImage: "folder") { operation = Editor(id: UUID(), choosesExisting: true) }
                            } label: {
                                WorkEditorSecondaryLabel("补充" + label, symbol: "plus.circle")
                            }
                        }
                        Button {
                            restoring.toggle()
                            allWorks = false
                        } label: {
                            WorkEditorSecondaryLabel(restoring ? "取消恢复原始" + label : "恢复原始" + label,
                                                     symbol: "arrow.counterclockwise.circle")
                        }
                    }.buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if task != nil { ProgressView("核对修改范围…") }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(task != nil)
            .textCase(nil).listSectionSpacing(16)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text("管理" + label).font(.headline).foregroundStyle(theme.palette.primaryText) }
                ToolbarItem(placement: .cancellationAction) {
                    Button { task?.cancel(); dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { prepare() } label: { PageActionSymbol(symbol: "checkmark") }
                        .accessibilityLabel("保存").disabled(task != nil)
                }
            }
            .sheet(item: $operation) { operation in
                let name = contributors.first { $0.id == operation.id }?.name ?? ""
                ContributorNamePicker(kind: kind, label: label, name: name, choosesExisting: operation.choosesExisting) {
                    change(operation.id, to: $0)
                }
            }
            .confirmationDialog("同步修改其他作品", isPresented: $confirming, titleVisibility: .visible) {
                Button("保存修改") { if let plan { save(plan) } }
                Button("取消", role: .cancel) {}
            } message: {
                if let plan {
                    Text("将同步修改其他 \(plan.related.count) 部作品。"
                        + (plan.skipped > 0 ? "另有 \(plan.skipped) 部作品资料无法读取。" : ""))
                }
            }
            .onDisappear { task?.cancel() }
        }
    }

    private func change(_ id: UUID, to name: String) {
        if let index = contributors.firstIndex(where: { $0.id == id }) {
            contributors[index].name = name
        } else if !contributors.contains(where: { $0.name == name }) {
            contributors.append(.init(source: nil, isOriginal: false, name: name))
        }
        if !canSync { allWorks = false }
    }

    private func prepare() {
        guard task == nil else { return }
        error = nil
        let rows = contributors.compactMap { row -> WorkCV.Draft? in
            guard row.isOriginal, let source = row.source else { return nil }
            return WorkCV.Draft(original: source, name: row.name)
        }
        let extra = contributors.filter { !$0.isOriginal && !$0.name.isEmpty }
        let renamed = Dictionary(uniqueKeysWithValues: extra.compactMap { row -> (String, String)? in
            guard let source = row.source, source != row.name else { return nil }
            return (source, row.name)
        })
        task = Task {
            defer { task = nil }
            do {
                let plan = try await ContributorRenameStore.prepare(kind: kind, source: work, expected: expected, rows: rows,
                    additions: extra.map(\.name).joined(separator: "、"), restoring: restoring, allWorks: allWorks && canSync,
                    context: context, sourceOverview: overview, renamedAdditions: renamed)
                try Task.checkCancellation()
                if plan.allWorks { self.plan = plan; confirming = true }
                else { save(plan) }
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }

    private func save(_ plan: ContributorRenameStore.Plan) {
        do { try ContributorRenameStore.apply(plan, context: context); onSaved(); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

struct ContributorNamePicker: View {
    let kind: ContributorRenameStore.Kind
    let label: String
    let name: String
    let choosesExisting: Bool
    let onSelect: (String) -> Void
    @State private var input = ""
    @State private var names: [String] = []
    @State private var loading = true
    @State private var loadError: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        LibraryNavigationStack {
            Form {
                if choosesExisting {
                    TextField("搜索" + label, text: $input).autocorrectionDisabled()
                    if loading { ProgressView() }
                    else if let loadError { Text(loadError).foregroundStyle(.red) }
                    else {
                        let matches = names.filter { input.isEmpty || $0.localizedStandardContains(input) }
                        if matches.isEmpty { Text("没有符合条件的" + label).foregroundStyle(theme.palette.secondaryText) }
                        ForEach(matches, id: \.self) { value in
                            Button(value) { select(value) }
                        }
                    }
                } else {
                    TextField(label + "名称", text: $input).autocorrectionDisabled()
                }
            }
            .scrollContentBackground(.hidden).background { AppAtmosphere() }.tint(theme.palette.accent)
            .navigationTitle(choosesExisting ? "选择已有" + label : (name.isEmpty ? "补充" + label : "修改名称"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消")
                }
                if !choosesExisting {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            if let value = WorkCV.split(input).first { select(value) }
                        } label: { PageActionSymbol(symbol: "checkmark") }
                            .accessibilityLabel("确定").disabled(WorkCV.split(input).count != 1)
                    }
                }
            }
            .task {
                guard choosesExisting else { input = name; return }
                do {
                    let works = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil }))
                    let snapshots = HomeGreetingCatalog.Snapshot.unique(works)
                    let result = await HomeGreetingCatalog.shared.load(snapshots, includingPeople: false, includingInformation: true)
                    guard !Task.isCancelled else { return }
                    let values = result.information.values.flatMap { $0.names(for: kind == .cv ? .actors : .circles) }
                    names = Set(values).subtracting([name]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                } catch { loadError = error.localizedDescription }
                loading = false
            }
        }
    }

    private func select(_ value: String) {
        onSelect(value)
        dismiss()
    }
}
