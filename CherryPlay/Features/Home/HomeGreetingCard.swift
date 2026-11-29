import SwiftUI

/// 首页和编辑预览共用版式，照片贴齐边框，台词以轻薄玻璃承托。
struct HomeGreetingCard: View {
    let person: PickEntry
    let message: String
    let layout: HomeGreetingPreferences.Layout
    var image: HomeGreetingImage? = nil
    var fontSize = HomeGreetingPreferences.defaultFontSize
    var position: HomeGreetingPreferences.Position? = nil
    var messageAlignment = HomeGreetingPreferences.TextAlignment.left
    var editsImage = false
    var editingAdjustment: Binding<ArtworkAdjustment?>? = nil
    var defaultEditingAdjustment: Binding<ArtworkAdjustment?>? = nil
    var showsBorder = true
    var cardHeight: CGFloat = 218
    var cornerRadius: CGFloat = 12
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder private var portrait: some View {
        if let image { HomeGreetingImageView(image: image, livePreview: editsImage, editingAdjustment: editingAdjustment).accessibilityHidden(!editsImage) }
        else if editsImage, let defaultEditingAdjustment {
            ArtworkGestureEditor(url: person.photoURL ?? (person.silhouette == nil ? person.cover : nil),
                                 builtinAsset: person.photoURL == nil && (person.silhouette != nil || person.cover == nil)
                                    ? (person.silhouette ?? PickSilhouette.short.rawValue) : nil,
                                 turns: person.photo?.turns ?? 0, zoom: person.photo?.zoom ?? 1,
                                 horizontal: person.photo?.horizontal ?? 0.5, vertical: person.photo?.vertical ?? 0,
                                 adjustment: defaultEditingAdjustment)
        } else {
            PickPortrait(cover: person.cover, silhouette: person.silhouette,
                         photo: person.photo, photoURL: person.photoURL, builtinAdjustment: person.builtinAdjustment).accessibilityHidden(true)
        }
    }
    private func words(size: Double) -> some View {
        HomeGreetingText(text: String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(HomeGreetingPreferences.messageLimit)),
                         size: size, alignment: messageAlignment, color: UIColor(theme.palette.primaryText))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .modifier(HomeGreetingWordsGlass(radius: 12))
            .padding(10)
    }
    private var placement: HomeGreetingPreferences.Position {
        position ?? (layout == .horizontal ? .right : .bottom)
    }
    var body: some View {
        HomeGreetingUnifiedLayout(position: placement, height: cardHeight) {
            words(size: fontSize).hidden().accessibilityHidden(true)
            ScrollView { words(size: fontSize) }.scrollBounceBehavior(.basedOnSize)
        }
        .background {
            GeometryReader { geometry in
                portrait.frame(width: geometry.size.width, height: geometry.size.height).clipped()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .overlay { if showsBorder { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.white.opacity(0.35), lineWidth: 1).allowsHitTesting(false) } }
        .accessibilityElement(children: editsImage ? .contain : .ignore).accessibilityLabel(message)
    }
}
/// 四个台词位置使用同一218px窗口；长台词在文字区滚动，不撑高图片。
private struct HomeGreetingUnifiedLayout: Layout {
    var position: HomeGreetingPreferences.Position
    var height: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(1, proposal.width ?? 335)
        return CGSize(width: width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let side = position == .left || position == .right
        let width = side ? bounds.width * 0.46 : bounds.width
        let size = ProposedViewSize(width: width, height: nil)
        let height = min(bounds.height, subviews[0].sizeThatFits(size).height)
        let x = position == .right ? bounds.maxX - width : bounds.minX
        let y = position == .top ? bounds.minY : position == .bottom ? bounds.maxY - height : bounds.midY - height / 2
        subviews[0].place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
        subviews[1].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .init(width: width, height: height))
    }
}

/// 人物问候原有轻薄玻璃，供模块管理卡片复用；默认参数保持原页面效果。
struct HomeGreetingWordsGlass: ViewModifier {
    var radius: CGFloat = 16
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        content
            .background {
                let shape = RoundedRectangle(cornerRadius: radius)
                if reduceTransparency { shape.fill(theme.palette.surface) }
                else {
                    shape.fill(.ultraThinMaterial).opacity(0.38)
                    shape.fill(theme.palette.surface.opacity(theme == .day ? 0.16 : 0.28))
                    shape.fill(LinearGradient(colors: [.white.opacity(0.12), .clear],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius).strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.55), theme.palette.accent.opacity(0.12)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                    .allowsHitTesting(false)
            }
    }
}

/// 原生段落排版支持两端对齐，编辑预览与首页共用。
private struct HomeGreetingText: UIViewRepresentable {
    let text: String
    let size: Double
    let alignment: HomeGreetingPreferences.TextAlignment
    let color: UIColor
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        switch alignment {
        case .left: style.alignment = .left
        case .center: style.alignment = .center
        case .right: style.alignment = .right
        case .justified: style.alignment = .justified
        }
        style.lineBreakMode = .byWordWrapping
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color, .paragraphStyle: style])
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        let width = max(1, proposal.width ?? 335)
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }
}
