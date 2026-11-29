import SwiftUI
import AVKit

/// 在主页面持续挂载原生画中画图层，菜单可以直接开启和关闭。
struct FloatingSubtitleView: View {
    let controller: FloatingSubtitleController
    @Environment(PlaybackStore.self) private var player
    let restorePlayer: () -> Void

    var body: some View {
        SubtitlePreview(layer: controller.displayLayer)
            .frame(width: 16, height: 9)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { controller.prepare(player: player, restore: restorePlayer) }
            .onDisappear { controller.close() }
    }
}

private struct SubtitlePreview: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    func makeUIView(context: Context) -> SubtitlePreviewHost {
        let view = SubtitlePreviewHost()
        view.subtitleLayer = layer
        view.layer.addSublayer(layer)
        return view
    }
    func updateUIView(_ view: SubtitlePreviewHost, context: Context) { view.setNeedsLayout() }
}

private final class SubtitlePreviewHost: UIView {
    var subtitleLayer: AVSampleBufferDisplayLayer?
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        subtitleLayer?.frame = bounds
        CATransaction.commit()
    }
}
