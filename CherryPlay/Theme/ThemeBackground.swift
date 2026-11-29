import SwiftUI
import UIKit

struct ThemeBackground: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        let palette = theme.palette
        GeometryReader { geometry in
            // 按当前页面尺寸铺开静态色晕，横屏时也保持柔和的过渡。
            let radius = max(geometry.size.width, geometry.size.height) * 0.75
            ZStack {
                LinearGradient(
                    colors: [palette.backgroundTop, palette.backgroundBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                bloom(palette.bloomLeading, opacity: 0.55,
                      center: UnitPoint(x: -0.1, y: 0.12), radius: radius)
                bloom(palette.bloomTrailing, opacity: 0.45,
                      center: UnitPoint(x: 1.05, y: 0.42), radius: radius * 0.85)
                bloom(palette.bloomBottom, opacity: 0.35,
                      center: UnitPoint(x: 0.3, y: 1.05), radius: radius * 0.8)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func bloom(_ color: Color, opacity: Double, center: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(
            stops: [
                .init(color: color.opacity(opacity), location: 0),
                .init(color: color.opacity(opacity * 0.45), location: 0.45),
                .init(color: color.opacity(0), location: 1)
            ],
            center: center,
            startRadius: 0,
            endRadius: radius
        )
    }
}

/// SwiftUI重绘与系统外观切换时，窗口底色同步主题，避免短暂露出系统白底。
struct ThemeWindowBackground: UIViewRepresentable {
    let color: Color
    let appearance: AppAppearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeUIView(context: Context) -> Host { Host() }
    func updateUIView(_ view: Host, context: Context) {
        view.themeColor = UIColor(color)
        view.interfaceStyle = appearance == .system ? .unspecified : (appearance == .night ? .dark : .light)
        view.animatesChanges = !reduceMotion
        view.apply()
    }
    static func dismantleUIView(_ view: Host, coordinator: ()) { view.transition.cancel() }
    final class Host: UIView {
        var themeColor = UIColor.clear
        var interfaceStyle: UIUserInterfaceStyle = .unspecified
        var animatesChanges = true
        let transition = ThemeTransition()
        private var appliedColor: UIColor?
        private var appliedStyle: UIUserInterfaceStyle?
        private var applying = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                transition.cancel()
                appliedColor = nil
                appliedStyle = nil
                return
            }
            apply()
        }
        func apply() {
            guard let window, !applying else { return }
            applying = true
            defer { applying = false }
            let changesTheme = appliedColor.map { !$0.isEqual(themeColor) } ?? false
            // 切到“跟随”时，系统材质会先变，SwiftUI 配色随后才重新解析。
            // 需要在释放窗口外观覆盖之前留住旧画面，不能只等底色变化。
            let changesStyle = appliedStyle.map { $0 != interfaceStyle } ?? false
            let needsTransition = changesTheme || changesStyle
            if needsTransition && animatesChanges { transition.prepare(in: window) }
            else if !animatesChanges { transition.cancel() }
            appliedColor = themeColor
            appliedStyle = interfaceStyle
            // 底下的颜色与材质仍一次切换；整页过渡由旧画面覆盖层统一负责。
            UIView.performWithoutAnimation {
                if window.overrideUserInterfaceStyle != interfaceStyle {
                    window.overrideUserInterfaceStyle = interfaceStyle
                }
                window.backgroundColor = themeColor
                window.rootViewController?.view.backgroundColor = themeColor
                window.layoutIfNeeded()
            }
            if needsTransition && animatesChanges { transition.fadeAfterUpdates() }
        }
    }
}
