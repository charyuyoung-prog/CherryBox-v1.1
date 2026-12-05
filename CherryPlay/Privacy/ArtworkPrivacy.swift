import SwiftUI

enum ArtworkPrivacyMode: String, CaseIterable {
    static let key = "privacy.artworkMode"

    case glass = "模糊玻璃"
    case mixed = "猫狗贴纸"
    case cat = "全猫贴纸"
    case dog = "全狗贴纸"
}

struct ArtworkPrivacySticker: View {
    let isDog: Bool

    var body: some View {
        GeometryReader { geometry in
            Image(isDog ? "PrivacyDog" : "PrivacyCat")
                .resizable()
                .aspectRatio(isDog ? 1.30 : nil, contentMode: .fit)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 只遮挡图片显示，不修改文件；复用已有缩略图，关闭时恢复原显示。
struct ArtworkPrivacy: ViewModifier {
    static let key = "privacy.blurArtwork"
    @AppStorage(ArtworkPrivacy.key) private var enabled = false
    @AppStorage(ArtworkPrivacyMode.key) private var mode: ArtworkPrivacyMode = .glass
    @State private var randomDog = Bool.random()
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .blur(radius: enabled && mode == .glass ? 32 : 0)
            .overlay {
                if enabled {
                    if mode == .glass {
                        theme.palette.surface.opacity(0.28).allowsHitTesting(false)
                    } else {
                        ArtworkPrivacySticker(isDog: mode == .dog || (mode == .mixed && randomDog))
                            .background(theme.palette.surface)
                            .allowsHitTesting(false)
                    }
                }
            }
            .clipped()
    }
}

extension View {
    func artworkPrivacy() -> some View { modifier(ArtworkPrivacy()) }
}
