import SwiftUI
import UIKit

/// 默认竖屏；只有正在显示播放器时开放横屏，不更改设备自身的方向锁。
@MainActor
enum AppOrientation {
    static var supported: UIInterfaceOrientationMask = .portrait
    private static weak var appliedScene: UIWindowScene?
    private static var appliedMask: UIInterfaceOrientationMask?
    private static var isReturningToPortrait = false

    static func update(playerVisible: Bool, in scene: UIWindowScene?) {
        let target: UIInterfaceOrientationMask = playerVisible ? .allButUpsideDown : .portrait
        supported = target
        guard let scene else { return }
        guard appliedMask != target || appliedScene !== scene else { return }
        appliedScene = scene
        appliedMask = target
        notifyControllers(in: scene)
    }

    private static func notifyControllers(in scene: UIWindowScene) {
        var controller = scene.windows.first(where: \.isKeyWindow)?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            if let presented = current.presentedViewController { controller = presented }
            else if let tab = current as? UITabBarController { controller = tab.selectedViewController }
            else if let navigation = current as? UINavigationController { controller = navigation.visibleViewController }
            else { controller = current.children.first(where: { $0.viewIfLoaded?.window != nil }) }
        }
    }

    /// 一次点击使用固定目标；等待方向支持生效，短暂拒绝时仅补试一次。
    static func rotatePlayer(in scene: UIWindowScene) async -> Bool {
        guard !isReturningToPortrait else { return false }
        let target: UIInterfaceOrientationMask = scene.interfaceOrientation.isLandscape ? .portrait : .landscapeRight
        update(playerVisible: true, in: scene)
        for attempt in 0..<2 {
            guard !Task.isCancelled, !isReturningToPortrait, scene.activationState == .foregroundActive else { return false }
            notifyControllers(in: scene)
            // setNeedsUpdate只标记更新；让下一轮主线程先处理，并等待已有页面转换。
            for _ in 0..<40 {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
                guard !isReturningToPortrait else { return false }
                if scene.windows.first(where: \.isKeyWindow)?.rootViewController?.transitionCoordinator == nil { break }
            }
            guard !Task.isCancelled, !isReturningToPortrait else { return false }
            if matches(target, in: scene) { return true }
            var rejected = false
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in rejected = true }
            for _ in 0..<40 {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
                guard !isReturningToPortrait else { return false }
                if matches(target, in: scene) { return true }
                if rejected { break }
            }
            // 超时不叠加新请求；只有收到拒绝后，才等待并补试。
            guard rejected, attempt == 0 else { return false }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return false }
        }
        return false
    }

    private static func matches(_ target: UIInterfaceOrientationMask, in scene: UIWindowScene) -> Bool {
        guard let window = scene.windows.first(where: \.isKeyWindow) else { return false }
        if target == .portrait { return scene.interfaceOrientation == .portrait && window.bounds.height > window.bounds.width }
        return scene.interfaceOrientation == .landscapeRight && window.bounds.width > window.bounds.height
    }

    /// 先在播放器内完成竖屏转换，完成后调用方才切页；超时不强行切换。
    static func returnToPortrait(in scene: UIWindowScene?) async -> Bool {
        guard let scene, let window = scene.windows.first(where: \.isKeyWindow) else { return false }
        isReturningToPortrait = true
        defer { isReturningToPortrait = false }
        update(playerVisible: false, in: scene)
        if scene.interfaceOrientation != .portrait {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        }
        for _ in 0..<60 {
            guard !Task.isCancelled else { return false }
            if scene.interfaceOrientation == .portrait,
               window.bounds.height > window.bounds.width,
               window.rootViewController?.transitionCoordinator == nil {
                return true
            }
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return false }
        }
        return false
    }
}

/// 等 TabView 的播放器控制器真正出现后才开放横屏，资料库不会先旋转。
struct PlayerOrientationActivation: UIViewControllerRepresentable {
    let appeared: (UIWindowScene?) -> Void

    func makeUIViewController(context: Context) -> Controller { Controller(appeared: appeared) }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.appeared = appeared }

    final class Controller: UIViewController {
        var appeared: (UIWindowScene?) -> Void
        init(appeared: @escaping (UIWindowScene?) -> Void) {
            self.appeared = appeared
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func loadView() { view = UIView(); view.isUserInteractionEnabled = false }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            appeared(view.window?.windowScene)
        }
    }
}

final class OrientationAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppOrientation.supported
    }
}

/// 取得当前视图所在的窗口，方向请求不依赖全局窗口查找。
struct WindowSceneReader: UIViewRepresentable {
    let resolved: (UIWindowScene?) -> Void

    func makeUIView(context: Context) -> SceneView {
        let view = SceneView()
        view.resolved = resolved
        return view
    }

    func updateUIView(_ uiView: SceneView, context: Context) { uiView.resolved = resolved }

    final class SceneView: UIView {
        var resolved: ((UIWindowScene?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            let scene = window?.windowScene
            DispatchQueue.main.async { [weak self] in self?.resolved?(scene) }
        }
    }
}
