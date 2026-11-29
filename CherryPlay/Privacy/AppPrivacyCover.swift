import SwiftUI
import UIKit

/// 在系统生成切换器快照前同步遮住窗口；遮罩复用，不在每次切换时创建或解码图片。
struct AppPrivacyCover: UIViewRepresentable {
    func makeUIView(context: Context) -> PrivacyCoverAnchor {
        let anchor = PrivacyCoverAnchor()
        return anchor
    }
    func updateUIView(_ uiView: PrivacyCoverAnchor, context: Context) {}
    static func dismantleUIView(_ uiView: PrivacyCoverAnchor, coordinator: ()) { uiView.removeCover() }
}

final class PrivacyCoverAnchor: UIView {
    private var observers: [NSObjectProtocol] = []
    private let cover = PrivacySnapshotView()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showCover() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeCover() }
        })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    isolated deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window else { removeCover(); return }
        if window.windowScene?.activationState != .foregroundActive { showCover() }
    }


    private func showCover() {
        guard let window else { return }
        UIView.performWithoutAnimation {
            cover.frame = window.bounds
            if cover.superview !== window { window.addSubview(cover) }
            window.bringSubviewToFront(cover)
            cover.layoutIfNeeded()
        }
    }

    func removeCover() {
        UIView.performWithoutAnimation { cover.removeFromSuperview() }
    }
}

/// 开屏、启动等待和隐私遮罩使用同一资源；不添加标题或其他视觉元素。
struct CherryCoverScene: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { PrivacySnapshotView() }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

private final class PrivacySnapshotView: UIView {
    private static let artwork = UIImage(named: "CherryCover")?.preparingForDisplay()
    private let image = UIImageView(image: PrivacySnapshotView.artwork)

    init() {
        super.init(frame: .zero)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isOpaque = true
        accessibilityViewIsModal = true
        backgroundColor = UIColor(red: 0.145, green: 0.16, blue: 0.25, alpha: 1)
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.isAccessibilityElement = false
        image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(image)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func layoutSubviews() {
        super.layoutSubviews()
        image.frame = bounds
    }
}
