import Foundation

/// CV 只在作品侧整理；原始资料用于身份锚点，用户覆盖用于展示与作者索引。
nonisolated enum WorkCV {
    static func split(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.replacingOccurrences(of: #"\s+/\s+"#, with: "、", options: .regularExpression).components(separatedBy: CharacterSet(charactersIn: "、,，;；\n／"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping }
            .filter { !$0.isEmpty && !["未填写", "未知", "不明", "暂无", "n/a", "-", "—"].contains(PickCatalog.normalized($0)) && seen.insert($0).inserted }
    }

    static func aliases(_ data: Data?) -> [String: String] {
        guard let data else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    /// 只在明确改名关系中兼容繁简／宽度写法，不改变人物身份，也不自动合并全库名字。
    static func aliasTarget(_ name: String, in aliases: [String: String]) -> String? {
        guard !aliases.isEmpty else { return nil }
        if let exact = aliases[name] { return exact }
        let key = spellingKey(name)
        let candidates = Set(aliases.filter { spellingKey($0.key) == key }.values)
        return candidates.count == 1 ? candidates.first : nil
    }

    private static func spellingKey(_ name: String) -> String {
        let simplified = name.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? name
        return PickCatalog.normalized(simplified)
    }

    static func canonicalNames(_ text: String, aliases: [String: String]) -> [String] {
        guard !aliases.isEmpty else { return split(text) }
        // 已是另一条改名关系的目标时保留，兼容 A→B、B→C 两位 CV 同时改名。
        let targets = Set(aliases.filter { $0.key != $0.value && !$0.value.isEmpty }.values)
        return split(split(text).map { targets.contains($0) ? $0 : (aliasTarget($0, in: aliases) ?? $0) }.joined(separator: "、"))
    }

    static func names(overview: WorkOverview, customCV: String?, customCVAliases: Data? = nil) -> [String] {
        let mapping = aliases(customCVAliases)
        if let customCV { return canonicalNames(customCV, aliases: mapping) }
        // 角色介绍也是作品原始资料；不读取角色名片自定义覆盖。
        let text = ["声优", "聲優", "CV"].compactMap { overview.fields[$0] }.joined(separator: "、")
        let explicit = WorkIntroduction.characters(from: overview.characters).map { PickCatalog.actor(for: $0) }
        return canonicalNames(([text] + explicit).joined(separator: "、"), aliases: mapping)
    }

    struct Draft: Identifiable, Sendable, Equatable {
        var id: String { original }
        let original: String
        var name: String
    }
    struct EditingDraft {
        let rows: [Draft]
        let additions: String
    }
    static func editingDraft(overview: WorkOverview, customCV: String?, customCVAliases: Data?) -> EditingDraft {
        let originals = names(overview: overview, customCV: nil)
        let effective = names(overview: overview, customCV: customCV, customCVAliases: customCVAliases)
        let mapping = aliases(customCVAliases)
        let rows = originals.map { original in
            Draft(original: original, name: aliasTarget(original, in: mapping)
                  ?? (effective.contains(original) ? original : (originals.count == 1 && effective.count == 1 ? effective[0] : "")))
        }
        let represented = Set(rows.map(\.name))
        return EditingDraft(rows: rows, additions: effective.filter { !represented.contains($0) }.joined(separator: "、"))
    }
    static func editedNames(_ rows: [Draft], additions: String) -> (names: String, aliases: [String: String]) {
        let mapping = Dictionary(uniqueKeysWithValues: rows.map { ($0.original, split($0.name).first ?? "") })
        // 草稿行已是目标写法；只清理补充区中仍沿用旧名的记录，避免 A→B、B→C 被二次转换。
        let effective = rows.map { mapping[$0.original] ?? "" } + canonicalNames(additions, aliases: mapping)
        return (split(effective.joined(separator: "、")).joined(separator: "、"), mapping)
    }

    static func roleActor(_ original: String, overview: WorkOverview, customCV: String?, singleRole: Bool, customCVAliases: Data? = nil) -> String {
        let actors = names(overview: overview, customCV: customCV, customCVAliases: customCVAliases)
        let explicit = split(original)
        if explicit.count == 1, let target = aliasTarget(explicit[0], in: aliases(customCVAliases)) {
            return actors.contains(target) ? target : ""
        }
        // 仅保留作品名单里有明确对应的单个 CV；单角色且唯一 CV 可确定，无需猜配对。
        if explicit.count == 1, actors.contains(explicit[0]) { return explicit[0] }
        if singleRole, actors.count == 1 { return actors[0] }
        return ""
    }
}
