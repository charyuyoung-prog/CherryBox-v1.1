import SwiftUI

/// 各页面共用首页的玻璃配色；花纹由首页单独叠加。
private struct AppGlass: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var radius: CGFloat
    var artwork = false
    private let nightTint = Color(red: 0.20, green: 0.22, blue: 0.42)

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), theme == .night, !reduceTransparency {
            content
                .background { NightReferenceGlass(radius: radius) }
        } else {
            content
                .background {
                    let shape = RoundedRectangle(cornerRadius: radius)
                    if reduceTransparency {
                        shape.fill(theme == .day ? theme.palette.surface : Color(red: 0.14, green: 0.17, blue: 0.28))
                    } else {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(theme == .day
                                   ? (artwork ? Color(red: 0.92, green: 0.76, blue: 0.82).opacity(0.24) : theme.palette.surface.opacity(0.42))
                                   : nightTint.opacity(0.18))
                        shape.fill(LinearGradient(stops: [
                            .init(color: theme == .day ? .white.opacity(artwork ? 0.10 : 0.20) : Color(red: 1, green: 0.87, blue: 0.64).opacity(0.055), location: 0),
                            .init(color: .white.opacity(theme == .day ? (artwork ? 0.025 : 0.10) : 0), location: 0.42),
                            .init(color: theme.palette.accent.opacity(theme == .day ? (artwork ? 0.06 : 0.025) : 0.025), location: 1)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(LinearGradient(colors: [
                            .white.opacity(theme == .day ? 0.90 : 0.12),
                            (theme == .day ? theme.palette.border.opacity(0.85) : theme.palette.accent.opacity(0.025)),
                            .white.opacity(theme == .day ? 0.65 : 0.015),
                            .white.opacity(theme == .day ? 0.80 : 0.08)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                }
                .shadow(color: theme.palette.accent.opacity(theme == .day ? 0.08 : 0.04), radius: 14, y: 5)
        }
    }
}

extension View {
    func appGlass(radius: CGFloat = 22, artwork: Bool = false) -> some View {
        modifier(AppGlass(radius: radius, artwork: artwork))
    }
}

/// 深色半透明底与细蓝紫边线，避免系统常规玻璃将夜间卡片整体提白。
struct NightReferenceGlass: View {
    @Environment(\.appTheme) private var theme
    let radius: CGFloat
    var showsReflections = true

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(LinearGradient(colors: [theme.palette.backgroundBottom.opacity(0.48),
                                          theme.palette.backgroundBottom.opacity(0.62)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .fill(LinearGradient(colors: [Color(red: 0.27, green: 0.29, blue: 0.49).opacity(0.34),
                                                  Color(red: 0.23, green: 0.25, blue: 0.43).opacity(0.30)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(LinearGradient(colors: [theme.palette.accent.opacity(0.08),
                                                           theme.palette.accent.opacity(0.025),
                                                           theme.palette.accent.opacity(0.05)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            }
            .overlay {
                if #available(iOS 26, *), showsReflections {
                    Color.clear
                        .glassEffect(.clear.tint(Color(red: 0.27, green: 0.29, blue: 0.49).opacity(0.06)),
                                     in: RoundedRectangle(cornerRadius: radius))
                        .opacity(0.38)
                }
            }
    }
}
