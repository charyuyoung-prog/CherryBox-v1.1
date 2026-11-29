import Foundation

/// 首页经典题头的本地文字设置；空输入恢复对应默认文案。
nonisolated enum HomeHeaderPreferences {
    static let enabledKey = "home.header.enabled"
    static let titleKey = "home.header.title"
    static let greetingKey = "home.header.greeting"
    static let invitationKey = "home.header.invitation"
    static let defaults = [titleKey: "Cherry", greetingKey: "欢迎回来。", invitationKey: "今天...想见谁呢？"]
    static let limits = [titleKey: 40, greetingKey: 100, invitationKey: 100]

    static func normalized(_ value: String, for key: String) -> String {
        let clean = value.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? defaults[key] ?? "" : String(clean.prefix(limits[key] ?? 100))
    }

    static func valid(_ value: String, for key: String) -> Bool {
        guard let limit = limits[key] else { return false }
        return value.count <= limit && !value.contains(where: { $0.isNewline })
    }
}
