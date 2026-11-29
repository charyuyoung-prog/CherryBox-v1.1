import Foundation

/// 过滤旧资料中的出演分类字段。
nonisolated enum WorkRoleAppearance {
    static func isClassificationField(label: String, value: String) -> Bool {
        let key = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["出演", "出演身份", "出演区分"].contains(key) { return true }
        guard ["角色定位", "役割"].contains(key) else { return false }
        return ["未区分", "未知", "unspecified", "主演", "主角", "主役", "lead", "main",
                "客串", "友情出演", "ゲスト", "guest", "cameo"]
            .contains(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}
