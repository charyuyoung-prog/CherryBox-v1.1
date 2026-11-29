import Foundation

nonisolated enum PickRosterSort: String, CaseIterable, Identifiable {
    case random, name, actor, price, imported, lastListened, listening
    var id: Self { self }
    var title: String {
        switch self {
        case .random: "随机"
        case .name: "姓名"
        case .actor: "CV"
        case .price: "累计消费"
        case .imported: "最近导入"
        case .lastListened: "最近收听"
        case .listening: "累计收听"
        }
    }
    var defaultDescending: Bool { self != .name && self != .actor }
    var requiresMetrics: Bool {
        switch self {
        case .price, .imported, .lastListened, .listening: true
        default: false
        }
    }
}

/// 排序指标只来自关联作品；缺失购入价与明确为零保持区别。
nonisolated struct PickRosterMetric {
    var spending: Decimal?
    var missingPrices: Int
    var seconds: Double
    var importedAt: Date? = nil
    var lastListenedAt: Date? = nil
}

nonisolated enum PickRosterBrowsing {
    static func matches(_ entry: PickEntry, query: String, selections: [PickTagCategory: Set<String>], favoritesOnly: Bool) -> Bool {
        guard !favoritesOnly || entry.isFavorite,
              selections.allSatisfy({ category, ids in
                  ids.isEmpty || entry.tags.contains { $0.category == category && ids.contains($0.id) }
              }) else { return false }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty || ([entry.name, entry.actor, entry.circle] + entry.tags.map(\.name))
            .contains { $0.localizedStandardContains(needle) }
    }

    static func metric(workIDs: [UUID], prices: [UUID: Decimal], seconds: [UUID: Double],
                       imported: [UUID: Date] = [:], listened: [UUID: Date] = [:]) -> PickRosterMetric {
        let ids = Set(workIDs)
        let amounts = ids.compactMap { prices[$0] }
        return PickRosterMetric(spending: amounts.isEmpty ? nil : amounts.reduce(0, +),
            missingPrices: ids.count - amounts.count,
            seconds: ids.reduce(0) { result, id in
                let value = seconds[id] ?? 0
                return result + (value.isFinite ? max(0, value) : 0)
            }, importedAt: ids.compactMap { imported[$0] }.max(),
            lastListenedAt: ids.compactMap { listened[$0] }.max())
    }

    static func ordered(_ entries: [PickEntry], sort: PickRosterSort, seed: UInt64,
                        metrics: [String: PickRosterMetric], descending: Bool? = nil) -> [PickEntry] {
        let descending = descending ?? sort.defaultDescending
        return entries.sorted { left, right in
            switch sort {
            case .name:
                let comparison = left.name.localizedStandardCompare(right.name)
                if comparison != .orderedSame { return comparison == (descending ? .orderedDescending : .orderedAscending) }
            case .actor:
                let lhs = left.actor.trimmingCharacters(in: .whitespacesAndNewlines)
                let rhs = right.actor.trimmingCharacters(in: .whitespacesAndNewlines)
                if lhs.isEmpty != rhs.isEmpty { return !lhs.isEmpty }
                let comparison = lhs.localizedStandardCompare(rhs)
                if comparison != .orderedSame { return comparison == (descending ? .orderedDescending : .orderedAscending) }
                let names = left.name.localizedStandardCompare(right.name)
                if names != .orderedSame { return names == (descending ? .orderedDescending : .orderedAscending) }
            case .imported, .lastListened:
                let lhs = sort == .imported ? metrics[left.id]?.importedAt : metrics[left.id]?.lastListenedAt
                let rhs = sort == .imported ? metrics[right.id]?.importedAt : metrics[right.id]?.lastListenedAt
                if (lhs != nil) != (rhs != nil) { return lhs != nil }
                if let lhs, let rhs, lhs != rhs { return descending ? lhs > rhs : lhs < rhs }
            case .random:
                let lhs = randomRank(left.id, seed: seed), rhs = randomRank(right.id, seed: seed)
                if lhs != rhs { return lhs < rhs }
            case .price:
                let lhs = metrics[left.id]?.spending, rhs = metrics[right.id]?.spending
                if (lhs != nil) != (rhs != nil) { return lhs != nil }
                if let lhs, let rhs, lhs != rhs { return descending ? lhs > rhs : lhs < rhs }
            case .listening:
                let lhs = metrics[left.id]?.seconds ?? 0, rhs = metrics[right.id]?.seconds ?? 0
                if lhs != rhs { return descending ? lhs > rhs : lhs < rhs }
            }
            return left.id < right.id
        }
    }

    /// 固定种子与身份决定本批次顺序，筛选、收藏、重绘均不重新洗牌。
    private static func randomRank(_ id: String, seed: UInt64) -> UInt64 {
        var value = UInt64(14695981039346656037) ^ seed
        for byte in id.utf8 { value = (value ^ UInt64(byte)) &* 1099511628211 }
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}
