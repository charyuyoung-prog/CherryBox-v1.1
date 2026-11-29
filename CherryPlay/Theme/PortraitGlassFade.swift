import SwiftUI

/// 首页与花名册共用的斜向玻璃过渡；照片下沿可使用更轻的装饰版本。
struct PortraitGlassFade: View {
    var edgeOnly = false
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Rectangle()
            .fill(reduceTransparency ? AnyShapeStyle(theme.palette.surface) : AnyShapeStyle(.ultraThinMaterial))
            .overlay {
                theme.palette.surface.opacity(theme == .day ? 0.48 : 0.25)
            }
            .mask {
                LinearGradient(stops: [
                    .init(color: .white, location: 0),
                    .init(color: .white, location: 0.36),
                    .init(color: .white.opacity(0.86), location: 0.50),
                    .init(color: .white.opacity(0.25), location: 0.68),
                    .init(color: .clear, location: 0.80)
                ], startPoint: .bottomLeading, endPoint: UnitPoint(x: 1, y: 0.55))
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: edgeOnly ? 0.82 : 0.44),
                        .init(color: .white.opacity(edgeOnly ? 0.15 : 0.25), location: edgeOnly ? 0.93 : 0.58),
                        .init(color: .white.opacity(edgeOnly ? 0.55 : 1), location: edgeOnly ? 1 : 0.78)
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
