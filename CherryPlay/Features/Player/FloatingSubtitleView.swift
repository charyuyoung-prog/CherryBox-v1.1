import SwiftUI
import AVKit

/// 在主页面持续挂载原生画中画图层，菜单可以直接开启和关闭。
struct FloatingSubtitleView: View {
    let controller: FloatingSubtitleController
    @Environment(PlaybackStore.self) private var player
    let restorePlayer: () -> Void

    var body: some View {
        SubtitlePreview(layer: controller.displayLayer)
            .frame(width: 160, height: 90)
            .opacity(controller.requested && !controller.active ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { controller.prepare(player: player, restore: restorePlayer) }
            .onDisappear { controller.close() }
    }
}

private struct SubtitlePreview: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    func makeUIView(context: Context) -> SubtitlePreviewHost {
        SubtitlePreviewHost()
    }

    func updateUIView(_ view: SubtitlePreviewHost, context: Context) {
        view.attach(layer)
    }
}

private final class SubtitlePreviewHost: UIView {
    private var subtitleLayer: AVSampleBufferDisplayLayer?

    func attach(_ layer: AVSampleBufferDisplayLayer) {
        guard subtitleLayer !== layer else { return }
        subtitleLayer?.removeFromSuperlayer()
        subtitleLayer = layer
        self.layer.addSublayer(layer)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        subtitleLayer?.frame = bounds
        CATransaction.commit()
    }
}
