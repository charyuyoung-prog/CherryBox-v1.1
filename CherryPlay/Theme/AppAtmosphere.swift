import SwiftUI

/// 与首页一致的静态氛围光，为玻璃提供粉、酒红与暖金色的透射背景。
struct AppAtmosphere: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        GeometryReader { geometry in
            let radius = max(geometry.size.width, geometry.size.height) * 0.8
            ZStack {
                if theme == .day {
                    ThemeBackground()
                    LinearGradient(stops: [
                        .init(color: Color(red: 1, green: 0.97, blue: 0.94), location: 0),
                        .init(color: Color(red: 1, green: 0.97, blue: 0.94).opacity(0.9), location: 0.08),
                        .init(color: .clear, location: 0.32)
                    ], startPoint: .top, endPoint: .bottom)
                } else {
                    LinearGradient(colors: [Color(red: 0.145, green: 0.16, blue: 0.25),
                                            Color(red: 0.105, green: 0.12, blue: 0.20)],
                                   startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [Color(red: 0.28, green: 0.30, blue: 0.48).opacity(0.16), .clear],
                                   center: UnitPoint(x: 1.05, y: 0.4), startRadius: 0, endRadius: radius)
                    RadialGradient(colors: [Color(red: 0.32, green: 0.30, blue: 0.55).opacity(0.24), .clear],
                                   center: UnitPoint(x: -0.1, y: 0.45), startRadius: 0, endRadius: radius)
                }
                RadialGradient(colors: [Color(red: 0.82, green: 0.32, blue: 0.48).opacity(theme == .day ? 0.18 : 0), .clear],
                               center: UnitPoint(x: -0.1, y: 0.45), startRadius: 0, endRadius: radius)
                RadialGradient(colors: [Color(red: 0.9, green: 0.65, blue: 0.38).opacity(theme == .day ? 0.15 : 0), .clear],
                               center: UnitPoint(x: 1.1, y: 0.18), startRadius: 0, endRadius: radius * 0.75)
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
