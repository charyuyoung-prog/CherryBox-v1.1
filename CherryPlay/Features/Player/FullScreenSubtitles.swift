import SwiftUI
import UIKit

/// 全屏字幕只浏览当前音轨的内存台词，不创建第二个播放器。
struct FullScreenSubtitles: View {
    var coveredBottom: CGFloat = 0
    var locatorTrailingInset: CGFloat = 0
    var onToggleControls: (() -> Void)? = nil
    var inline = false
    var inlineFocusY: CGFloat? = nil
    var centersReadingPosition = false
    var captionAlignment: NSTextAlignment? = nil
    var singleCaption = false
    var threeSegments = false
    var fontSizeOverride: CGFloat? = nil
    var horizontalInset: CGFloat? = nil
    var focusY: CGFloat? = nil
    var locatorBottomInset: CGFloat = 0
    var singleTopInset: CGFloat = 0
    var topAlignedFocus = false
    var usesDefaultPlayerStyling = false
    var usesSoftSubtitleGlow = false
    var inactiveTextOpacityScale: Double = 1
    var keepsReadingMaskWhileBrowsing = false
    var subtitleGlowScale: Float = 1
    var extendsSingleWindowPastBottom = false
    var singleCaptionBottomY: CGFloat? = nil
    var singleCaptionPadding: CGFloat = 30
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var followsPlayback = true
    // 固定排版字号，当前句高亮不会改变换行或列表占位。
    @ScaledMetric(relativeTo: .title2) private var subtitleScale: CGFloat = 1
    private var landscape: Bool { verticalSizeClass == .compact }
    private var readingAnchor: CGFloat { landscape || inline || centersReadingPosition ? 0.5 : 0.26 }

    private func readingList(size: CGSize) -> some View {
        let cues = player.subtitles.cues
        let activeID = player.currentSubtitle?.id
        let index = player.subtitles.readingIndex(at: activeID == nil ? player.currentTime : 0, currentCueID: activeID)
        let inlineFontSize: CGFloat = landscape && !usesDefaultPlayerStyling ? 24 : 22
        return SubtitleReadingList(cues: cues, activeID: activeID, readingIndex: index,
                        trackID: player.currentTrack?.id, seekRevision: player.seekRevision,
                        size: size, fontSize: fontSizeOverride ?? subtitleScale * (inline ? inlineFontSize : 26),
                        leadingInset: horizontalInset ?? (landscape ? 16 : 8),
                        anchor: (focusY ?? inlineFocusY).map { min(0.95, max(0.05, $0 / max(1, size.height))) } ?? readingAnchor,
                        inline: inline, alignment: captionAlignment ?? (inline ? (landscape ? .justified : .center) : .left),
                        singleCaption: singleCaption, threeSegments: threeSegments, coveredBottom: coveredBottom, singleTopInset: singleTopInset, topAlignedFocus: topAlignedFocus,
                        usesSoftSubtitleGlow: usesDefaultPlayerStyling || usesSoftSubtitleGlow,
                        stabilizesBrowseOpacity: topAlignedFocus || usesSoftSubtitleGlow,
                        inactiveTextOpacityScale: inactiveTextOpacityScale,
                        keepsReadingMaskWhileBrowsing: keepsReadingMaskWhileBrowsing,
                        subtitleGlowScale: subtitleGlowScale,
                        extendsSingleWindowPastBottom: extendsSingleWindowPastBottom,
                        singleCaptionBottomY: singleCaptionBottomY, singleCaptionPadding: singleCaptionPadding,
                        followsPlayback: followsPlayback, reduceMotion: reduceMotion, theme: theme,
                        onBrowse: { followsPlayback = false },
                        onSelect: { cue in player.seek(to: cue.start); followsPlayback = true },
                        onToggleControls: { onToggleControls?() })
    }

    var body: some View {
        let cues = player.subtitles.cues
        GeometryReader { geometry in
            ZStack(alignment: .bottomTrailing) {
                if cues.isEmpty {
                    Text(player.subtitleMessage ?? "未找到字幕")
                        .foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle()).onTapGesture { onToggleControls?() }
                } else {
                    readingList(size: geometry.size)
                    if !followsPlayback {
                        Button { followsPlayback = true } label: {
                            Image(systemName: "scope").frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .background(theme.palette.surface.opacity(0.94), in: Circle())
                        }.foregroundStyle(theme.palette.accent).accessibilityLabel("回到当前字幕")
                            .buttonStyle(.plain).padding(.trailing, max(singleCaption ? 8 : 0, locatorTrailingInset))
                            .padding(.bottom, locatorBottomInset)
                    }
                }
            }
        }
        .onChange(of: SubtitleFollowTarget(trackID: player.currentTrack?.id, seekRevision: player.seekRevision)) {
            followsPlayback = true
        }
    }
}

private struct SubtitleFollowTarget: Equatable {
    let trackID: UUID?
    let seekRevision: UInt
}

/// 保留封面区域，渐隐后透出播放器共用的日夜背景。
struct SubtitleCoverBackground: View {
    let url: URL?
    let landscape: Bool
    var placement: PlayerArtworkPlacement? = nil

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                LocalArtwork(url: url, placement: placement == PlayerArtworkPlacement() ? nil : placement,
                             hidesPlaceholderWhileLoading: true)
                    .frame(width: landscape ? geometry.size.width * 0.6 : geometry.size.width,
                           height: landscape ? geometry.size.height : geometry.size.height * 0.54)
                    .scaleEffect(1.04, anchor: .top)
                    .clipped()
                    .mask {
                        if landscape {
                            // 两侧都沿弧线连续羽化，右侧在图片边缘完全透明，不裁切模糊尾部。
                            PlayerCoverEdgeFade(edge: .trailing, feather: 64, depth: 26)
                                .mask { PlayerCoverEdgeFade(edge: .leading, feather: 38, depth: 18, imageVisibilityBoost: 0.10, softTail: true) }
                        } else {
                            PlayerCoverEdgeFade(edge: .top, feather: 27, depth: 24, imageVisibilityBoost: 0.10, softTail: true)
                            .mask {
                                GeometryReader { mask in
                                    Ellipse().fill(.white)
                                        .frame(width: mask.size.width * 1.8, height: mask.size.height * 1.9)
                                        .position(x: mask.size.width / 2, y: mask.size.height * 0.02)
                                        .blur(radius: mask.size.height * 0.04)
                                        .mask(LinearGradient(stops: [
                                            .init(color: .white, location: 0),
                                            .init(color: .white, location: 0.82),
                                            .init(color: .white.opacity(0.65), location: 0.90),
                                            .init(color: .white.opacity(0.20), location: 0.96),
                                            .init(color: .clear, location: 0.99),
                                            .init(color: .clear, location: 1)
                                        ], startPoint: .top, endPoint: .bottom))
                                }
                            }
                        }
                    }
            }.clipped()
        }.ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// 沿弧线逐渐显露图片；普通边缘完全隐去原图，柔化边缘保留少量图片细节。
struct PlayerCoverEdgeFade: View {
    enum Edge { case top, leading, trailing, bottom }
    let edge: Edge
    let feather: CGFloat
    let depth: CGFloat
    var inset: CGFloat = 0
    var imageVisibilityBoost: Double = 0
    var softTail = false

    var body: some View {
        Canvas { context, size in
            let top = edge == .top || edge == .bottom
            let length = top ? size.width : size.height
            guard length > 0 else { return }
            let depth = min(depth, length * 0.065)
            let steps = softTail ? 32 : 8
            let tailLength: CGFloat = softTail ? 2.5 : 1
            let gradient = Gradient(stops: (0...steps).map { index in
                let location = Double(index) / Double(steps)
                let progress = location * Double(tailLength)
                // 柔化模式在屏幕边缘也保留淡淡的原图，避免只剩深色背景。
                // 然后缓慢显露，并以很淡的尾部接入原图。
                let opacity = softTail
                    ? (index == steps ? 1 : 0.18 + 0.82 * (1 - exp(-1.5 * progress * progress)))
                    : progress * progress * (3 - 2 * progress)
                let liftedOpacity = opacity + imageVisibilityBoost * 4 * opacity * (1 - opacity)
                return .init(color: .white.opacity(liftedOpacity),
                             location: location)
            })
            // 每条切片使用连续渐变，弧线只改变起止位置，不拼接透明度色带。
            for index in 0..<Int(ceil(length)) {
                let position = CGFloat(index)
                let normalized = 2 * (position + 0.5) / length - 1
                let curve = inset + depth * normalized * normalized
                // 柔化时从实际图片边缘开始淡入，弧线改变过渡宽度，避免先出现一整条实色带。
                let fadeStart: CGFloat = softTail ? 0 : curve
                let fadeLength = (softTail ? feather + curve : feather) * tailLength
                let rectangle = top
                    ? CGRect(x: position, y: 0, width: 1, height: size.height)
                    : CGRect(x: 0, y: position, width: size.width, height: 1)
                let start: CGPoint, end: CGPoint
                if edge == .bottom {
                    start = CGPoint(x: position, y: size.height - fadeStart)
                    end = CGPoint(x: position, y: size.height - fadeStart - fadeLength)
                } else if top {
                    start = CGPoint(x: position, y: fadeStart)
                    end = CGPoint(x: position, y: fadeStart + fadeLength)
                } else if edge == .trailing {
                    start = CGPoint(x: size.width - fadeStart, y: position)
                    end = CGPoint(x: size.width - fadeStart - fadeLength, y: position)
                } else {
                    start = CGPoint(x: fadeStart, y: position)
                    end = CGPoint(x: fadeStart + fadeLength, y: position)
                }
                context.fill(Path(rectangle), with: .linearGradient(gradient, startPoint: start, endPoint: end),
                             style: FillStyle(antialiased: false))
            }
        }
    }
}
