import SwiftUI

/// 剪影是App内置素材；显示时复用，不写入用户资料库。
struct PickPortrait: View {
    let cover: URL?
    var silhouette: String?
    var photo: PickPhoto?
    var photoURL: URL?
    var builtinAdjustment: ArtworkAdjustment? = nil
    var portraitAspectRatio: CGFloat? = nil
    @Environment(\.appTheme) private var theme
    var body: some View {
        if let photo, let photoURL {
            PickPhotoPreview(photo: photo, url: photoURL, portraitAspectRatio: portraitAspectRatio)
        } else if silhouette == nil, let cover {
            LocalArtwork(url: cover)
        } else if let builtinAdjustment {
            LiveArtworkPreview(url: nil, turns: 0, zoom: 1, horizontal: 0.5, vertical: 0,
                               adjustment: builtinAdjustment, builtinAsset: silhouette ?? PickSilhouette.short.rawValue)
        } else {
            let choice = PickSilhouette(rawValue: silhouette ?? "") ?? .short
            GeometryReader { geometry in
                ZStack {
                    LinearGradient(colors: [theme.palette.surface, theme.palette.accent.opacity(0.18)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    // 内置素材统一方形构图，衣服接到三侧；铺满容器避免等比适配留下侧边空带。
                    Image(choice.rawValue)
                        .resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                        .clipped()
                }
            }
        }
    }
}

struct PickPortraitChoices: View {
    @Binding var choice: String
    @Binding var adjustment: ArtworkAdjustment?
    @Environment(\.appTheme) private var theme
    var body: some View {
        VStack(spacing: 14) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(PickSilhouette.allCases) { item in
                            portraitChoice(item.title, value: item.rawValue)
                        }
                    }.padding(3)
                }.scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(choice, anchor: .center) }
            }
            PickBuiltinPortraitEditor(asset: choice.isEmpty ? PickSilhouette.short.rawValue : choice,
                                      adjustment: $adjustment)
        }
        .onChange(of: choice) { adjustment = nil }
    }
    private func portraitChoice(_ title: String, value: String) -> some View {
        Button { choice = value } label: {
            PickPortrait(cover: nil, silhouette: value.isEmpty ? nil : value)
                .frame(width: 76, height: 76).clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(choice == value ? theme.palette.accent : .clear, lineWidth: 3)
                }
        }.buttonStyle(.plain).id(value)
            .accessibilityLabel(title).accessibilityAddTraits(choice == value ? .isSelected : [])
    }
}

/// 新建与更换人物的默认照片使用同一个手势预览和图外操作行。
struct PickBuiltinPortraitEditor: View {
    let asset: String
    @Binding var adjustment: ArtworkAdjustment?
    @State private var controlBase: ArtworkAdjustment?
    var body: some View {
        VStack(spacing: 12) {
            ArtworkGestureEditor(url: nil, builtinAsset: asset, turns: 0, zoom: 1,
                                 horizontal: 0.5, vertical: 0, adjustment: $adjustment,
                                 onBaseChange: { controlBase = $0 })
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            ArtworkAdjustmentControls(adjustment: $adjustment, base: controlBase)
        }
    }
}
