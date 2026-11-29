import Foundation

nonisolated enum HomeModulePreferences {
    static let key = "home.modules.order"
    static let hiddenKey = "home.modules.hidden"
    enum Module: String, CaseIterable, Identifiable, Sendable {
        case header, greeting, continuing, duty, invitation, newcomer, ranking, reunion, later
        var id: String { rawValue }
        var title: String {
            switch self {
            case .header: "首页题头"
            case .greeting: "人物问候"
            case .continuing: "继续指名"
            case .duty: "本日出勤"
            case .invitation: "今天想见"
            case .newcomer: "最近加入"
            case .ranking: "我的指名榜"
            case .reunion: "好久不见"
            case .later: "稍后再听"
            }
        }
    }
    // header保留为旧存档标识；不再属于可选模块或排序内容。
    static var selectableModules: [Module] { Module.allCases.filter { $0 != .header } }

    static func read(_ value: String) -> [Module] {
        guard value.utf8.count <= 4096, let data = value.data(using: .utf8),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return selectableModules }
        var seen = Set<Module>()
        let requested = names.compactMap(Module.init(rawValue:))
            .filter { $0 != .header && seen.insert($0).inserted }
        return requested + selectableModules.filter { !seen.contains($0) }
    }
    static func encoded(_ order: [Module]) throws -> String {
        guard order.count == selectableModules.count, Set(order) == Set(selectableModules) else { throw CocoaError(.coderInvalidValue) }
        return String(decoding: try JSONEncoder().encode(order.map(\.rawValue)), as: UTF8.self)
    }
    static func headerEnabled(_ enabled: Bool, legacyHidden: String) -> Bool {
        enabled && !hidden(legacyHidden).contains(.header)
    }
    static func hidden(_ value: String) -> Set<Module> {
        guard validEncoded(value), let data = value.data(using: .utf8),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(names.compactMap(Module.init(rawValue:)))
    }
    static func encodedHidden(_ modules: Set<Module>) throws -> String {
        String(decoding: try JSONEncoder().encode(Module.allCases.filter { modules.contains($0) }.map(\.rawValue)), as: UTF8.self)
    }
    static func validEncoded(_ value: String) -> Bool {
        if value.isEmpty { return true }
        guard value.utf8.count <= 4096, let data = value.data(using: .utf8),
              let names = try? JSONDecoder().decode([String].self, from: data), names.count <= 32,
              Set(names).count == names.count else { return false }
        return names.allSatisfy { Module(rawValue: $0) != nil }
    }
}
