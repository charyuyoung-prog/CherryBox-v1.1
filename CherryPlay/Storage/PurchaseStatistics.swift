import Foundation

/// 全局统计单位只用于显示。购入价由使用者按自己选定的单位录入。
nonisolated struct PurchaseUnit: Equatable, Sendable {
    static let storageKey = "purchaseStatistics.unit"
    static let points = Self(code: "pt")

    let code: String

    init(code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        self.code = trimmed.isEmpty ? "pt" : trimmed
    }

    func label(_ number: String) -> String { "\(number) \(code)" }

    func money(_ amount: Decimal?) -> String {
        guard let amount else { return "未填写" }
        return label(amount.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "zh_CN"))))
    }

    func compactMoney(_ amount: Decimal?) -> String {
        amount.map { label(ReviewNumber.compact($0, startingAt: 1_000)) } ?? "未填价"
    }

    fileprivate static let pricePattern: NSRegularExpression = {
        let unit = (Locale.commonISOCurrencyCodes + ["PT", "点数", "点", "日元", "円", "人民币", "元", "美元", "欧元", "英镑", "港元", "港币", "台币", "韩元", "新币"])
            .joined(separator: "|")
        let pattern = #"\A(?:(?:\#(unit))\s*)?(?:[¥$€£₩]\s*)?((?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,2})?)(?:\s*(?:\#(unit)|[¥$€£₩]))?\z"#
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()
}

/// 只读取本地购买资料，保留用户录入的数值精度。
nonisolated struct PurchaseRecord: Identifiable, Sendable {
    let id: UUID
    let info: LibraryWorkInfo
    let date: Date?
    let price: Decimal?

    init(id: UUID, overview: WorkOverview, customCV: String? = nil, customCVAliases: Data? = nil, preparedInformation: LibraryWorkInfo? = nil) {
        self.id = id
        info = preparedInformation ?? LibraryWorkInfo(overview: overview, customCV: customCV, customCVAliases: customCVAliases)
        // 原资料日期按 UTC 解析，这里恢复为本地日历日，避免时区改变购买日。
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        date = info.purchased.flatMap {
            ListeningHistory.date(ListeningHistory.key($0, calendar: utc))
        }
        price = PurchaseStatistics.price(overview.effectiveFields["购入价"])
    }
    var hasPurchase: Bool { date != nil || price != nil }
}

/// 日期明确的购买聚合；免费、未填价格与没有购买保持区别。
nonisolated struct PurchaseDaySummary: Sendable {
    var count = 0
    var pricedCount = 0
    var spending = Decimal.zero
    var amount: Decimal? { count == 0 || pricedCount > 0 ? spending : nil }
    var missingPrices: Int { count - pricedCount }
    var average: Decimal? { pricedCount > 0 ? spending / Decimal(pricedCount) : nil }
}

nonisolated struct PurchaseRank: Identifiable {
    let id: String
    let name: String
    var records: [PurchaseRecord]
    var total: Decimal { records.compactMap(\.price).reduce(0, +) }
    var pricedCount: Int { records.filter { $0.price != nil }.count }
    var average: Decimal? { pricedCount > 0 ? total / Decimal(pricedCount) : nil }
    var cover: URL? { records.compactMap { $0.info.cover }.first }
}

nonisolated enum PurchaseSort: String, CaseIterable, Identifiable {
    case count, spending, average
    var id: Self { self }
    var title: String { switch self { case .count: "购买部数"; case .spending: "花费"; case .average: "均价" } }
}

nonisolated enum PurchaseStatistics {
    private static func unique(_ records: [PurchaseRecord]) -> [PurchaseRecord] {
        var seen = Set<UUID>()
        return records.filter { seen.insert($0.id).inserted }
    }
    static func summary(_ records: [PurchaseRecord]) -> PurchaseDaySummary {
        unique(records).filter(\.hasPurchase).reduce(into: PurchaseDaySummary()) { result, record in
            result.count += 1
            if let price = record.price { result.pricedCount += 1; result.spending += price }
        }
    }
    static func dailyTotals(_ records: [PurchaseRecord]) -> [String: PurchaseDaySummary] {
        var result: [String: PurchaseDaySummary] = [:]
        for record in unique(records) where record.hasPurchase {
            guard let date = record.date else { continue }
            let key = ListeningHistory.key(date)
            result[key, default: PurchaseDaySummary()].count += 1
            if let price = record.price {
                result[key, default: PurchaseDaySummary()].pricedCount += 1
                result[key, default: PurchaseDaySummary()].spending += price
            }
        }
        return result
    }
    static func total(_ totals: [String: PurchaseDaySummary], during interval: DateInterval?) -> PurchaseDaySummary {
        totals.reduce(into: PurchaseDaySummary()) { result, day in
            guard let date = ListeningHistory.date(day.key),
                  interval.map({ date >= $0.start && date < $0.end }) ?? true else { return }
            result.count += day.value.count
            result.pricedCount += day.value.pricedCount
            result.spending += day.value.spending
        }
    }
    static func monthlyTotals(_ totals: [String: PurchaseDaySummary]) -> [String: PurchaseDaySummary] {
        let calendar = ListeningHistory.calendar
        return totals.reduce(into: [String: PurchaseDaySummary]()) { result, day in
            guard ListeningHistory.date(day.key, calendar: calendar) != nil else { return }
            let month = String(day.key.prefix(7))
            result[month, default: PurchaseDaySummary()].count += day.value.count
            result[month, default: PurchaseDaySummary()].pricedCount += day.value.pricedCount
            result[month, default: PurchaseDaySummary()].spending += day.value.spending
        }
    }
    /// 当前未结束周期按相同经过天数对比；历史完整周期对比上一完整周期。
    static func comparisonInterval(_ period: ReviewPeriod, at date: Date, now: Date = Date()) -> DateInterval? {
        guard period != .all,
              let current = ListeningHistory.interval(period, at: date),
              let previous = ListeningHistory.interval(period, at: ListeningHistory.shifted(date, period: period, by: -1)) else { return nil }
        guard current.end > now else { return previous }
        let days = ListeningHistory.elapsedDays(current, now: now)
        let end = ListeningHistory.calendar.date(byAdding: .day, value: days, to: previous.start) ?? previous.end
        return DateInterval(start: previous.start, end: min(previous.end, end))
    }
    /// 色阶跨月份固定；有购买但零金额或未填价格也保留一个浅色档。
    static func heatLevel(_ summary: PurchaseDaySummary) -> Int {
        guard summary.count > 0 else { return 0 }
        if summary.spending <= 0 { return 1 }
        if summary.spending < 1000 { return 2 }
        if summary.spending < 3000 { return 3 }
        if summary.spending < 5000 { return 4 }
        return 5
    }
    static func price(_ text: String?) -> Decimal? {
        guard let text else { return nil }
        let value = text.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        // 拒绝不明、负数、折扣说明和错误的千位分隔，不从文本中猜支付额。
        guard let match = PurchaseUnit.pricePattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let digits = Range(match.range(at: 1), in: value),
              let amount = Decimal(string: value[digits].replacingOccurrences(of: ",", with: ""),
                                   locale: Locale(identifier: "en_US_POSIX")),
              !amount.isNaN else { return nil }
        return amount
    }
    static func records(_ records: [PurchaseRecord], during interval: DateInterval?) -> [PurchaseRecord] {
        unique(records).filter { record in
            guard record.hasPurchase else { return false }
            guard let interval else { return true }
            guard let date = record.date else { return false }
            return date >= interval.start && date < interval.end
        }
    }
    static func ranking(_ records: [PurchaseRecord], category: LibraryCategory, sort: PurchaseSort, descending: Bool = true) -> [PurchaseRank] {
        var groups: [String: PurchaseRank] = [:]
        for record in unique(records) {
            for name in record.info.names(for: category) {
                let key = name.precomposedStringWithCanonicalMapping
                if groups[key] == nil { groups[key] = PurchaseRank(id: key, name: name, records: []) }
                if groups[key]?.records.contains(where: { $0.id == record.id }) == false {
                    groups[key]?.records.append(record)
                }
            }
        }
        return groups.values.sorted {
            switch sort {
            case .count: if $0.records.count != $1.records.count { return descending ? $0.records.count > $1.records.count : $0.records.count < $1.records.count }
            case .spending:
                if ($0.pricedCount > 0) != ($1.pricedCount > 0) { return $0.pricedCount > 0 }
                if $0.total != $1.total { return descending ? $0.total > $1.total : $0.total < $1.total }
            case .average:
                if ($0.average != nil) != ($1.average != nil) { return $0.average != nil }
                if $0.average != $1.average { return descending ? ($0.average ?? 0) > ($1.average ?? 0) : ($0.average ?? 0) < ($1.average ?? 0) }
            }
            return $0.id < $1.id
        }
    }
}
