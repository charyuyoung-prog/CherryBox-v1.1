import Foundation

/// 仅保存当前出勤名单与08:30／18:30所属时段；不读取文件或人物档案。
nonisolated struct HomeDutySelection: Codable, Equatable, Sendable {
    static let key = "home.duty.selection"
    static let reunionKey = "home.reunion.selection"
    var period = ""
    var ids: [String] = []

    static func read(_ text: String) -> Self {
        guard text.utf8.count <= 16_384, let data = text.data(using: .utf8),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.ids.count <= 5, Set(value.ids).count == value.ids.count else { return Self() }
        return value
    }

    var encoded: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func refreshDates(on date: Date, calendar: Calendar) -> [Date] {
        [8, 18].compactMap { calendar.date(bySettingHour: $0, minute: 30, second: 0, of: date) }
    }

    static func nextRefresh(after date: Date, calendar: Calendar = .current) -> Date? {
        [8, 18].compactMap {
            calendar.nextDate(after: date, matching: DateComponents(hour: $0, minute: 30, second: 0),
                              matchingPolicy: .nextTime)
        }.min()
    }

    func updated(availableIDs: [String], at date: Date = .now,
                 calendar: Calendar = .current, force: Bool = false, limit: Int = 5) -> Self {
        var seen = Set<String>()
        let available = availableIDs.filter { seen.insert($0).inserted }
        // 尚无角色时不消耗本时段的自动更新机会。
        guard !available.isEmpty else { return self }
        let previousDay = calendar.date(byAdding: .day, value: -1, to: date) ?? date
        let anchor = (Self.refreshDates(on: previousDay, calendar: calendar)
            + Self.refreshDates(on: date, calendar: calendar)).filter { $0 <= date }.max() ?? date
        let currentPeriod = "\(calendar.timeZone.identifier):\(anchor.timeIntervalSince1970)"
        let availableSet = Set(available)
        if !force, period == currentPeriod {
            var retained = ids.filter(availableSet.contains)
            let retainedSet = Set(retained)
            if retained.count < min(limit, available.count) {
                retained += available.filter { !retainedSet.contains($0) }.shuffled().prefix(limit - retained.count)
            }
            return Self(period: period, ids: Array(retained.prefix(limit)))
        }
        var candidates = available.shuffled()
        if candidates.count > 1, Array(candidates.prefix(limit)) == ids {
            candidates.append(candidates.removeFirst())
        }
        return Self(period: currentPeriod, ids: Array(candidates.prefix(limit)))
    }
}
