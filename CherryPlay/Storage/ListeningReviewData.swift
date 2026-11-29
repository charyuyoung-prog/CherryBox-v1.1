import Foundation

/// 收听记录的只读汇总；不补填旧累计的日期，不写回原记录。
nonisolated struct ListeningReviewData: Sendable {
    struct TrackSource: Hashable, Sendable {
        let cumulative: Double
        let days: Data?
        var id: UUID? = nil
    }
    struct Source: Hashable, Sendable {
        let id: UUID
        let tracks: [TrackSource]
        var restoredListening: Data? = nil
    }
    fileprivate struct WorkTotal: Sendable {
        var cumulative = 0.0
        var days: [String: Double] = [:]

        init(_ source: Source) {
            let record = WorkListeningRecord.read(source.restoredListening)
            cumulative = record?.history.seconds ?? 0
            days = record?.history.days ?? [:]
            for track in source.tracks {
                let baseline = track.id.flatMap { record?.counters[$0.uuidString] }
                cumulative += max(0, (track.cumulative.isFinite ? max(0, track.cumulative) : 0) - (baseline?.seconds ?? 0))
                for day in ListeningHistory.decode(track.days) where day.seconds.isFinite && day.seconds > 0 {
                    days[day.day, default: 0] += max(0, day.seconds - (baseline?.days[day.day] ?? 0))
                }
            }
        }
    }
    let revision = UUID()
    private var works: [UUID: WorkTotal] = [:]
    private var dates: [String: Date] = [:]
    var dailyTotals: [String: Double] = [:]
    var hasListened: Bool { works.values.contains { $0.cumulative > 0 } }

    init(sources: [Source]) {
        var seen = Set<UUID>()
        self.init(totals: sources.filter { seen.insert($0.id).inserted }.map { ($0.id, WorkTotal($0)) })
    }
    fileprivate init(totals: [(UUID, WorkTotal)]) {
        for (id, total) in totals {
            works[id] = total
            for (day, seconds) in total.days { dailyTotals[day, default: 0] += seconds }
        }
        let calendar = ListeningHistory.calendar
        for day in dailyTotals.keys { dates[day] = ListeningHistory.date(day, calendar: calendar) }
    }

    /// 回顾页从已准备的逐作品汇总生成展示结果，原汇总仍供首页复用。
    @concurrent func excludingFromReview(_ ids: Set<UUID>) async throws -> Self {
        guard !ids.isDisjoint(with: works.keys) else { return self }
        var included: [(UUID, WorkTotal)] = []
        for (id, total) in works {
            try Task.checkCancellation()
            if !ids.contains(id) { included.append((id, total)) }
        }
        return Self(totals: included)
    }

    func secondsByWork(during interval: DateInterval?) -> [UUID: Double] {
        guard let interval else { return works.mapValues(\.cumulative) }
        let included = Set(dates.compactMap { key, date in date >= interval.start && date < interval.end ? key : nil })
        return works.mapValues { total in
            total.days.reduce(0) { $0 + (included.contains($1.key) ? $1.value : 0) }
        }
    }

    @concurrent func secondsByWork(on day: Date) async -> [UUID: Double] {
        let key = ListeningHistory.key(day)
        guard dailyTotals[key, default: 0] > 0 else { return [:] }
        return works.reduce(into: [:]) { result, entry in
            if let seconds = entry.value.days[key], seconds > 0 {
                result[entry.key] = seconds
            }
        }
    }
}

/// 首页与回顾共用逐作品汇总；仅保留最近一次请求的作品，不积累历史范围。
actor ListeningReviewCache {
    static let shared = ListeningReviewCache()

    struct Result: Sendable {
        let review: ListeningReviewData
        let rebuiltWorks: Int
        let reusedWorks: Int
        let decodedTracks: Int
        let rebuiltReview: Bool
    }
    private struct Entry {
        let source: ListeningReviewData.Source
        let total: ListeningReviewData.WorkTotal
    }
    private var cached: [UUID: Entry] = [:]
    private var lastIDs: [UUID] = []
    private var lastTimeZone: TimeZone?
    private var lastReview: ListeningReviewData?

    func load(_ sources: [ListeningReviewData.Source]) throws -> Result {
        var next: [UUID: Entry] = [:]
        var totals: [(UUID, ListeningReviewData.WorkTotal)] = []
        var rebuilt = 0, reused = 0, decoded = 0
        for source in sources where next[source.id] == nil {
            try Task.checkCancellation()
            let entry: Entry
            if let old = cached[source.id], old.source == source {
                entry = old
                reused += 1
            } else {
                entry = Entry(source: source, total: ListeningReviewData.WorkTotal(source))
                rebuilt += 1
                decoded += source.tracks.count
            }
            next[source.id] = entry
            totals.append((source.id, entry.total))
        }
        try Task.checkCancellation()
        let ids = totals.map(\.0)
        let timeZone = TimeZone.current
        let rebuildReview = rebuilt > 0 || ids != lastIDs || timeZone != lastTimeZone || lastReview == nil
        let review = rebuildReview ? ListeningReviewData(totals: totals) : lastReview!
        cached = next
        lastIDs = ids
        lastTimeZone = timeZone
        lastReview = review
        return Result(review: review, rebuiltWorks: rebuilt, reusedWorks: reused,
                      decodedTracks: decoded, rebuiltReview: rebuildReview)
    }
}
