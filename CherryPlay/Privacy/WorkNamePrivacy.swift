import SwiftUI

/// 只移除作品名的显示，不修改名称、搜索索引或排序数据，也不显示替代文字。
struct WorkNamePrivacy: ViewModifier {
    static let key = "privacy.hideWorkNames"
    var applies = true
    @AppStorage(WorkNamePrivacy.key) private var enabled = false
    @ViewBuilder func body(content: Content) -> some View {
        if !applies || !enabled { content }
    }
}
extension View {
    func workNamePrivacy(applies: Bool = true) -> some View { modifier(WorkNamePrivacy(applies: applies)) }
}
