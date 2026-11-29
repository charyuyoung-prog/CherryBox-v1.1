import SwiftUI

/// 与系统开屏和隐私遮罩共用画面，资料库准备完成即退出。
struct StartupView: View {
    var body: some View {
        CherryCoverScene().ignoresSafeArea()
            .accessibilityLabel("正在准备 CherryBox")
    }
}
