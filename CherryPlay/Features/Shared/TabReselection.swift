import SwiftUI
import UIKit

/// 接收底栏重复选择，只滚动当前可见页面，不弹出导航栈。
struct TabReselection: UIViewControllerRepresentable {
    var request = 0
    func makeUIViewController(context: Context) -> ObserverController { ObserverController() }
    func updateUIViewController(_ controller: ObserverController, context: Context) {
        controller.installWhenAttached()
        controller.handleReselection(request)
    }

    static func dismantleUIViewController(_ controller: ObserverController, coordinator: ()) {
        controller.detach()
    }

    final class ObserverController: UIViewController, UIGestureRecognizerDelegate {
        private var lastRequest = 0
        func handleReselection(_ request: Int) {
            guard request != lastRequest else { return }
            lastRequest = request
            DispatchQueue.main.async { [weak self] in
                self?.install()
                self?.reselected()
            }
        }
        private weak var observedTab: UITabBarController?
        private lazy var repeatTap: UITapGestureRecognizer = {
            let recognizer = UITapGestureRecognizer(target: self, action: #selector(reselected))
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = true
            recognizer.delaysTouchesBegan = true
            return recognizer
        }()

        override func loadView() {
            let observer = AttachmentView()
            observer.owner = self
            view = observer
            view.isUserInteractionEnabled = false
        }
        private final class AttachmentView: UIView {
            weak var owner: ObserverController?
            override func didMoveToWindow() {
                super.didMoveToWindow()
                owner?.installWhenAttached()
            }
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            installWhenAttached()
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            installWhenAttached()
        }

        func installWhenAttached() {
            // SwiftUI 安排父控制器后再寻找原生底栏，不依赖私有类名。
            DispatchQueue.main.async { [weak self] in self?.install() }
        }
        private func install() {
            guard viewIfLoaded?.window != nil else { return }
            var root: UIViewController = self
            while let parent = root.parent { root = parent }
            guard let tab = findTab(in: root), observedTab !== tab else { return }
            repeatTap.view?.removeGestureRecognizer(repeatTap)
            observedTab = tab
            tab.tabBar.addGestureRecognizer(repeatTap)
        }
        func detach() {
            repeatTap.view?.removeGestureRecognizer(repeatTap)
            observedTab = nil
        }
        private func findTab(in controller: UIViewController) -> UITabBarController? {
            if let tab = controller as? UITabBarController { return tab }
            for child in controller.children {
                if let tab = findTab(in: child) { return tab }
            }
            return nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let tab = observedTab, [0, 1, 3].contains(tab.selectedIndex),
                  let items = tab.tabBar.items, !items.isEmpty else { return false }
            // 只拦截已选中的底栏按钮；普通切页仍由原生 TabView 处理。
            let point = touch.location(in: tab.tabBar)
            let controls = tab.tabBar.subviews.compactMap { $0 as? UIControl }
                .sorted { $0.frame.minX < $1.frame.minX }
            let index: Int?
            if controls.count == items.count {
                index = controls.firstIndex { $0.frame.contains(point) }
            } else {
                let width = tab.tabBar.bounds.width / CGFloat(items.count)
                index = width > 0 ? Int(point.x / width) : nil
            }
            return index == tab.selectedIndex
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // 重复点击先处理滚动，避免系统先执行退回根页。
            true
        }
        @objc private func reselected() {
            guard let controller = observedTab?.selectedViewController else { return }
            scrollToTop(in: controller.view)
        }

        private func scrollToTop(in view: UIView) {
            func scrollViews(in view: UIView) -> [UIScrollView] {
                guard !view.isHidden, view.alpha > 0, view.window != nil else { return [] }
                let current = (view as? UIScrollView).map { [$0] } ?? []
                return current + view.subviews.flatMap { scrollViews(in: $0) }
            }
            let visible = scrollViews(in: view).filter {
                $0.isScrollEnabled && $0.contentSize.height + $0.adjustedContentInset.top + $0.adjustedContentInset.bottom > $0.bounds.height
                && !$0.convert($0.bounds, to: view).intersection(view.bounds).isEmpty
            }
            guard let scroll = visible.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }) else { return }
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: -scroll.adjustedContentInset.top), animated: true)
        }
    }
}
