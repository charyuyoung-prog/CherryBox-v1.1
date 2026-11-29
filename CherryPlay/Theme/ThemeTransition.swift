import UIKit

/// 只在内存中暂留切换前的画面；新主题一次绘制完成后，整页一起淡出。
@MainActor
final class ThemeTransition {
    private var snapshot: UIView?
    private var generation = 0
    private var inactiveObserver: NSObjectProtocol?

    init() {
        inactiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }

    isolated deinit {
        if let inactiveObserver { NotificationCenter.default.removeObserver(inactiveObserver) }
    }

    func prepare(in window: UIWindow) {
        guard window.windowScene?.activationState == .foregroundActive,
              !UIAccessibility.isReduceMotionEnabled,
              let next = window.snapshotView(afterScreenUpdates: false) else {
            cancel()
            return
        }
        // 连续切换时先取得当前可见画面，再撤下上一轮覆盖层。
        cancel()
        next.frame = window.bounds
        next.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        next.isUserInteractionEnabled = false
        next.accessibilityElementsHidden = true
        window.addSubview(next)
        snapshot = next
    }

    func fadeAfterUpdates() {
        let expected = generation
        // 让本次 SwiftUI 重绘和 UIKit 材质更新先完成，避免露出中间状态。
        DispatchQueue.main.async { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == expected, let snapshot = self.snapshot else { return }
                guard snapshot.window?.windowScene?.activationState == .foregroundActive else {
                    self.cancel()
                    return
                }
                UIView.animate(withDuration: 0.30, delay: 0,
                               options: [.curveEaseInOut, .allowUserInteraction]) {
                    snapshot.alpha = 0
                } completion: { [weak self] _ in
                    guard let self, self.generation == expected else { return }
                    self.cancel()
                }
            }
        }
    }

    func cancel() {
        generation += 1
        snapshot?.layer.removeAllAnimations()
        snapshot?.removeFromSuperview()
        snapshot = nil
    }
}
