import SwiftUI

private struct PlaybackContentClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}
private struct PlaybackInputActivityKey: EnvironmentKey {
    static let defaultValue: (Bool) -> Void = { _ in }
}
extension EnvironmentValues {
    var setPlaybackInputActive: (Bool) -> Void {
        get { self[PlaybackInputActivityKey.self] }
        set { self[PlaybackInputActivityKey.self] = newValue }
    }
    var playbackContentClearance: CGFloat {
        get { self[PlaybackContentClearanceKey.self] }
        set { self[PlaybackContentClearanceKey.self] = newValue }
    }
}
private struct PlaybackContentPadding: ViewModifier {
    @Environment(\.playbackContentClearance) private var clearance
    func body(content: Content) -> some View { content.padding(.bottom, clearance) }
}
extension View {
    /// 只加在纵向滚动内容上；悬浮菜单不会缩短页面或遮住末尾操作。
    func playbackContentPadding() -> some View { modifier(PlaybackContentPadding()) }
}
