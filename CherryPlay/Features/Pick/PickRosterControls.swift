import SwiftUI

/// 主页面只显示当前人数和一行工具，完整筛选放在底部面板。
struct PickRosterControls: View {
    let entries: [PickEntry]
    @Binding var selections: [PickTagCategory: Set<String>]
    @Binding var sort: PickRosterSort
    @Binding var descending: Bool
    @Binding var randomSeed: UInt64
    let count: Int?
    let favoritesOnly: Bool
    var toggleFavorites: (() -> Void)? = nil
    let query: String
    var audioFilter: LibraryAudioFilter = .all
    @State private var showingFilters = false
    @State private var showingSort = false
    @Environment(\.appTheme) private var theme

    private var selectedCount: Int { selections.values.reduce(0) { $0 + $1.count } }

    private var summary: some View {
        HStack(spacing: 4) {
            Text(count.map { "共 \($0) 位" } ?? "正在整理…")
            Text("·").accessibilityHidden(true)
            Text(sort.title)
            if sort != .random {
                Image(systemName: descending ? "arrow.down" : "arrow.up").font(.caption2)
            }
        }
        .font(.caption).foregroundStyle(theme.palette.secondaryText)
        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
        .modifier(RosterSummaryFrame(enlarged: true))
    }

    private var tools: some View {
        HStack(spacing: 4) {
            if sort == .random {
                Button { randomSeed = UInt64.random(in: UInt64.min...UInt64.max) } label: {
                    RosterToolIcon(symbol: "shuffle", subdued: true, enlarged: true)
                }.accessibilityLabel("随机换一批")
            }
            if let toggleFavorites {
                Button(action: toggleFavorites) {
                    RosterToolIcon(symbol: favoritesOnly ? "heart.fill" : "heart", active: favoritesOnly, subdued: true, enlarged: true)
                }
                .accessibilityLabel("最爱角色筛选")
                .accessibilityValue(favoritesOnly ? "已开启" : "已关闭")
                .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
            }
            Button { showingFilters = true } label: {
                RosterToolIcon(symbol: "line.3.horizontal.decrease", active: selectedCount > 0, badge: selectedCount, subdued: true, enlarged: true)
            }.accessibilityLabel("标签筛选").accessibilityValue("已选 \(selectedCount) 个标签")
            Button { showingSort.toggle() } label: {
                RosterToolIcon(symbol: "arrow.up.arrow.down", subdued: true, enlarged: true)
            }
            .popover(isPresented: $showingSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                sortingPanel
            }
            .accessibilityLabel("排序方式：\(sort.title)\(sort == .random ? "" : (descending ? "，降序" : "，升序"))")

        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var sortingPanel: some View {
        CompactOptionPopover(rowCount: PickRosterSort.allCases.count + (sort == .random ? 0 : 2),
                             dividerCount: sort == .random ? 1 : 2) {
            ForEach(PickRosterSort.allCases.filter { $0 != .listening && $0 != .price }) { option in
                sortingOption(option)
            }
            CompactOptionDivider()
            sortingOption(.listening)
            sortingOption(.price)
            if sort != .random {
                CompactOptionDivider()
                ForEach([false, true], id: \.self) { reversed in
                    CompactOptionRow(title: reversed ? "降序" : "升序",
                                     symbol: reversed ? "arrow.down" : "arrow.up", selected: descending == reversed) {
                        descending = reversed
                        showingSort = false
                    }
                }
            }
        }
    }

    private func sortingOption(_ option: PickRosterSort) -> some View {
        CompactOptionRow(title: option.title, selected: sort == option) {
            sort = option
            showingSort = false
        }
    }

    var body: some View {
        RosterControlsRow(enlarged: true, keepsSingleLine: true) {
            summary
        } tools: {
            tools
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingFilters) {
            PickRosterFilterSheet(entries: entries, selections: $selections, query: query, favoritesOnly: favoritesOnly,
                                  audioFilter: audioFilter)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// 主操作使用玻璃圆框；筛选行可放大为40点圆框与52点点击范围，其他入口保留原尺寸。
struct RosterToolIcon: View {
    let symbol: String
    var active = false
    var badge = 0
    var subdued = false
    var enlarged = false
    var pageAction = false
    var hitWidth: CGFloat? = nil
    var filled = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            if subdued {
                symbolImage
                    .frame(width: enlarged ? AppLayout.browserToolDiameter : AppLayout.compactToolDiameter, height: enlarged ? AppLayout.browserToolDiameter : AppLayout.compactToolDiameter)
                    .background(filled ? theme.palette.accent : theme.palette.surface.opacity(active ? 0.25 : 0.1), in: Circle())
                    .overlay {
                        Circle().strokeBorder((active ? theme.palette.accent : theme.palette.secondaryText)
                            .opacity(filled ? 0 : (active ? 0.45 : 0.2)), lineWidth: 0.5)
                    }
                    .frame(width: hitWidth ?? (enlarged ? AppLayout.browserToolHitSize : AppLayout.interactionHeight),
                           height: enlarged ? AppLayout.browserToolHitSize : AppLayout.interactionHeight)
                    .contentShape(Rectangle())
            } else {
                symbolImage
                    .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
                    .homeGlass(radius: 22, showsFlowers: false)
                    .overlay {
                        Circle().strokeBorder(theme.palette.accent.opacity(active ? 0.55 : 0.15), lineWidth: 0.5)
                    }
            }
        }
        .foregroundStyle(filled ? (theme == .day ? Color.white : theme.palette.backgroundBottom)
                         : (active ? theme.palette.accent : theme.palette.secondaryText))
            .overlay(alignment: .topTrailing) {
                if badge > 0 {
                    Text(badge > 99 ? "99+" : String(badge))
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(theme.palette.surface)
                        .minimumScaleFactor(0.7).lineLimit(1)
                        .frame(width: 20, height: 20)
                        .background(theme.palette.accent, in: Circle())
                        .accessibilityHidden(true)
                        .offset(x: subdued ? -2 : 2, y: subdued ? 2 : -2)
                }
            }
    }
    @ViewBuilder private var symbolImage: some View {
        if pageAction {
            PageActionSymbol(symbol: symbol)
        } else {
            Image(systemName: symbol)
                .font(subdued ? .system(size: enlarged ? 16 : 14, weight: .regular) : .system(size: 16, weight: .medium))
        }
    }

}

/// 人物与资料库共用的辅助统计框，视觉与右侧次级工具一致。
struct RosterSummaryFrame: ViewModifier {
    var enlarged = false
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
        .padding(.horizontal, 8).frame(minHeight: enlarged ? AppLayout.browserToolDiameter : AppLayout.compactToolDiameter)
        .background(theme.palette.surface.opacity(0.1), in: Capsule())
        .overlay {
            Capsule().strokeBorder(theme.palette.secondaryText.opacity(0.2), lineWidth: 0.5)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 共用统计工具栏；花名册要求单行，其余页面沿用原有窄屏换行方式。
struct RosterControlsRow<Summary: View, Tools: View>: View {
    var enlarged = false
    var keepsSingleLine = false
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let tools: () -> Tools

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: enlarged ? 8 : 4) {
                summary().fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                tools().fixedSize(horizontal: true, vertical: false)
            }
            if keepsSingleLine {
                // 窄屏仅让统计说明横向浏览，工具仍保持原尺寸和一行。
                HStack(spacing: enlarged ? 8 : 4) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        summary().fixedSize(horizontal: true, vertical: false)
                    }
                    .frame(minWidth: 44)
                    .frame(height: enlarged ? AppLayout.browserToolHitSize : AppLayout.interactionHeight)
                    tools().fixedSize(horizontal: true, vertical: false)
                }
                // 极窄屏或额外管理按钮放不下时，整行横向浏览，始终不换行。
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: enlarged ? 8 : 4) {
                        summary().fixedSize(horizontal: true, vertical: false)
                        tools().fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(height: enlarged ? AppLayout.browserToolHitSize : AppLayout.interactionHeight)
            } else {
                VStack(alignment: .leading, spacing: enlarged ? 6 : 2) {
                    summary()
                    tools().frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: enlarged ? AppLayout.browserToolHitSize : AppLayout.interactionHeight)
        .background {
            if enlarged {
                // 透明底层只接住工具行空白处，按钮仍由上层各自52点区域响应。
                Color.clear.contentShape(Rectangle()).onTapGesture { }
                    .accessibilityHidden(true)
            }
        }
        .zIndex(1)
    }
}
