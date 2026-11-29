import SwiftUI
import SwiftData

struct HiddenWorksView: View {
    @Query(filter: #Predicate<Work> { $0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var covers: [UUID: URL] = [:]
    @State private var error: String?
    @State private var selecting = false
    @State private var selected = Set<UUID>()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                controls
                if works.isEmpty {
                    ContentUnavailableView("没有隐藏的作品", systemImage: "eye.slash")
                }
                LazyVStack(spacing: AppLayout.listSpacing) {
                    ForEach(works) { work in
                        VStack(alignment: .leading, spacing: 8) {
                            if selecting {
                                Button {
                                    if !selected.insert(work.id).inserted { selected.remove(work.id) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: selected.contains(work.id) ? "checkmark.circle.fill" : "circle")
                                            .frame(width: 26)
                                        workLabel(work)
                                    }.contentShape(Rectangle())
                                }
                                .accessibilityLabel(work.displayTitle)
                                .accessibilityValue(selected.contains(work.id) ? "已选" : "未选")
                            } else {
                                NavigationLink(value: LibraryRoute.work(work.id)) {
                                    HStack(spacing: 12) {
                                        workLabel(work)
                                        Image(systemName: "chevron.right").font(.caption)
                                            .foregroundStyle(theme.palette.secondaryText)
                                    }.contentShape(Rectangle())
                                }
                                Button("取消隐藏", systemImage: "eye") { unhide([work.id]) }
                                    .font(.subheadline).frame(minHeight: 44)
                            }
                        }
                        .buttonStyle(.plain).padding(20).frame(maxWidth: .infinity, alignment: .leading)
                        .background { HomeSettingsCardSurface(radius: 12) }
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(AppLayout.pageHorizontalInset)
            .frame(maxWidth: .infinity).playbackContentPadding()
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("隐藏作品列表").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("返回")
            }
        }
        .onChange(of: works.map(\.id)) { selected.formIntersection(Set(works.map(\.id))) }
        .task(id: HomeGreetingCatalog.Snapshot.unique(works)) {
            let loaded = await loadCollectionCovers(HomeGreetingCatalog.Snapshot.unique(works))
            guard !Task.isCancelled else { return }
            covers = loaded
        }
        .alert("未能取消隐藏", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                Button(selecting ? "完成" : "多选") { selecting.toggle(); selected.removeAll() }
                Spacer()
                Button("全部取消隐藏") { unhide(works.map(\.id)) }
            }.frame(minHeight: 44)
            if selecting {
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { selectionActions }
                    VStack(alignment: .leading, spacing: 8) { selectionActions }
                }
            }
        }
        .font(.subheadline).buttonStyle(.plain).disabled(works.isEmpty)
        .padding(.horizontal, 20).padding(.vertical, 4)
        .background { HomeSettingsCardSurface(radius: 12) }
    }
    @ViewBuilder private var selectionActions: some View {
        Button(selected.count == works.count ? "取消全选" : "全选") {
            selected = selected.count == works.count ? [] : Set(works.map(\.id))
        }.frame(minHeight: 44)
        Text("已选 \(selected.count) 项").font(.caption).foregroundStyle(theme.palette.secondaryText)
        Button("取消隐藏") { unhide(works.filter { selected.contains($0.id) }.map(\.id)) }
            .frame(minHeight: 44).disabled(selected.isEmpty)
    }
    private func workLabel(_ work: Work) -> some View {
        HStack(spacing: 12) {
            LocalArtwork(url: covers[work.id]).frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(work.displayTitle).font(.body)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func unhide(_ ids: [UUID]) {
        var completed = 0
        for id in ids {
            guard let work = works.first(where: { $0.id == id }), !work.isDeleted,
                  work.isHidden, work.trashedAt == nil else { continue }
            do {
                try LibraryStore.setHidden(false, for: work, in: context)
                selected.remove(id); completed += 1
            } catch {
                self.error = "已完成 \(completed) 项，处理「\(work.displayTitle)」时停止：\(error.localizedDescription)"
                break
            }
        }
    }
}
