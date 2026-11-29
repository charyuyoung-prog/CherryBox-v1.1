import SwiftUI
import UIKit

/// 只向按钮所在窗口请求旋转；不修改设备方向或全局方向锁。
struct PlayerRotationButton: View {
    var windowScene: UIWindowScene? = nil
    var showsTitle = false
    var circular = false
    var outlined = false
    var toolHitWidth: CGFloat? = nil
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var scene: UIWindowScene?
    @State private var error: String?
    @State private var rotationTask: Task<Void, Never>?
    @State private var isRotating = false

    var body: some View {
        Button {
            guard !isRotating, let scene = windowScene ?? scene else { return }
            isRotating = true
            error = nil
            rotationTask = Task { @MainActor in
                let completed = await AppOrientation.rotatePlayer(in: scene)
                guard !Task.isCancelled else { return }
                isRotating = false
                rotationTask = nil
                if !completed, AppOrientation.supported == .allButUpsideDown {
                    error = "暂时无法切换屏幕方向，请稍后再试。"
                }
            }
        } label: {
            if outlined {
                RosterToolIcon(symbol: verticalSizeClass == .compact ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate",
                               active: true, subdued: true, enlarged: toolHitWidth != nil, hitWidth: toolHitWidth)
            } else if showsTitle {
                Label(verticalSizeClass == .compact ? "切换竖屏" : "切换横屏",
                      systemImage: verticalSizeClass == .compact ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
            } else if circular {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 25, weight: .medium)).foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(Color.red, in: Circle())
            } else {
                Image(systemName: verticalSizeClass == .compact ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
        }
        .disabled(isRotating)
        .accessibilityLabel(verticalSizeClass == .compact ? "切换竖屏" : "切换横屏")
        .background(WindowSceneReader { scene = $0 }.frame(width: 0, height: 0))
        .onDisappear {
            rotationTask?.cancel()
            rotationTask = nil
            isRotating = false
        }
        .alert("屏幕方向", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }
}
