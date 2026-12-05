import Foundation

/// 使用库存数量和已保存的关联状态，不在筛选或卡片绘制时访问媒体文件。
nonisolated enum LibraryAudioFilter: String, CaseIterable, Identifiable {
    static let selectionKey = "library.audioFilter"
    static let defaultHideWithoutAudioKey = "library.defaultHideWithoutAudio"
    // 保留旧 rawValue，兼容已经保存的筛选偏好；nonArchive 只用于默认过滤。
    case all, nonArchive, withAudio, online, withoutAudio, withoutCharacters
    static let allCases: [Self] = [.all, .withAudio, .online, .withoutAudio]
    /// 无角色仅用于作品页，人物与其他来源筛选继续使用原四项。
    static let workCases: [Self] = allCases + [.withoutCharacters]
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "全部"
        case .nonArchive: "本地或在线"
        case .withAudio: "本地"
        case .online: "在线"
        case .withoutAudio: "纯档案"
        case .withoutCharacters: "无角色"
        }
    }
    func matches(audioCount: Int, fileCount: Int? = nil, hasOpenListSource: Bool = false, hasCharacters: Bool = true) -> Bool {
        switch self {
        case .withoutCharacters: !hasCharacters
        case .all: true
        case .nonArchive: (fileCount ?? audioCount) > 0 || hasOpenListSource
        case .withAudio: (fileCount ?? audioCount) > 0
        case .online: hasOpenListSource
        case .withoutAudio: (fileCount ?? audioCount) == 0 && !hasOpenListSource
        }
    }
    /// 角色关联多部作品时，有任一部符合即可；重复关联不会增加人数。
    func matches(workIDs: [UUID], audioCounts: [UUID: Int], fileCounts: [UUID: Int] = [:], openListWorkIDs: Set<UUID> = []) -> Bool {
        self == .all || workIDs.contains { id in
            audioCounts[id].map { matches(audioCount: $0, fileCount: fileCounts[id], hasOpenListSource: openListWorkIDs.contains(id)) } ?? false
        }
    }
}

enum LibraryDisplayMode: String, CaseIterable, Identifiable {
    case grid, compact, list
    var id: String { rawValue }
    var title: String {
        switch self {
        case .grid: "两列封面"
        case .compact: "三列紧凑"
        case .list: "标题列表"
        }
    }
    /// 固定循环顺序，沿用已有显示方式与保存值。
    var next: Self {
        switch self { case .grid: .compact; case .compact: .list; case .list: .grid }
    }
    var symbol: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .compact: "square.grid.2x2.fill"
        case .list: "list.bullet"
        }
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case imported, listened, title, released, purchased, random, totalListening, totalSpending
    var id: String { rawValue }
    var title: String {
        switch self {
        case .imported: "最近导入"
        case .listened: "最近收听"
        case .title: "作品名"
        case .released: "发售时间"
        case .purchased: "购入日期"
        case .random: "随机"
        case .totalListening: "累计收听"
        case .totalSpending: "累计消费"
        }
    }

    /// 固定批次决定顺序；重新绘制、筛选和切换视图不会重新洗牌。
    nonisolated static func randomRank(_ identity: String, seed: UInt64) -> UInt64 {
        var value = UInt64(14695981039346656037) ^ seed
        for byte in identity.utf8 { value = (value ^ UInt64(byte)) &* 1099511628211 }
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}

/// 卡片、搜索与排序共用资料，不在每张卡片里重新扫描文件。
nonisolated struct LibraryWorkInfo: Sendable {
    var cover: URL?
    var actors: String
    var circle: String
    var released: Date?
    var purchased: Date?
    var price: Decimal?

    init(overview: WorkOverview, customCV: String? = nil, customCVAliases: Data? = nil) {
        cover = overview.cover
        actors = WorkCV.names(overview: overview, customCV: customCV, customCVAliases: customCVAliases).joined(separator: "、")
        circle = (overview.effectiveFields["社团"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        released = Self.releaseDate(in: overview)
        purchased = Self.purchaseDate(in: overview)
        price = PurchaseStatistics.price(overview.effectiveFields["购入价"])
    }

    /// 只按明确的分隔符拆分，不按空格、中点或半角斜线拆分名字。
    func names(for category: LibraryCategory) -> [String] {
        let text = category == .actors ? actors : circle
        return Self.names(in: text)
    }

    /// 缺资料的作品仍有索引入口；不把默认分组名写入作品元数据。
    func categoryFilters(for category: LibraryCategory) -> [LibraryCategoryFilter] {
        let values = names(for: category)
        return values.isEmpty ? [LibraryCategoryFilter(category: category, name: category.unassignedTitle, isUnassigned: true)]
            : values.map { LibraryCategoryFilter(category: category, name: $0) }
    }

    /// 只显示社团时不构造完整摘要，避免绘制触发日期／金额解析。
    static func circleNames(in overview: WorkOverview) -> [String] {
        names(in: overview.effectiveFields["社团"] ?? "")
    }

    private static func names(in text: String) -> [String] {
        let names = WorkCV.split(text)
        return Array(Set(names.map { $0.precomposedStringWithCanonicalMapping }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func purchaseDate(in overview: WorkOverview) -> Date? {
        let fields = overview.effectiveFields
        return date(fields["购入时间"] ?? fields["购入日期"])
    }

    static func releaseDate(in overview: WorkOverview) -> Date? {
        let fields = overview.effectiveFields
        return date(fields["发售日"] ?? fields["发售日期"])
    }

    private static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.isLenient = false
        for format in ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text.trimmingCharacters(in: .whitespacesAndNewlines)) { return date }
        }
        return nil
    }
}

enum LibraryCategory: String, CaseIterable, Identifiable {
    case actors, works, circles
    var id: String { rawValue }
    var unassignedTitle: String { self == .actors ? "无 CV" : "无社团" }
    var title: String {
        switch self {
        case .works: "作品"
        case .actors: "CV"
        case .circles: "社团"
        }
    }
}

struct LibraryCategoryFilter: Hashable {
    let category: LibraryCategory
    let name: String
    var isUnassigned = false
    // 与真实同名作者／社团分开保存封面和页码，已有普通分类键不变。
    var coverName: String { isUnassigned ? "\0unassigned" : name }
    var batchContributorName: String {
        guard !isUnassigned, category == .actors || category == .circles else { return "" }
        return name
    }
    func matches(_ information: LibraryWorkInfo?) -> Bool {
        guard let information else { return false }
        let names = information.names(for: category)
        return isUnassigned ? names.isEmpty : names.contains(name)
    }
}
