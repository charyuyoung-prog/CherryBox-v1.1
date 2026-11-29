import Foundation

nonisolated enum PickTagCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    // 保留已存储的分类标识，本阶段只调整显示名称，不改写用户的旧标签。
    case identity, attribute, occupation, other
    var id: Self { self }
    var title: String {
        switch self { case .identity: "关系"; case .attribute: "人设"; case .occupation: "恋爱"; case .other: "偏好" }
    }
    var searchPrompt: String {
        switch self {
        case .identity: "与你的身份、交往或相识关系"
        case .attribute: "年龄定位、性格与气质类型"
        case .occupation: "感情倾向、追求方式与恋爱发展"
        case .other: "玩法、表现与声音魅力"
        }
    }
}

/// 分类只自定义展示文案，标签的持久身份继续使用原始分类值。
nonisolated struct PickTagCategoryText: Codable, Equatable, Sendable {
    var title: String
    var description: String
}
nonisolated struct PickTagCategoryTexts: Equatable, Sendable {
    var values: [String: PickTagCategoryText] = [:]
    func title(_ category: PickTagCategory) -> String { values[category.rawValue]?.title ?? category.title }
    func description(_ category: PickTagCategory) -> String { values[category.rawValue]?.description ?? category.searchPrompt }
    static func read(_ data: Data?) -> Self {
        guard let data, let values = try? JSONDecoder().decode([String: PickTagCategoryText].self, from: data) else { return Self() }
        return Self(values: values)
    }
    static func valid(_ data: Data) -> Bool {
        guard let values = try? JSONDecoder().decode([String: PickTagCategoryText].self, from: data) else { return false }
        return values.allSatisfy { PickTagCategory(rawValue: $0.key) != nil && !$0.value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// 颜色独立于分类和筛选身份；旧标签没有颜色时继续使用主题色。
nonisolated enum PickTagColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case rose, lavender, blue, mint, gold, gray
    var id: Self { self }
    var title: String {
        switch self { case .rose: "玫瑰"; case .lavender: "紫藤"; case .blue: "雾蓝"; case .mint: "薄荷"; case .gold: "暖金"; case .gray: "灰色" }
    }
}

nonisolated struct PickTag: Codable, Identifiable, Equatable, Sendable {
    var category: PickTagCategory
    var name: String
    var color: PickTagColor? = nil
    // 同分类的全角/半角、大小写及空白差异共用筛选身份，不依赖数组位置。
    var id: String { category.rawValue + ":" + PickCatalog.normalized(name) }
}

/// 标签完全由用户维护；资料刷新和头像更改不参与标签生成。
nonisolated enum PickTags {
    /// 标签库默认候选，不会自动添加到任何人物档案。
    static let builtIn: [PickTag] = PickTagCategory.allCases.flatMap { category in
        let names: [String] = switch category {
        case .identity:
            ["男友", "丈夫", "青梅竹马", "朋友", "邻居", "同学", "同事", "上司", "前辈", "后辈"]
        case .attribute:
            ["年上", "年下", "温柔系", "开朗系", "傲娇", "腹黑", "病娇", "犬系", "小恶魔", "精英系"]
        case .occupation:
            ["暗恋", "初恋", "一见钟情", "溺爱", "专一", "占有欲", "重爱", "蓄意引诱", "久别重逢", "旧情复燃"]
        case .other:
            ["DT", "甘 S", "抖 S", "言语挑逗", "喘息模仿", "束缚", "玩具", "高潮控制", "舔舐系", "方言"]
        }
        return names.map { PickTag(category: category, name: $0) }
    }

    static func unique(_ tags: [PickTag]) -> [PickTag] {
        var seen = Set<String>()
        return tags.compactMap { tag in
            let clean = PickTag(category: tag.category, name: tag.name.trimmingCharacters(in: .whitespacesAndNewlines), color: tag.color)
            guard !clean.name.isEmpty, seen.insert(clean.id).inserted else { return nil }
            return clean
        }
    }

    static func read(_ data: Data?) -> [PickTag] {
        guard let data, let tags = try? JSONDecoder().decode([PickTag].self, from: data) else { return [] }
        return unique(tags)
    }

    static func valid(_ data: Data) -> Bool {
        guard let tags = try? JSONDecoder().decode([PickTag].self, from: data) else { return false }
        return tags.allSatisfy { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && Set(tags.map(\.id)).count == tags.count
    }

    static func options(_ entries: [PickEntry], category: PickTagCategory) -> [PickTag] {
        unique(entries.flatMap(\.tags).filter { $0.category == category })
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 按标签身份精确匹配，同名不同分类分开；颜色不影响合集成员。
    static func matching(_ entries: [PickEntry], tag: PickTag) -> [PickEntry] {
        entries.filter { $0.tags.contains { $0.id == tag.id } }
    }

    static func priority(_ tags: [PickTag]) -> [PickTag] {
        PickTagCategory.allCases.flatMap { category in tags.filter { $0.category == category } }
    }
}
