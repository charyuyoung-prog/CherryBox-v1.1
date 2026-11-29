import SwiftUI
import SwiftData

struct WorkDocumentEditor: View {
    let work: Work
    let onSaved: () -> Void
    private let archivedPaths: [URL: String]
    @State private var documents: [URL]
    @State private var included: Set<String>
    @State private var error: String?
    @State private var draggedID: String?
    @ScaledMetric(relativeTo: .subheadline) private var titleSize: CGFloat = 13
    private let dragType = "com.cherrybox.player.document-draft-order"
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(work: Work, presentation: WorkPresentation, onSaved: @escaping () -> Void) {
        self.work = work; self.onSaved = onSaved
        let documents = presentation.documents, archivedPaths = presentation.archivedDocumentPaths
        self.archivedPaths = archivedPaths
        let preferences = WorkDocumentOrganization.read(work.documentOrganization)
        let visible = preferences.visible(documents, root: work.mediaDirectory, archived: archivedPaths)
        _documents = State(initialValue: visible + documents.filter { !visible.contains($0) })
        _included = State(initialValue: Set(visible.map { WorkDocumentOrganization.path($0, root: work.mediaDirectory, archived: archivedPaths) }))
    }

    var body: some View {
        LibraryNavigationStack {
            List {
                Section {
                    ForEach(documents, id: \.self) { url in
                        let path = WorkDocumentOrganization.path(url, root: work.mediaDirectory, archived: archivedPaths)
                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal").font(.system(size: 16))
                                .foregroundStyle(theme.palette.secondaryText)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                                .onDrag {
                                    draggedID = path
                                    return NSItemProvider(item: path as NSString, typeIdentifier: dragType)
                                }.accessibilityLabel("排序：\(url.lastPathComponent)")
                            Button {
                                if !included.insert(path).inserted { included.remove(path) }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(url.lastPathComponent).font(.system(size: titleSize))
                                        .foregroundStyle(theme.palette.primaryText)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: included.contains(path) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(included.contains(path) ? theme.palette.accent : theme.palette.secondaryText)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityValue(included.contains(path) ? "显示" : "隐藏")
                        }
                        .onDrop(of: [dragType], delegate: DraftOrderDrop(draggedID: $draggedID, targetID: path,
                            allowedIDs: Set(documents.map { WorkDocumentOrganization.path($0, root: work.mediaDirectory, archived: archivedPaths) })) { source in
                                withAnimation { move(source, to: path) }
                            })
                        .accessibilityAction(named: "上移") { moveAdjacent(path, by: -1) }
                        .accessibilityAction(named: "下移") { moveAdjacent(path, by: 1) }
                        .listRowInsets(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 14))
                    }
                    if documents.isEmpty {
                        Text("暂无可编辑的文档").font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("文档清单 · \(documents.count) 项").font(.headline).foregroundStyle(theme.palette.primaryText)
                        Text("勾选显示，取消勾选隐藏；长按左侧手柄排序，保存后生效。")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    }.padding(.bottom, 4)
                } footer: { Text("隐藏只影响清单显示，原文件保留。") }
                    .listRowBackground(theme.editorSurface)
                if let error { Text(error).foregroundStyle(.red) }
            }
                .listStyle(.insetGrouped).listSectionSpacing(16).textCase(nil)
                .contentMargins(.top, 12, for: .scrollContent)
                .environment(\.defaultMinListRowHeight, 44)
                .foregroundStyle(theme.palette.primaryText)
                .scrollContentBackground(.hidden).background { AppAtmosphere() }
                .navigationTitle("编辑文档清单").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") {
                        do {
                            let paths = documents.map { WorkDocumentOrganization.path($0, root: work.mediaDirectory, archived: archivedPaths) }
                            var organization = WorkDocumentOrganization.read(work.documentOrganization)
                            organization.order = paths.filter { included.contains($0) }
                            organization.excluded = Array(Set(organization.excluded).subtracting(paths).union(paths.filter { !included.contains($0) })).sorted()
                            try WorkDocumentStore.save(organization, work: work, context: context)
                            onSaved(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    } }
                }
        }.tint(theme.palette.accent)
    }

    private func move(_ source: String, to target: String) {
        let paths = documents.map { WorkDocumentOrganization.path($0, root: work.mediaDirectory, archived: archivedPaths) }
        guard let from = paths.firstIndex(of: source), let to = paths.firstIndex(of: target) else { return }
        documents.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
    }

    private func moveAdjacent(_ source: String, by offset: Int) {
        let paths = documents.map { WorkDocumentOrganization.path($0, root: work.mediaDirectory, archived: archivedPaths) }
        guard let index = paths.firstIndex(of: source), paths.indices.contains(index + offset) else { return }
        move(source, to: paths[index + offset])
    }
}
