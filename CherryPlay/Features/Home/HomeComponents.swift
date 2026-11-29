import SwiftUI

/// 首页与回顾卡片的相邻内容行使用同一个间距。
enum HomeSectionMetrics {
    static let spacing: CGFloat = 16
}

/// 排行题头的可见箭头贴合标题高度，点击区域仍至少44点。
struct HomeRankingOrderButton: View {
    @Binding var descending: Bool
    let title: String
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .title2) private var diameter: CGFloat = 28
    private var hitSize: CGFloat { max(44, diameter) }
    var body: some View {
        Button { descending.toggle() } label: {
            Image(systemName: descending ? "arrow.down" : "arrow.up")
                .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                .frame(width: diameter, height: diameter)
                .background(theme.palette.surface.opacity(0.3), in: Circle())
                .overlay { Circle().strokeBorder(theme.palette.border.opacity(0.8), lineWidth: 1) }
                .frame(width: hitSize, height: hitSize).contentShape(Rectangle())
                .padding(-(hitSize - diameter) / 2)
        }.buttonStyle(.plain)
            .accessibilityLabel("\(title)，切换排序，当前\(descending ? "从高到低" : "从低到高")")
    }
}

/// 首页指名榜、待听列表与回顾排行共用序号的字体、颜色及宽度。
struct HomeRankNumber: View {
    let position: Int
    @Environment(\.appTheme) private var theme
    var body: some View {
        Text(String(position)).font(.system(.headline, design: .rounded)).monospacedDigit()
            .foregroundStyle(position == 1 ? theme.palette.accent : theme.palette.secondaryText)
            .frame(width: 22)
    }
}

/// 首页统一的玻璃边界；不改变其他页面的 ModuleCard。
private struct HomeGlass: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var radius: CGFloat
    var artwork = false
    var showsFlowers = true
    var translucentArtwork = false
    var softEdges = false
    private let nightTint = Color(red: 0.20, green: 0.22, blue: 0.42)

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), theme == .day, translucentArtwork, !reduceTransparency {
            content.glassEffect(.clear.tint(theme.palette.surface.opacity(0.06)),
                                in: RoundedRectangle(cornerRadius: radius))
        } else if #available(iOS 26, *), theme == .night, translucentArtwork, !reduceTransparency {
            content.background {
                RoundedRectangle(cornerRadius: radius)
                    .fill(.clear)
                    .glassEffect(.regular.tint(nightTint.opacity(0.20)),
                                 in: RoundedRectangle(cornerRadius: radius))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius)
                            .fill(LinearGradient(colors: [Color(red: 0.18, green: 0.21, blue: 0.38).opacity(0.24),
                                                          Color(red: 0.18, green: 0.21, blue: 0.38).opacity(0.30)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
            }
        } else if #available(iOS 26, *), theme == .night, !reduceTransparency {
            content
                .background {
                    NightReferenceGlass(radius: radius, showsReflections: !softEdges)
                    if !artwork && showsFlowers {
                        HomeFloralEtching(theme: theme)
                            .clipShape(RoundedRectangle(cornerRadius: radius))
                    }
                }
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
                    if !artwork && showsFlowers {
                        HomeFloralEtching(theme: theme).clipShape(shape)
                    }
                }
                .overlay {
                    if softEdges {
                        RoundedRectangle(cornerRadius: radius)
                            .strokeBorder(theme.palette.accent.opacity(0.10), lineWidth: 0.5)
                    } else {
                        RoundedRectangle(cornerRadius: radius)
                            .strokeBorder(LinearGradient(colors: [
                                .white.opacity(theme == .day ? 0.90 : 0.12),
                                (theme == .day ? theme.palette.border.opacity(0.85) : theme.palette.accent.opacity(0.025)),
                                .white.opacity(theme == .day ? 0.65 : 0.015),
                                .white.opacity(theme == .day ? 0.80 : 0.08)
                            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                }
                .shadow(color: theme.palette.accent.opacity(softEdges ? 0 : (theme == .day ? 0.08 : 0.04)), radius: 14, y: 5)
        }
    }
}

/// 浅浅的花瓣刻纹：只装饰外层玻璃边角，不参与交互与朗读。
struct HomeFloralEtching: View {
    let theme: AppTheme
    var showsWholeFlower = false

    var body: some View {
        Canvas { context, size in
            let ink = theme == .day
                ? Color(red: 0.66, green: 0.30, blue: 0.43)
                : Color(red: 1, green: 0.87, blue: 0.69)
            if showsWholeFlower {
                let radius = min(size.width, size.height) * 0.42
                drawFlower(in: &context, at: CGPoint(x: size.width - radius - 3, y: size.height - radius - 3),
                           radius: radius, rotation: 0.25, ink: ink, opacity: 0.11)
            } else {
                drawFlower(in: &context, at: CGPoint(x: size.width - (theme == .day ? 13 : 27),
                                                    y: size.height - (theme == .day ? 15 : 36)),
                           radius: theme == .day ? 39 : 32, rotation: 0.25, ink: ink, opacity: 0.11)
                if theme == .day {
                    drawFlower(in: &context, at: CGPoint(x: size.width - 56, y: size.height - 5),
                               radius: 18, rotation: -0.35, ink: ink, opacity: 0.07)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawFlower(in context: inout GraphicsContext, at center: CGPoint,
                            radius: CGFloat, rotation: Double, ink: Color, opacity: Double) {
        var flower = context
        flower.translateBy(x: center.x, y: center.y)
        flower.rotate(by: .radians(rotation))
        flower.scaleBy(x: radius, y: radius)
        if theme == .day {
            let petal = Path { path in
                path.move(to: CGPoint(x: 0, y: -0.10))
                path.addCurve(to: CGPoint(x: -0.13, y: -0.98),
                              control1: CGPoint(x: -0.53, y: -0.48), control2: CGPoint(x: -0.42, y: -0.95))
                path.addLine(to: CGPoint(x: 0, y: -0.84))
                path.addLine(to: CGPoint(x: 0.13, y: -0.98))
                path.addCurve(to: CGPoint(x: 0, y: -0.10),
                              control1: CGPoint(x: 0.42, y: -0.95), control2: CGPoint(x: 0.53, y: -0.48))
                path.closeSubpath()
            }
            for index in 0..<5 {
                var rotated = flower
                rotated.rotate(by: .degrees(Double(index) * 72))
                rotated.fill(petal, with: .color(ink.opacity(opacity * 0.22)))
                rotated.stroke(petal, with: .color(ink.opacity(opacity)), lineWidth: 0.025)
            }
            flower.fill(Path(ellipseIn: CGRect(x: -0.07, y: -0.07, width: 0.14, height: 0.14)),
                        with: .color(ink.opacity(opacity)))
        } else {
            // 俯视绽放的玫瑰：不对称外瓣、三片内瓣和偏心花蕊。
            // 曲线保持疏朗，避免多层等距圆圈变成卷菜状。
            let outline = Path { path in
                path.move(to: CGPoint(x: -0.12, y: -0.89))
                path.addCurve(to: CGPoint(x: 0.48, y: -0.63), control1: CGPoint(x: 0.16, y: -1.02), control2: CGPoint(x: 0.51, y: -0.91))
                path.addCurve(to: CGPoint(x: 0.84, y: -0.16), control1: CGPoint(x: 0.78, y: -0.69), control2: CGPoint(x: 0.97, y: -0.35))
                path.addCurve(to: CGPoint(x: 0.65, y: 0.45), control1: CGPoint(x: 1.02, y: 0.11), control2: CGPoint(x: 0.91, y: 0.46))
                path.addCurve(to: CGPoint(x: 0.12, y: 0.83), control1: CGPoint(x: 0.56, y: 0.78), control2: CGPoint(x: 0.31, y: 0.95))
                path.addCurve(to: CGPoint(x: -0.46, y: 0.64), control1: CGPoint(x: -0.18, y: 0.98), control2: CGPoint(x: -0.48, y: 0.88))
                path.addCurve(to: CGPoint(x: -0.82, y: 0.12), control1: CGPoint(x: -0.77, y: 0.69), control2: CGPoint(x: -0.99, y: 0.36))
                path.addCurve(to: CGPoint(x: -0.58, y: -0.48), control1: CGPoint(x: -1.00, y: -0.14), control2: CGPoint(x: -0.83, y: -0.47))
                path.addCurve(to: CGPoint(x: -0.12, y: -0.89), control1: CGPoint(x: -0.59, y: -0.80), control2: CGPoint(x: -0.36, y: -0.99))
                path.closeSubpath()
            }
            let petals = Path { path in
                path.move(to: CGPoint(x: -0.58, y: -0.48))
                path.addCurve(to: CGPoint(x: 0.48, y: -0.63), control1: CGPoint(x: -0.22, y: -0.34), control2: CGPoint(x: 0.03, y: -0.71))
                path.move(to: CGPoint(x: 0.84, y: -0.16))
                path.addCurve(to: CGPoint(x: 0.23, y: 0.43), control1: CGPoint(x: 0.47, y: -0.25), control2: CGPoint(x: 0.63, y: 0.27))
                path.move(to: CGPoint(x: 0.65, y: 0.45))
                path.addCurve(to: CGPoint(x: -0.27, y: 0.43), control1: CGPoint(x: 0.25, y: 0.68), control2: CGPoint(x: -0.01, y: 0.26))
                path.move(to: CGPoint(x: -0.46, y: 0.64))
                path.addCurve(to: CGPoint(x: -0.36, y: -0.22), control1: CGPoint(x: -0.33, y: 0.34), control2: CGPoint(x: -0.67, y: 0.08))
                path.move(to: CGPoint(x: -0.40, y: -0.27))
                path.addCurve(to: CGPoint(x: 0.30, y: -0.30), control1: CGPoint(x: -0.23, y: -0.56), control2: CGPoint(x: 0.18, y: -0.54))
                path.addCurve(to: CGPoint(x: 0.24, y: 0.35), control1: CGPoint(x: 0.58, y: -0.22), control2: CGPoint(x: 0.57, y: 0.18))
                path.addCurve(to: CGPoint(x: -0.38, y: 0.09), control1: CGPoint(x: -0.03, y: 0.42), control2: CGPoint(x: -0.47, y: 0.38))
                path.addCurve(to: CGPoint(x: -0.40, y: -0.27), control1: CGPoint(x: -0.48, y: -0.04), control2: CGPoint(x: -0.48, y: -0.16))
                path.move(to: CGPoint(x: -0.19, y: -0.07))
                path.addCurve(to: CGPoint(x: 0.16, y: -0.20), control1: CGPoint(x: -0.18, y: -0.32), control2: CGPoint(x: 0.13, y: -0.38))
                path.addCurve(to: CGPoint(x: 0.02, y: 0.17), control1: CGPoint(x: 0.39, y: -0.11), control2: CGPoint(x: 0.24, y: 0.15))
                path.addCurve(to: CGPoint(x: -0.07, y: -0.10), control1: CGPoint(x: -0.22, y: 0.25), control2: CGPoint(x: -0.24, y: -0.04))
                path.addQuadCurve(to: CGPoint(x: 0.06, y: 0.02), control: CGPoint(x: 0.16, y: -0.20))
            }
            let stroke = StrokeStyle(lineWidth: 0.022, lineCap: .round, lineJoin: .round)
            flower.fill(outline, with: .color(ink.opacity(opacity * 0.08)))
            flower.stroke(outline, with: .color(ink.opacity(opacity * 0.85)), style: stroke)
            flower.stroke(petals, with: .color(ink.opacity(opacity)), style: stroke)
        }
    }
}

extension View {
    func homeGlass(radius: CGFloat = 22, artwork: Bool = false, showsFlowers: Bool = true, translucentArtwork: Bool = false, softEdges: Bool = false) -> some View {
        modifier(HomeGlass(radius: radius, artwork: artwork, showsFlowers: showsFlowers, translucentArtwork: translucentArtwork, softEdges: softEdges))
    }
}

/// 标题上方与下方共用同一留白；角标点击区域不参与题头高度。
struct HomeSection<Accessory: View, Content: View>: View {
    let title: String
    var showsFlowers = true
    var titleStyle: Font.TextStyle = .title2
    private let sectionInset = HomeSectionMetrics.spacing
    @ViewBuilder let accessory: () -> Accessory
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: sectionInset) {
            HStack(alignment: .top, spacing: 12) {
                Text(title).font(.system(titleStyle, design: .rounded).weight(.bold)).italic().tracking(0.6)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                accessory().font(.caption)
            }
            content()
        }
        .padding(sectionInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeGlass(showsFlowers: showsFlowers)
    }
}

/// 放大的封面在卡片左侧向右淡出，文字自然撑开卡片高度。
struct HomeArtworkCard<Content: View>: View {
    let cover: URL?
    var minimumHeight: CGFloat = 152
    var leadingFraction: CGFloat = 0.43
    var contentPadding: CGFloat = 12
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                LocalArtwork(url: cover).frame(height: 180)
                    .mask(LinearGradient(colors: [.white, .white, .clear], startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
            }
            if typeSize.isAccessibilitySize {
                content().frame(maxWidth: .infinity, alignment: .leading)
                    .padding(contentPadding)
            } else {
                HomeArtworkLayout(minimumHeight: minimumHeight, leadingFraction: leadingFraction, padding: contentPadding) {
                    content().frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if !typeSize.isAccessibilitySize {
                GeometryReader { geometry in
                    LocalArtwork(url: cover)
                        .frame(width: geometry.size.width * 0.68, height: geometry.size.height)
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .white, location: 0),
                                .init(color: .white, location: 0.44),
                                .init(color: .white.opacity(0.15), location: 0.80),
                                .init(color: .clear, location: 1)
                            ], startPoint: .leading, endPoint: .trailing)
                        }
                }
                .accessibilityHidden(true)
            }
        }
        .homeGlass(radius: 16, artwork: true)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// 根据完整卡片宽度测量右侧文字，避免链接标签按内容宽度收缩。
private struct HomeArtworkLayout: Layout {
    let minimumHeight: CGFloat
    let leadingFraction: CGFloat
    let padding: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(1, proposal.width ?? 320)
        let contentWidth = max(1, width * (1 - leadingFraction) - padding)
        let height = subviews.first?.sizeThatFits(.init(width: contentWidth, height: nil)).height ?? 0
        return CGSize(width: width, height: max(minimumHeight, height + padding * 2))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let contentWidth = max(1, bounds.width * (1 - leadingFraction) - padding)
        guard let content = subviews.first else { return }
        let size = content.sizeThatFits(.init(width: contentWidth, height: nil))
        content.place(at: CGPoint(x: bounds.minX + bounds.width * leadingFraction,
                                  y: bounds.midY - size.height / 2),
                      anchor: .topLeading, proposal: .init(width: contentWidth, height: size.height))
    }
}

/// 首页的静态氛围光，为玻璃提供粉、酒红与暖金色的透射背景。
struct HomeAtmosphere: View {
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
