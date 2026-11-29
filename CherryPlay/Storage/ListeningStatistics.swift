import Foundation
import SwiftData

/// 以实际播放过的媒体时间除以倍速累计；定位前结算并重设基准，拖动不增加统计。
nonisolated struct PlaybackTimeCounter {
    private var position: Double?
    private var rate = 1.0
    mutating func begin(at position: Double, rate: Float) { self.position = position; self.rate = Double(rate) }
    mutating func consume(at current: Double) -> Double {
        guard current.isFinite, let previous = position, rate.isFinite, rate > 0 else { return 0 }
        guard current >= previous else { return 0 }
        position = current
        return (current - previous) / rate
    }
    mutating func stop() { position = nil }
}

nonisolated enum RankingKind: String, CaseIterable, Identifiable {
    case works, actors, circles
    var id: Self { self }
    var title: String { switch self { case .works: "作品"; case .actors: "声优"; case .circles: "社团" } }
}
nonisolated struct ListeningRank: Identifiable {
    let id: String
    let name: String
    var seconds: Double
    var workIDs: [UUID]
    var cover: URL?
}
struct ListeningSummary {
    let seconds: Double
    let workCount: Int
    let trackCount: Int
    let recordedWorks: Int
    let recordedTracks: Int
}
enum ListeningStatistics {
    private static func visibleWorks(_ works: [Work]) -> [Work] {
        var seen = Set<UUID>()
        return works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil && seen.insert($0.id).inserted }
    }
    /// 可见作品的每日总时长，供趋势与日历共用；不补填旧累计的日期。
    static func dailyTotals(_ works: [Work]) -> [String: Double] {
        var totals: [String: Double] = [:]
        for work in visibleWorks(works) {
            for (day, seconds) in WorkListeningStore.history(work).days { totals[day, default: 0] += seconds }
        }
        return totals
    }
    static func total(_ dailyTotals: [String: Double], during interval: DateInterval?) -> Double {
        dailyTotals.reduce(0) { result, day in
            result + (ListeningHistory.contains(ListeningDay(day: day.key, seconds: day.value), in: interval) ? day.value : 0)
        }
    }
    /// 月趋势只遍历日汇总一次，不为六个月各扫描整段历史。
    static func monthlyTotals(_ totals: [String: Double]) -> [String: Double] {
        let calendar = ListeningHistory.calendar
        return totals.reduce(into: [String: Double]()) { result, day in
            guard ListeningHistory.date(day.key, calendar: calendar) != nil else { return }
            result[String(day.key.prefix(7)), default: 0] += day.value
        }
    }
    static func seconds(_ work: Work, during interval: DateInterval? = nil) -> Double {
        let history = WorkListeningStore.history(work, includesDays: interval != nil)
        guard let interval else { return history.seconds }
        return history.days.reduce(0) { total, entry in
            total + (ListeningHistory.contains(ListeningDay(day: entry.key, seconds: entry.value), in: interval) ? entry.value : 0)
        }
    }
    static func summary(_ works: [Work]) -> ListeningSummary {
        let visible = visibleWorks(works)
        var seconds = 0.0, trackCount = 0, recordedWorks = 0, recordedTracks = 0
        for work in visible {
            let tracks = WorkVisibility.visibleTracks(in: work)
            let history = WorkListeningStore.history(work, tracks: tracks, includesDays: false)
            let record = WorkListeningRecord.read(work.restoredListening)
            let listened = history.lastListened != nil || history.seconds > 0
            for track in tracks {
                trackCount += 1
                let value = WorkListeningStore.track(track, includesDays: false)
                let contributed = record?.contribution(id: track.id, value: value) ?? value
                if contributed.lastListened != nil || contributed.seconds > 0 { recordedTracks += 1 }
            }
            seconds += history.seconds
            if listened { recordedWorks += 1 }
        }
        return ListeningSummary(seconds: seconds, workCount: visible.count, trackCount: trackCount,
                                recordedWorks: recordedWorks, recordedTracks: recordedTracks)
    }
    static func ranking(_ works: [Work], information: [UUID: LibraryWorkInfo], kind: RankingKind, during interval: DateInterval? = nil, descending: Bool = true, secondsByWork: [UUID: Double]? = nil) -> [ListeningRank] {
        var result: [String: ListeningRank] = [:]
        for work in visibleWorks(works) {
            let seconds = secondsByWork?[work.id] ?? (secondsByWork == nil ? seconds(work, during: interval) : 0)
            guard seconds > 0 else { continue }
            let info = information[work.id]
            let names: [String]
            switch kind {
            case .works: names = [work.displayTitle]
            case .actors: names = info?.names(for: .actors) ?? []
            case .circles: names = info?.names(for: .circles) ?? []
            }
            for name in names {
                let key = kind == .works ? work.id.uuidString : name.precomposedStringWithCanonicalMapping
                if var item = result[key] {
                    guard !item.workIDs.contains(work.id) else { continue }
                    item.seconds += seconds
                    item.workIDs.append(work.id)
                    if item.cover == nil { item.cover = info?.cover }
                    result[key] = item
                } else {
                    result[key] = ListeningRank(id: key, name: name, seconds: seconds, workIDs: [work.id], cover: info?.cover)
                }
            }
        }
        return result.values.sorted {
            if $0.seconds != $1.seconds { return descending ? $0.seconds > $1.seconds : $0.seconds < $1.seconds }
            return $0.id < $1.id
        }
    }
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 分钟" }
        let minutes = Int(min(seconds / 60, Double(Int.max / 2)))
        if minutes == 0 { return seconds < 1 ? "不足 1 秒" : "\(Int(seconds)) 秒" }
        return minutes >= 60 ? "\(minutes / 60) 小时 \(minutes % 60) 分钟" : "\(minutes) 分钟"
    }
}

/// 月历切换和主题变化复用每日汇总；输入保留影响显隐与历史的实际值。
@MainActor final class ListeningDailyTotalsCache {
    private struct TrackState: Equatable {
        let id: UUID
        let workID: UUID?
        let path: String
        let deleted: Bool
        let history: Data?
        init(_ track: Track) {
            id = track.id; workID = track.work?.id; path = track.relativePath
            deleted = track.isDeleted; history = track.listeningDays
        }
    }
    private struct WorkState: Equatable {
        let id: UUID
        let hidden: Bool
        let trash: Date?
        let deleted: Bool
        let folders: Data?
        let restored: Data?
        let tracks: [TrackState]
        init(_ work: Work) {
            id = work.id; hidden = work.isHidden; trash = work.trashedAt; deleted = work.isDeleted
            restored = work.restoredListening
            folders = work.audioFolderOverrides; tracks = work.tracks.map(TrackState.init)
        }
    }
    private var previous: [WorkState]?
    private var result: [String: Double] = [:]
    private(set) var rebuildCount = 0
    func totals(_ works: [Work]) -> [String: Double] {
        let input = works.map(WorkState.init)
        if input == previous { return result }
        result = ListeningStatistics.dailyTotals(works); previous = input; rebuildCount += 1
        return result
    }
}
