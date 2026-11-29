import SwiftUI
import SwiftData

struct WorkTrashView: View {
    @Query(filter: #Predicate<Work> { $0.trashedAt != nil }, sort: \Work.trashedAt, order: .reverse) private var works: [Work]
    @Query(filter: #Predicate<PickProfile> { $0.trashedAt != nil && !$0.permanentlyDeleted }, sort: \PickProfile.trashedAt, order: .reverse) private var profiles: [PickProfile]
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(PlaybackStore.self) private var player
    @State private var error: String?
    @State private var characters = false
    @State private var busy = false
    @State private var selecting = false
    @State private var selected = Set<TrashBatchItem.ID>()
    @State private var pending: [TrashBatchItem] = []
    @State private var confirming = false
    @State private var clearing = false

    private var items: [TrashBatchItem] {
        characters ? profiles.compactMap { TrashBatchItem(profile: $0) } : works.compactMap { TrashBatchItem(work: $0) }
    }
    private var selectedItems: [TrashBatchItem] { items.filter { selected.contains($0.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Picker("回收站", selection: $characters) {
                    Text("作品（\(works.count)）").tag(false)
                    Text("角色（\(profiles.count)）").tag(true)
                }.pickerStyle(.segmented)
                controls
                if busy { ProgressView("正在处理…").frame(maxWidth: .infinity) }
                if items.isEmpty {
                    ContentUnavailableView("回收站是空的", systemImage: "trash")
                }
                LazyVStack(spacing: AppLayout.listSpacing) {
                    ForEach(items) { item in
                        trashRow(item)
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(AppLayout.pageHorizontalInset)
            .frame(maxWidth: .infinity)
            .playbackContentPadding()
            .disabled(busy)
        }
        .background { HomeAtmosphere() }
        .font(.subheadline).foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("回收站").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("返回").disabled(busy)
            }
        }
        .onChange(of: characters) { selecting = false; selected.removeAll() }
        .onChange(of: items.map(\.id)) { selected.formIntersection(Set(items.map(\.id))) }
        .alert(clearing ? "清空\(characters ? "角色" : "作品")回收站？" : "永久删除 \(pending.count) 项？",
               isPresented: $confirming) {
            Button("取消", role: .cancel) { pending.removeAll() }
            Button(clearing ? "清空" : "永久删除", role: .destructive) {
                apply(pending, deleting: true)
            }
        } message: {
            if characters {
                Text("将永久删除这 \(pending.count) 份角色整理资料，无法恢复。作品、音轨和媒体保留。")
            } else {
                Text("将永久删除这 \(pending.count) 部作品档案、对应的音轨进度与统计，以及只关联这些作品的角色档案。有其他关联作品的角色会保留。音频、字幕、图片和原始文档会保留。")
            }
        }
        .alert("回收站提示", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                Button(selecting ? "完成" : "多选") {
                    selecting.toggle(); selected.removeAll()
                }.disabled(items.isEmpty)
                Spacer()
                Button("清空\(characters ? "角色" : "作品")", role: .destructive) {
                    requestDeletion(items, clearing: true)
                }.disabled(items.isEmpty)
            }.frame(minHeight: 44)
            if selecting {
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { selectionActions }
                    VStack(alignment: .leading, spacing: 8) { selectionActions }
                }
            }
        }
        .buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 4)
        .background { HomeSettingsCardSurface(radius: 12) }
    }

    @ViewBuilder private var selectionActions: some View {
        Button(selectedItems.count == items.count ? "取消全选" : "全选") {
            selected = selectedItems.count == items.count ? [] : Set(items.map(\.id))
        }.frame(minHeight: 44)
        Text("已选 \(selectedItems.count) 项").font(.caption).foregroundStyle(theme.palette.secondaryText)
        Button("恢复") { apply(selectedItems, deleting: false) }
            .frame(minHeight: 44).disabled(selectedItems.isEmpty)
        Button("删除", role: .destructive) { requestDeletion(selectedItems, clearing: false) }
            .frame(minHeight: 44).disabled(selectedItems.isEmpty)
    }

    private func trashRow(_ item: TrashBatchItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if selecting {
                Button {
                    if !selected.insert(item.id).inserted { selected.remove(item.id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            .frame(width: 26)
                        rowTitle(item)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityLabel(item.name)
                .accessibilityValue(selected.contains(item.id) ? "已选" : "未选")
            } else { rowTitle(item) }
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                Text(TrashRetention.remainingText(item.date, now: timeline.date))
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
            if case .work(let id) = item.id, works.first(where: { $0.id == id })?.isHidden == true {
                Label("已隐藏", systemImage: "eye.slash").font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
            if !selecting {
                HStack(spacing: 20) {
                    Button("恢复", systemImage: "arrow.uturn.backward") { apply([item], deleting: false) }
                        .disabled(TrashRetention.expired(item.date))
                    Spacer(minLength: 0)
                    Button("删除", systemImage: "trash", role: .destructive) {
                        requestDeletion([item], clearing: false)
                    }
                }.frame(minHeight: 44).font(.subheadline)
            }
        }
        .buttonStyle(.plain).padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background { HomeSettingsCardSurface(radius: 12) }
    }

    private func rowTitle(_ item: TrashBatchItem) -> some View {
        Text(item.name).font(.body)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
    private func requestDeletion(_ targets: [TrashBatchItem], clearing: Bool) {
        guard !targets.isEmpty, !busy else { return }
        pending = targets; self.clearing = clearing; confirming = true
    }
    private func apply(_ targets: [TrashBatchItem], deleting: Bool) {
        guard !busy, !targets.isEmpty else { return }
        busy = true
        Task {
            defer { busy = false; pending.removeAll() }
            let result = await TrashBatchStore.apply(targets, deleting: deleting, in: context) { id in
                try player.releaseMedia(for: id, message: "作品已删除")
            }
            player.applyVisibility()
            selected.formIntersection(Set(items.map(\.id)))
            if let error = result.error { self.error = error }
            else if result.skipped > 0 { error = "已完成 \(result.completed) 项；\(result.skipped) 项状态已改变，未处理。" }
        }
    }
}
