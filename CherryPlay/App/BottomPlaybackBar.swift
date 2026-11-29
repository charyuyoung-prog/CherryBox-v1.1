import SwiftUI

/// 固定页面预留高度；收起后保留当前页面圆形入口与独立胶囊播放条。
struct BottomPlaybackBar: View {
    let selectedTab: Int
    let compact: Bool
    let hasMiniPlayer: Bool
    let selectTab: (Int) -> Void
    let expandMenu: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let items = [
        ("首页", "house", 0), ("花名册", "camera.macro", 1),
        ("播放器", "play.circle", 2), ("收藏夹", "heart", 3),
        ("设定", "gearshape", 4)
    ]
    private var height: CGFloat { hasMiniPlayer ? 112 : 56 }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let itemWidth = width / 5
            let playerLeading = itemWidth + 10
            ZStack(alignment: .bottomLeading) {
                Color.clear.frame(height: 56).modifier(MiniPlayerGlass(capsule: true))
                    .opacity(compact ? 0 : 1)
                HStack(spacing: 0) {
                    menuButton(items[compact ? selectedTab : 0], width: itemWidth, iconOnly: compact) {
                        if compact { expandMenu() } else { selectTab(0) }
                    }
                    .background {
                        Color.clear.frame(width: 56, height: 56)
                            .modifier(MiniPlayerGlass(capsule: true))
                            .opacity(compact ? 1 : 0)
                    }
                    HStack(spacing: 0) {
                        ForEach(1..<items.count, id: \.self) { index in
                            menuButton(items[index], width: itemWidth) { selectTab(items[index].2) }
                        }
                    }
                    .opacity(compact ? 0 : 1)
                    .allowsHitTesting(!compact)
                    .accessibilityHidden(compact)
                }
                if hasMiniPlayer {
                    MiniPlayerView(embedded: true, showPlayer: { selectTab(2) })
                        .frame(width: compact ? width - playerLeading : width, height: compact ? 56 : 44)
                        .modifier(MiniPlayerGlass(capsule: true))
                        .offset(x: compact ? playerLeading : 0, y: compact ? 0 : -68)
                }
            }
            .frame(width: width, height: height, alignment: .bottomLeading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: compact)
            .transaction { if reduceMotion { $0.animation = nil } }
        }
        .frame(height: height)
        .frame(maxWidth: 720)
        .padding(.horizontal, 20).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
    }

    private func menuButton(_ item: (String, String, Int), width: CGFloat, iconOnly: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: item.1).font(.system(size: 22, weight: .semibold))
                if !iconOnly {
                    Text(item.0).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(width: width, height: 56)
            .foregroundStyle(selectedTab == item.2 ? theme.palette.accent : theme.palette.primaryText)
            .background {
                if selectedTab == item.2 && !iconOnly {
                    RoundedRectangle(cornerRadius: 100).fill(theme.palette.accent.opacity(0.10))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(iconOnly ? "\(item.0)，展开底部菜单" : item.0)
        .accessibilityAddTraits(selectedTab == item.2 ? .isSelected : [])
        .accessibilityHint(iconOnly ? "点按一次展开，保留当前页面" : "")
    }
}
