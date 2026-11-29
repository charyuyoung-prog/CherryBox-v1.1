import SwiftUI

/// 页面取消／关闭／保存图标；夜间沿用调用页原有颜色。
struct PageActionSymbol: View {
    let symbol: String
    var nightColor: Color? = nil
    @Environment(\.appTheme) private var theme

    static var font: Font { .system(size: 18, weight: .medium) }

    @ViewBuilder var body: some View {
        if theme == .day {
            image.foregroundStyle(theme.palette.primaryText)
        } else if let nightColor {
            image.foregroundStyle(nightColor)
        } else {
            image
        }
    }

    private var image: some View {
        Image(systemName: symbol).font(Self.font)
    }
}
