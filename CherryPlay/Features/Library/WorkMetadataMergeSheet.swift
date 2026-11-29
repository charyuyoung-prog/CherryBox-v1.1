import SwiftUI
import SwiftData

struct WorkMetadataMergeSheet: View {
    let sourceID: UUID
    let onTrashSource: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var targets: [LibraryMetadataShare.Target] = []
    @State private var source: LibraryMetadataShare.Story?
    @State private var sourceCode = ""
    @State private var target: LibraryMetadataShare.Target?
    @State private var options: [Option] = []
    @State private var selected: Set<LibraryMetadataShare.StoryField> = []
    @State private var query = ""
    @State private var loading = true
    @State private var error: String?
    @State private var saved = false

    private struct Option: Identifiable {
        let field: LibraryMetadataShare.StoryField
        let text: String
        var id: LibraryMetadataShare.StoryField { field }
    }

    var body: some View {
        LibraryNavigationStack {
            List {
                if let source {
                    Section {
                        LabeledContent("资料来源") { workLabel(source.title, code: sourceCode) }
                        if let target {
                            LabeledContent("接收作品") { workLabel(target.title, code: target.code) }
                        }
                    }.listRowBackground(rowBackground)
                    if target != nil {
                        Section("选择要归并的资料") {
                            ForEach(options) { option in
                                Toggle(isOn: Binding(get: { selected.contains(option.field) }, set: { enabled in
                                    if enabled { selected.insert(option.field) } else { selected.remove(option.field) }
                                })) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(option.field.rawValue)
                                        Text(option.text).workNamePrivacy(applies: option.field == .title)
                                            .font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(3)
                                    }
                                }
                            }
                            Text("勾选的资料会写入接收作品。归并后可选择保留当前故事或移入回收站。")
                                .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                        }.listRowBackground(rowBackground)
                    } else {
                        Section {
                            Label {
                                TextField("搜索作品名或编号", text: $query)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                            } icon: {
                                Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                            }
                        }.listRowBackground(rowBackground)
                        Section("选择接收作品") {
                            let matches = targets.filter {
                                query.isEmpty || $0.title.localizedStandardContains(query) || $0.code.localizedStandardContains(query)
                            }
                            ForEach(matches) { item in
                                Button {
                                    target = item
                                    error = nil
                                } label: {
                                    workLabel(item.title, code: item.code)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                            if matches.isEmpty { Text(query.isEmpty ? "没有可归并的作品" : "没有找到作品") }
                        }.listRowBackground(rowBackground)
                    }
                } else if loading { ProgressView("正在读取作品…") }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .listStyle(.insetGrouped).listSectionSpacing(16).textCase(nil).font(.subheadline)
            .contentMargins(.top, 12, for: .scrollContent)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .navigationTitle("归并作品").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if target != nil {
                        Button("上一步") { target = nil; selected = []; error = nil }
                        Button("归并") { merge() }.disabled(selected.isEmpty)
                    }
                }
            }
            .alert("已归并所选资料", isPresented: $saved) {
                Button("保留当前故事", role: .cancel) { dismiss() }
                Button("移入回收站", role: .destructive) {
                    onTrashSource()
                    dismiss()
                }
            } message: {
                Text("是否将提供资料的当前故事移入回收站？源文件会保留。")
            }
            .task { prepare() }
        }
    }

    private var rowBackground: Color { theme.editorSurface }

    private func workLabel(_ title: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).workNamePrivacy().foregroundStyle(theme.palette.primaryText)
            if !code.isEmpty { Text(code).font(.caption).foregroundStyle(theme.palette.secondaryText) }
        }
    }

    private func prepare() {
        defer { loading = false }
        do {
            let story = try LibraryMetadataShare.mergeSource(id: sourceID, in: context)
            let candidates = try LibraryMetadataShare.mergeTargets(excluding: sourceID, in: context)
            options = LibraryMetadataShare.StoryField.allCases.compactMap { field in
                story.preview(field).map { Option(field: field, text: $0) }
            }
            sourceCode = story.identity?.code ?? ""
            targets = candidates
            source = story
        } catch { self.error = error.localizedDescription }
    }

    private func merge() {
        guard let source, let target else { return }
        do {
            try LibraryMetadataShare.merge(source, into: target.id, fields: selected, in: context)
            saved = true
        } catch { self.error = error.localizedDescription }
    }
}
