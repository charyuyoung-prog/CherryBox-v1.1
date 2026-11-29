import Foundation

/// 以收听当时的本地公历日期保存；旅行或切换时区后不重写历史归属。
nonisolated struct ListeningDay: Codable, Sendable {
    var day: String
    var seconds: Double
}

nonisolated enum ReviewPeriod: String, CaseIterable, Identifiable {
    case day, week, month, year, all
    var id: Self { self }
    var title: String {
        switch self { case .day: "日"; case .week: "周"; case .month: "月"; case .year: "年"; case .all: "累计" }
    }
    var previousTitle: String {
        switch self { case .day: "昨日"; case .week: "上周"; case .month: "上月"; case .year: "去年"; case .all: "" }
    }
    var component: Calendar.Component {
        switch self { case .day: .day; case .week: .weekOfYear; case .month: .month; case .year: .year; case .all: .day }
    }
}

nonisolated enum ReviewNumber {
    static func compact(_ value: Decimal, fractionDigits: Int = 2, startingAt minimum: Decimal = 10_000) -> String {
        let magnitude = abs(value)
        let locale = Locale(identifier: "zh_CN")
        guard magnitude >= minimum else {
            return value.formatted(.number.precision(.fractionLength(0...fractionDigits)).locale(locale))
        }
        let divisor: Decimal
        let suffix: String
        switch magnitude {
        case 1_000_000_000...: (divisor, suffix) = (1_000_000_000, "B")
        case 1_000_000...: (divisor, suffix) = (1_000_000, "M")
        default: (divisor, suffix) = (1_000, "K")
        }
        return (value / divisor).formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + suffix
    }
}

/// 进入日历时按周期汇总，点选日期时直接查对应的周、月、年。
nonisolated struct ReviewCalendarTotals<Value> {
    static var periods: [ReviewPeriod] { [.week, .month, .year] }
    private var values: [ReviewPeriod: [Date: Value]] = [:]

    init(_ daily: [String: Value], zero: Value, merge: (inout Value, Value) -> Void) {
        let calendar = ListeningHistory.calendar
        for (key, value) in daily {
            guard let date = ListeningHistory.date(key, calendar: calendar) else { continue }
            for period in Self.periods {
                guard let start = ListeningHistory.interval(period, at: date, calendar: calendar)?.start else { continue }
                merge(&values[period, default: [:]][start, default: zero], value)
            }
        }
    }

    func value(for period: ReviewPeriod, at date: Date) -> Value? {
        guard let start = ListeningHistory.interval(period, at: date)?.start else { return nil }
        return values[period]?[start]
    }
}

nonisolated enum ListeningHistory {
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .current; value.firstWeekday = 2; value.minimumDaysInFirstWeek = 4
        return value
    }
    static func key(_ date: Date, calendar: Calendar = calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    static func date(_ key: String, calendar: Calendar = calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              self.key(date, calendar: calendar) == key else { return nil }
        return date
    }
    static func decode(_ data: Data?) -> [ListeningDay] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ListeningDay].self, from: data)) ?? []
    }
    static func valid(_ data: Data) -> Bool {
        guard let days = try? JSONDecoder().decode([ListeningDay].self, from: data),
              Set(days.map(\.day)).count == days.count else { return false }
        return days.allSatisfy { date($0.day) != nil && $0.seconds.isFinite && $0.seconds >= 0 }
    }
    /// 增量是真实播放秒数，按午夜边界拆分，不把拖动距离记入日期。
    static func adding(_ seconds: Double, endingAt end: Date, to data: Data?, calendar: Calendar = calendar) -> Data? {
        guard seconds.isFinite, seconds > 0, end.timeIntervalSinceReferenceDate.isFinite else { return data }
        var values = Dictionary(uniqueKeysWithValues: decode(data).map { ($0.day, $0.seconds) })
        var cursor = end.addingTimeInterval(-seconds)
        while cursor < end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cursor)), next > cursor else { return data }
            let boundary = min(end, next)
            values[key(cursor, calendar: calendar), default: 0] += boundary.timeIntervalSince(cursor)
            cursor = boundary
        }
        return try? JSONEncoder().encode(values.keys.sorted().map { ListeningDay(day: $0, seconds: values[$0] ?? 0) })
    }
    static func interval(_ period: ReviewPeriod, at date: Date, calendar: Calendar = calendar) -> DateInterval? {
        period == .all ? nil : calendar.dateInterval(of: period.component, for: date)
    }
    static func contains(_ day: ListeningDay, in interval: DateInterval?, calendar: Calendar = calendar) -> Bool {
        guard let interval else { return true }
        guard let date = date(day.day, calendar: calendar) else { return false }
        return date >= interval.start && date < interval.end
    }
    static func shifted(_ date: Date, period: ReviewPeriod, by offset: Int, calendar: Calendar = calendar) -> Date {
        calendar.date(byAdding: period.component, value: offset, to: date) ?? date
    }
    static func chartDays(_ period: ReviewPeriod, at date: Date, calendar: Calendar = calendar) -> [Date] {
        let count = period == .month ? 30 : 7
        let start = period == .week ? interval(.week, at: date, calendar: calendar)?.start ?? date
            : calendar.date(byAdding: .day, value: 1 - count, to: calendar.startOfDay(for: date)) ?? date
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
    static func elapsedDays(_ interval: DateInterval, now: Date = Date(), calendar: Calendar = calendar) -> Int {
        let last = min(interval.end.addingTimeInterval(-1), now)
        guard last >= interval.start else { return 0 }
        return (calendar.dateComponents([.day], from: interval.start, to: calendar.startOfDay(for: last)).day ?? 0) + 1
    }
    /// 六个自然月，包含所选月份；从月初移动，避免31日造成月份偏移。
    static func chartMonths(at date: Date, calendar: Calendar = calendar) -> [Date] {
        let start = interval(.month, at: date, calendar: calendar)?.start ?? date
        return (-5...0).compactMap { calendar.date(byAdding: .month, value: $0, to: start) }
    }
    /// 任意起止日期补齐自然周；范围之外的格由界面留空。
    static func heatmapWeeks(from start: Date, through end: Date, calendar: Calendar = calendar) -> [[Date]] {
        guard start <= end,
              let firstWeek = interval(.week, at: start, calendar: calendar)?.start,
              let lastWeek = interval(.week, at: end, calendar: calendar)?.start else { return [] }
        let count = (calendar.dateComponents([.day], from: firstWeek, to: lastWeek).day ?? 0) / 7
        return (0...count).map { offset in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: offset * 7 + $0, to: firstWeek) }
        }
    }
    /// 周一为首列，补齐整周的月历格；相邻月份用空格呈现。
    static func calendarDays(in month: Date, calendar: Calendar = calendar) -> [Date?] {
        guard let interval = interval(.month, at: month, calendar: calendar),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let offset = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        let days = (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        let trailing = (7 - (offset + count) % 7) % 7
        return Array(repeating: nil, count: offset) + days + Array(repeating: nil, count: trailing)
    }
    /// 固定时长刻度，使跨月颜色也可直接比较。
    static func heatLevel(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        if seconds < 1800 { return 1 }
        if seconds < 3600 { return 2 }
        if seconds < 7200 { return 3 }
        return 4
    }
    static func checkInDuration(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        if seconds < 1 { return "<1s" }
        if seconds < 60 { return "\(Int(seconds))s" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        return hoursMinutes(seconds)
    }

    static func hoursMinutes(_ seconds: Double, compact: Bool = false) -> String {
        let minutes = seconds.isFinite && seconds > 0 ? Int(min(seconds / 60, Double(Int.max / 2))) : 0
        let hours = minutes / 60
        if compact, hours >= 10_000 { return ReviewNumber.compact(Decimal(minutes) / 60) + "h" }
        return "\(hours)h\(minutes % 60)m"
    }
}
