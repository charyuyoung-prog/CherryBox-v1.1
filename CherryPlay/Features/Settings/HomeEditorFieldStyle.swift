import SwiftUI

/// 首页设置页沿用模块卡片的淡粉／蓝紫底色与单层细边。
struct HomeSettingsCardSurface: View {
    let radius: CGFloat
    @Environment(\.appTheme) private var theme

    var body: some View {
        ZStack {
            let shape = RoundedRectangle(cornerRadius: radius)
            if theme == .night {
                shape.fill(.ultraThinMaterial).opacity(0.12)
                shape.fill(LinearGradient(colors: [theme.palette.accent.opacity(0.16),
                                                   theme.palette.accent.opacity(0.12)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                shape.fill(Color(red: 0.92, green: 0.76, blue: 0.82).opacity(0.68))
                shape.fill(.ultraThinMaterial).opacity(0.28)
                shape.fill(LinearGradient(colors: [theme.palette.surface.opacity(0.40),
                                                   theme.palette.surface.opacity(0.26)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            shape.strokeBorder(theme.palette.accent.opacity(0.10), lineWidth: 0.5)
        }
    }
}
