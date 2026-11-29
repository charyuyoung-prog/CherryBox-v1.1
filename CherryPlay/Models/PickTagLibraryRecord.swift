import Foundation
import SwiftData

/// 全局标签外观与库内候选；人物档案仍保存标签关联。
@Model final class PickTagLibraryRecord {
    @Attribute(.unique) var key: String = "global"
    var definitions: Data? = nil
    /// 防止已删除或改名的内置候选再次出现。
    var deletedTagIDs: Data? = nil
    /// 分类内候选顺序；独立于人物已选标签的顺序和颜色。
    var tagOrder: Data? = nil
    var categoryTexts: Data? = nil
    init() {}
}
