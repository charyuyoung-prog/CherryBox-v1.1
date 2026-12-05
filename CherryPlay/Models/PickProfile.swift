import Foundation
import SwiftData

/// 用户的人物整理数据；与作品摘录分开，改名不会改变角色归并依据。
@Model
final class PickProfile {
    @Attribute(.unique) var catalogID: String = ""
    /// 独立的人物最爱，默认值支持现有资料库增量迁移。
    var isFavorite: Bool = false
    var trashedAt: Date? = nil
    /// 永久删除仍保留身份标记，防止作品原资料自动重建角色。
    var permanentlyDeleted: Bool = false
    /// 明确归并后的目标；原名片资料保留供核对，不在日常列表独立显示。
    var mergedIntoCatalogID: String? = nil
    var trashName: String? = nil
    /// 自动人物的来源锚点：官方声优／社团信息改变时仍关联同名人物。
    var automaticIdentityName: String?
    var sourceWorkID: UUID?
    var customName: String?
    var customActor: String?
    var customFields: Data?
    var customIntroduction: String?
    var detailLayout: Data? = nil
    var customTags: Data?
    var archivedEntryData: Data? = nil
    var customPhoto: Data?
    /// nil跟随作品封面，其他值使用App内置剪影。
    var silhouette: String?
    @Relationship(deleteRule: .nullify) var linkedWorks: [Work] = []
    /// 用户移除的自动作品关联，防止下次读取作品资料时重新加入。
    var excludedWorkIDs: Data? = nil

    init(catalogID: String) { self.catalogID = catalogID }
    var isManual: Bool { catalogID.hasPrefix("manual:") }
}

nonisolated struct PickProfileLayout: Codable, Equatable, Sendable {
    enum Section: String, Codable, CaseIterable, Sendable {
        case information, introduction, keywords

        var title: String {
            switch self {
            case .information: "基本信息"
            case .keywords: "关键词"
            case .introduction: "个人简介"
            }
        }
    }

    var sections = Section.allCases
    var usesCustomFieldOrder = false

    var valid: Bool { sections.count == Section.allCases.count && Set(sections) == Set(Section.allCases) }

    static func read(_ data: Data?) -> Self? {
        guard let data, let layout = try? JSONDecoder().decode(Self.self, from: data), layout.valid else { return nil }
        return layout
    }

    func displayFields(_ fields: [PickProfileField]) -> [PickProfileField] {
        usesCustomFieldOrder ? fields : PickProfileField.orderedForDisplay(fields)
    }
}

nonisolated struct PickProfileField: Codable, Equatable, Sendable {
    var label: String
    var value: String

    static let occupationLabel = "职业"
    static let occupationLabels = [occupationLabel, "職業", "工作", "occupation"]

    var isOccupation: Bool { Self.occupationLabels.contains(PickCatalog.normalized(label)) }

    /// 只规定显示顺序，不改写来源资料或用户保存的字段顺序。
    static func orderedForDisplay(_ fields: [Self]) -> [Self] {
        fields.enumerated().sorted { lhs, rhs in
            let left = lhs.element.displayPriority, right = rhs.element.displayPriority
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    private var displayPriority: Int {
        switch label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "年龄", "年齡", "年齢", "age": 0
        case "身高", "身長", "height": 1
        case "体重", "體重", "weight": 2
        case "职业", "職業", "工作", "occupation": 3
        case "喜好", "偏好", "爱好", "愛好", "兴趣", "興趣", "趣味", "好きなもの", "hobbies": 4
        default: 5
        }
    }
}

nonisolated enum PickSilhouette: String, CaseIterable, Identifiable {
    case short = "PortraitShort", wavy = "PortraitWavy", swept = "PortraitSwept"
    case buzz = "PortraitBuzz", cat = "PortraitCat", puppy = "PortraitPuppy"
    case long = "PortraitLong", ancient = "PortraitAncient", prince = "PortraitPrince", glasses = "PortraitGlasses"
    var id: Self { self }
    var title: String {
        switch self {
        case .short: "清爽短发"; case .wavy: "柔和卷发"; case .swept: "利落背头"
        case .buzz: "利落寸头"; case .cat: "猫耳男生"; case .puppy: "犬耳男生"
        case .long: "披肩长发"; case .ancient: "古风束发"; case .prince: "宫廷王子"; case .glasses: "斯文眼镜"
        }
    }
}
