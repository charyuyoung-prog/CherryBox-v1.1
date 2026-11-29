import SwiftUI

/// 只遮挡图片显示，不修改文件；复用已有缩略图，关闭时恢复原显示。
struct ArtworkPrivacy: ViewModifier {
    static let key = "privacy.blurArtwork"
    @AppStorage(ArtworkPrivacy.key) private var enabled = false
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .blur(radius: enabled ? 32 : 0)
            .overlay {
                if enabled {
                    theme.palette.surface.opacity(0.28).allowsHitTesting(false)
                }
            }
            .clipped()
    }
}

extension View {
    func artworkPrivacy() -> some View { modifier(ArtworkPrivacy()) }
}
