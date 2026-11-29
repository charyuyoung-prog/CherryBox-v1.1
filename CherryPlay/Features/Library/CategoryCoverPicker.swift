import SwiftUI
import SwiftData

struct CategoryCoverPicker: View {
    let filter: LibraryCategoryFilter
    let works: [Work]
    let information: [UUID: LibraryWorkInfo]
    @State private var selected: UUID?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    init(filter: LibraryCategoryFilter, works: [Work], information: [UUID: LibraryWorkInfo]) {
        self.filter = filter; self.works = works; self.information = information
        _selected = State(initialValue: CategoryCoverPreferences.selected(filter.category, name: filter.coverName))
    }
    var body: some View {
        LibraryNavigationStack {
            List {
                Button { selected = nil } label: {
                    HStack { Text("自动选择作品封面"); Spacer(); if selected == nil { Image(systemName: "checkmark") } }.frame(minHeight: 44)
                }.buttonStyle(.plain)
                ForEach(works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }) { work in
                    Button { selected = work.id } label: {
                        HStack(spacing: 12) {
                            LocalArtwork(url: information[work.id]?.cover, maximumPixels: 192)
                                .frame(width: 60, height: 45).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(work.displayTitle).frame(maxWidth: .infinity, alignment: .leading)
                            if selected == work.id { Image(systemName: "checkmark") }
                        }.frame(minHeight: 44)
                    }.buttonStyle(.plain).disabled(information[work.id]?.cover == nil)
                }
                Text("仅从当前\(filter.category.title)的关联作品中选择。保存后生效；来源暂不可用时自动使用其他作品封面。")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }.scrollContentBackground(.hidden).background { AppAtmosphere() }
                .font(.subheadline).foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("选择\(filter.category.title)封面").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") {
                        do {
                            var related = Set<UUID>()
                            if let selected, let work = works.first(where: { $0.id == selected && !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }) {
                                let overview = try WorkPresentation.overview(relativePath: work.mediaDirectory, archivedData: work.overviewArchive)
                                if filter.matches(LibraryWorkInfo(overview: overview, customCV: work.customCV, customCVAliases: work.customCVAliases)) { related.insert(work.id) }
                            }
                            try CategoryCoverPreferences.save(selected, category: filter.category, name: filter.coverName, relatedIDs: related)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    } }
                }
        }
    }
}
