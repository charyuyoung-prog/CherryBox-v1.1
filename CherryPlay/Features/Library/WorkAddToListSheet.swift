import SwiftUI
import SwiftData

/// 从作品选择收藏夹，使用现有成员保存逻辑，不复制作品或媒体。
struct WorkAddToListSheet: View {
    let work: Work
    var excludingListID: UUID? = nil
    @Query(sort: \WorkList.position) private var lists: [WorkList]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var showingCreate = false
    @State private var name = ""
    @State private var error: String?
    @State private var membership = ObservedPreparation<Set<UUID>>([])
    private var surface: Color { theme.editorSurface }

    var body: some View {
        let destinations = lists.filter { $0.id != excludingListID }
            .movingToFront { membership.value.contains($0.id) }
        return LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("选择收藏夹").font(.headline)
                        LazyVStack(spacing: 0) {
                            if destinations.isEmpty {
                                Text(excludingListID == nil ? "还没有收藏夹" : "还没有其他收藏夹").font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            ForEach(destinations) { list in
                                let containsWork = membership.value.contains(list.id)
                                Button {
                                    do { try CollectionStore.addWorks([work], to: list, context: context); dismiss() }
                                    catch { self.error = "未能添加作品。\n\(error.localizedDescription)" }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "folder").foregroundStyle(theme.palette.accent)
                                        Text(list.name).font(.subheadline).foregroundStyle(theme.palette.primaryText)
                                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 8)
                                        if containsWork { Image(systemName: "checkmark").foregroundStyle(theme.palette.accent) }
                                    }.frame(minHeight: 44).padding(.vertical, 4).contentShape(Rectangle())
                                }.disabled(containsWork)
                                    .accessibilityValue(containsWork ? "已添加" : "未添加")
                                if list.id != destinations.last?.id { Divider() }
                            }
                        }.padding(14).background(surface, in: RoundedRectangle(cornerRadius: 16))
                        Text("点击收藏夹立即添加，勾选表示作品已在其中。")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    }
                    Button { name = ""; showingCreate = true } label: {
                        Label("新建收藏夹", systemImage: "folder.badge.plus").font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 14).contentShape(Rectangle())
                    }.background(surface, in: RoundedRectangle(cornerRadius: 16))
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText).buttonStyle(.plain)
            .onAppear { observeMembership() }
            .onChange(of: lists) { observeMembership() }
            .onDisappear { membership.disconnect() }
            .navigationTitle("添加到收藏夹").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .alert("新建收藏夹", isPresented: $showingCreate) {
                TextField("收藏夹名称", text: $name)
                Button("取消", role: .cancel) { }
                Button("创建") {
                    do { try CollectionStore.create(name: name, kind: .works, context: context) }
                    catch { self.error = "未能创建收藏夹。\n\(error.localizedDescription)" }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }.tint(theme.palette.accent)
    }

    private func observeMembership() {
        membership.connect { [lists, workID = work.id] in
            Set(lists.filter { list in list.items.contains { $0.work?.id == workID } }.map(\.id))
        }
    }
}
