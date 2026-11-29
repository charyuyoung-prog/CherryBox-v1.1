import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ArchiveRestoreView: View {
    @Environment(PlaybackStore.self) private var player
    @State private var restore = BackupCoordinator()
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var inspection = ArchiveRestoreInspection()
    @State private var handling: ArchiveRestoreHandling = .existing
    @State private var selected = Set(ArchiveRestoreCategory.allCases)
    @State private var importing = false
    @State private var reviewing = false
    @State private var showingHandling = false
    @State private var detail: Detail?
    @ScaledMetric(relativeTo: .body) private var rowHeight = 52.0

    private enum Detail: String, Identifiable {
        case contents = "恢复内容", matched = "已有档案", missing = "未匹配档案", ambiguous = "匹配有歧义"
        var id: Self { self }
    }
    private var categories: [ArchiveRestoreCategory] {
        ArchiveRestoreCategory.allCases.filter { inspection.available.contains($0) && selected.contains($0) }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if reviewing { reviewContent } else { setupContent }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 32).playbackContentPadding()
            .frame(maxWidth: .infinity)
        }
        .font(.system(size: 16, weight: .regular)).buttonStyle(.plain)
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .background { HomeAtmosphere() }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(reviewing ? "恢复预览" : "恢复档案").font(.system(size: 20, weight: .regular))
                    .foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button { if reviewing { reviewing = false } else { dismiss() } } label: {
                    PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                }.accessibilityLabel("返回").disabled(restore.busy)
            }
        }
        .interactiveDismissDisabled(restore.busy)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, .json]) { result in
            switch result {
            case .success(let url):
                Task {
                    await inspection.read(url, context: context)
                    if inspection.ready { reviewing = true }
                }
            case .failure(let error): inspection.error = error.localizedDescription
            }
        }
        .sheet(item: $detail) { target in detailSheet(target) }
        .alert("无法核对备份", isPresented: Binding(get: { inspection.error != nil }, set: { if !$0 { inspection.error = nil } })) {
            Button("好", role: .cancel) { inspection.error = nil }
        } message: { Text(inspection.error ?? "") }
        .alert("恢复未完成", isPresented: Binding(get: { restore.error != nil }, set: { if !$0 { restore.error = nil } })) {
            Button("好", role: .cancel) { restore.error = nil }
        } message: { Text(restore.error ?? "") }
        .alert("恢复档案", isPresented: Binding(get: { restore.result != nil }, set: { if !$0 { restore.result = nil } })) {
            Button("好") {
                if restore.result != "已取消。" { reviewing = false }
                restore.result = nil
            }
        } message: { Text(restore.result ?? "") }
    }
    private var setupContent: some View {
        Group {
            section("档案处理方式") {
                ForEach(ArchiveRestoreHandling.allCases, id: \.self) { item in
                    if item != ArchiveRestoreHandling.allCases.first { Divider() }
                    Button { handling = item } label: { choice(item.rawValue, chosen: handling == item) }
                        .accessibilityValue(handling == item ? "已选" : "未选")
                }
            }
            section("恢复内容") {
                Button {
                    selected = selected.count == ArchiveRestoreCategory.allCases.count ? [] : Set(ArchiveRestoreCategory.allCases)
                } label: { summary(selected.count == ArchiveRestoreCategory.allCases.count ? "清空选择" : "全选", "") }
                ForEach(ArchiveRestoreCategory.allCases, id: \.self) { item in
                    Divider()
                    Button {
                        if !selected.insert(item).inserted { selected.remove(item) }
                    } label: { choice(item.rawValue, chosen: selected.contains(item)) }
                        .accessibilityValue(selected.contains(item) ? "已选" : "未选")
                }
            }
            Button { importing = true } label: { capsule("选择备份文件") }
                .disabled(inspection.busy || selected.isEmpty)
            if inspection.busy { ProgressView("正在核对备份…").font(.system(size: 13)) }
            notes {
                Text(handling == .existing ? "匹配现有档案并覆盖，未匹配的跳过。" : handling == .combined ? "匹配现有档案并覆盖，缺少的档案新增。" : "只新增缺少的档案，已有档案保持现状。")
                Text("仅恢复勾选的类别。")
                Text("不会删除备份之外的档案，不改动源媒体文件。")
            }
        }
    }
    private var reviewContent: some View {
        Group {
            section("备份文件") {
                Text(inspection.filename).frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            section("本次恢复") {
                Button { showingHandling = true } label: { HStack(spacing: 8) {
                        Text("处理方式").foregroundStyle(theme.palette.secondaryText)
                        Spacer(minLength: 8)
                        Text(handling.rawValue)
                        Text("更换").font(.system(size: 13, weight: .regular)).foregroundStyle(theme.palette.accent)
                    }.frame(minHeight: rowHeight).contentShape(Rectangle()) }
                    .popover(isPresented: $showingHandling) {
                        CompactOptionPopover(rowCount: 3, width: 240) {
                            ForEach(ArchiveRestoreHandling.allCases, id: \.self) { item in
                                CompactOptionRow(title: item.rawValue, selected: handling == item, leadingCheck: true, singleLine: true) {
                                    handling = item; showingHandling = false
                                }
                            }
                        }.fontWeight(.regular)
                    }
                Divider()
                Button { detail = .contents } label: {
                    summary("恢复内容", categories.count == inspection.available.count ? "全部可用类别" : "已选 \(categories.count) 类", chevron: true)
                }
            }.disabled(restore.busy)
            section("作品匹配核对") {
                resultRow(handling == .newOnly ? "跳过已有档案" : "覆盖现有档案", inspection.matched.count, target: .matched)
                Divider()
                resultRow(handling == .existing ? "跳过未匹配档案" : "新增档案", inspection.missing.count, target: .missing)
                Divider()
                resultRow("匹配有歧义，暂不处理", inspection.ambiguous.count, target: .ambiguous)
            }
            if restore.busy {
                ProgressView(restore.message)
                Button("取消恢复") { restore.cancel() }.buttonStyle(.bordered)
            } else {
                Button {
                    let chosen = Set(categories), mode = handling
                    Task { await restore.restoreArchive(inspection, categories: chosen, handling: mode, context: context, player: player) }
                } label: { capsule("确认恢复") }
                    .disabled(categories.isEmpty)
                    .opacity(categories.isEmpty ? 0.45 : 1)
            }
            notes {
                if inspection.isShare { Text("分享版仅包含作品与人物文字资料。其他已选类别不适用于此文件。") }
                if categories.isEmpty { Text("此备份不包含当前勾选的类别，请返回调整恢复内容。") }
                Text("核对只读取档案索引，图片及其他文件的完整性会在恢复执行前检查。")
            }
        }
    }
    private func detailSheet(_ target: Detail) -> some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if target == .contents {
                        section("本次恢复类别") {
                            ForEach(categories, id: \.self) { item in
                                if item != categories.first { Divider() }
                                summary(item.rawValue, "已选")
                            }
                            if categories.isEmpty { Text("此备份没有适用的已选类别").padding(.vertical, 16) }
                        }
                    } else {
                        let entries = target == .matched ? inspection.matched : target == .missing ? inspection.missing : inspection.ambiguous
                        section("档案明细 · \(entries.count) 部") {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(entries) { entry in
                                    if entry.id != entries.first?.id { Divider() }
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(entry.title)
                                        Text(entry.code).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                                        Text(entry.reason).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
                                }
                                if entries.isEmpty { Text("没有此类档案").padding(.vertical, 16) }
                            }
                        }
                    }
                }.frame(maxWidth: 640).padding(20).frame(maxWidth: .infinity)
            }
            .font(.system(size: 16, weight: .regular)).foregroundStyle(theme.palette.primaryText)
            .background { HomeAtmosphere() }.navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(target.rawValue).font(.system(size: 20, weight: .regular)).foregroundStyle(theme.palette.primaryText) }
                ToolbarItem(placement: .topBarLeading) {
                    Button { detail = nil } label: { PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }
                        .accessibilityLabel("关闭")
                }
            }
        }
    }
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: "", solid: true, titleFont: .system(size: 13, weight: .regular), titleSpacing: 8,
                        contentInset: 20, showsTitleSymbol: false, contentVerticalInset: 0, titleHorizontalInset: 0,
                        titleMinHeight: 16, radius: 12, content: content)
    }
    private func summary(_ title: String, _ value: String, chevron: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(theme.palette.secondaryText)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing)
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(theme.palette.secondaryText) }
        }.frame(minHeight: rowHeight).contentShape(Rectangle())
    }
    private func resultRow(_ title: String, _ count: Int, target: Detail) -> some View {
        Button { detail = target } label: { summary(title, "\(count) 部", chevron: true) }
    }
    private func choice(_ title: String, chosen: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18, weight: .medium)).frame(width: 18)
                .foregroundStyle(chosen ? theme.palette.accent : theme.palette.secondaryText)
            Text(title)
            Spacer(minLength: 8)
        }.frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading).contentShape(Rectangle())
    }
    private func capsule(_ title: String) -> some View {
        Text(title).frame(maxWidth: .infinity, minHeight: 44).background(theme.palette.accent.opacity(0.10), in: Capsule())
    }
    private func notes<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
    }
}
