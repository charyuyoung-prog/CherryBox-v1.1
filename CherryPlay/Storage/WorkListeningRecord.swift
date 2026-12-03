import Foundation
import SwiftData

/// 作品的历史汇总，不包含旧音轨身份、播放位置、名称或文件路径。
nonisolated struct WorkListeningHistory: Codable, Hashable, Sendable {
    var seconds: Double = 0
    var days: [String: Double] = [:]
    var lastListened: Date? = nil
    var valid: Bool {
        seconds.isFinite && seconds >= 0 && days.allSatisfy { ListeningHistory.date($0.key) != nil && $0.value.isFinite && $0.value >= 0 }
            && (lastListened?.timeIntervalSinceReferenceDate.isFinite ?? true)
    }
    mutating func add(_ other: Self) {
        seconds += other.seconds
        for (day, value) in other.days { days[day, default: 0] += value }
        lastListened = [lastListened, other.lastListened].compactMap { $0 }.max()
    }
    static func track(seconds: Double, days: Data?, last: Date?) -> Self {
        var result = Self(seconds: seconds.isFinite ? max(0, seconds) : 0, lastListened: last)
        for day in ListeningHistory.decode(days) { result.days[day.day, default: 0] += day.seconds }
        return result
    }
}

/// 当前音轨计数的快照只用于扣除恢复前已有计数，防止旧版逐轨恢复或重复恢复叠加。
/// 这里只记录当前音轨UUID；不从旧包带回任何音轨对应关系。
nonisolated struct WorkListeningRecord: Codable, Sendable {
    let history: WorkListeningHistory
    let counters: [String: WorkListeningHistory]
    static func read(_ data: Data?) -> Self? {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data), value.history.valid,
              value.counters.allSatisfy({ UUID(uuidString: $0.key) != nil && $0.value.valid }) else { return nil }
        return value
    }
    func contribution(id: UUID, value: WorkListeningHistory) -> WorkListeningHistory {
        guard let previous = counters[id.uuidString] else { return value }
        var result = WorkListeningHistory(seconds: max(0, value.seconds - previous.seconds))
        for (day, seconds) in value.days { result.days[day] = max(0, seconds - (previous.days[day] ?? 0)) }
        if let last = value.lastListened, previous.lastListened.map({ last > $0 }) ?? true { result.lastListened = last }
        return result
    }
    nonisolated static func history(_ work: BackupWork) -> WorkListeningHistory {
        let record = read(work.restoredListening)
        var total = record?.history ?? WorkListeningHistory()
        for track in work.tracks {
            let value = WorkListeningHistory.track(seconds: track.playbackSeconds ?? 0, days: track.listeningDays, last: track.lastListenedAt)
            total.add(record?.contribution(id: track.id, value: value) ?? value)
        }
        return total
    }
}

@MainActor enum WorkListeningStore {
    static func track(_ track: Track, includesDays: Bool = true) -> WorkListeningHistory {
        .track(seconds: track.playbackSeconds, days: includesDays ? track.listeningDays : nil, last: track.lastListenedAt)
    }
    static func history(_ work: Work, tracks: [Track]? = nil, includesDays: Bool = true) -> WorkListeningHistory {
        let record = WorkListeningRecord.read(work.restoredListening)
        var total = record?.history ?? WorkListeningHistory()
        for item in tracks ?? WorkVisibility.visibleTracks(in: work) {
            total.add(record?.contribution(id: item.id, value: track(item, includesDays: includesDays)) ?? track(item, includesDays: includesDays))
        }
        return total
    }
    static func recovering(_ history: WorkListeningHistory, for work: Work) throws -> Data {
        if let old = WorkListeningRecord.read(work.restoredListening), old.history == history { return work.restoredListening! }
        let counters = Dictionary(work.tracks.filter { !$0.isDeleted }.map { ($0.id.uuidString, track($0)) }, uniquingKeysWith: { first, _ in first })
        let record = WorkListeningRecord(history: history, counters: counters)
        return try BackupManifest.encoder().encode(record)
    }
}

/// 匹配只改变记录承接方式，始终保留用户选定的旧音轨身份。
nonisolated enum TrackRecordInheritance: String, CaseIterable, Identifiable, Sendable {
    case inherit = "纯继承"
    case add = "叠加记录"
    var id: Self { self }
    var explanation: String {
        switch self {
        case .inherit: "采用旧记录，新音轨已有的收听记录不计入。播放位置沿用旧记录。"
        case .add: "合并旧记录与新音轨的收听时长和每日统计。播放位置沿用旧记录。"
        }
    }
}

/// 将文件同步后产生的临时身份合入用户选定的旧记录。
nonisolated enum InventoryTrackMerge {
    static func absorb(_ current: Track, into original: Track, work: Work,
                       archive: inout WorkMetadataArchive, context: ModelContext, preserveOriginalPosition: Bool = false,
                       recordMode: TrackRecordInheritance = .add) throws {
        let originalID = original.id.uuidString, currentID = current.id.uuidString
        guard original.playbackSeconds.isFinite, original.playbackSeconds >= 0,
              current.playbackSeconds.isFinite, current.playbackSeconds >= 0,
              original.listeningDays.map(ListeningHistory.valid) ?? true,
              current.listeningDays.map(ListeningHistory.valid) ?? true else { throw WorkRelinkError.changed }
        let old = WorkListeningHistory.track(seconds: original.playbackSeconds, days: original.listeningDays, last: original.lastListenedAt)
        let new = WorkListeningHistory.track(seconds: current.playbackSeconds, days: current.listeningDays, last: current.lastListenedAt)
        var total = old
        if recordMode == .add { total.add(new) }
        guard total.valid else { throw WorkRelinkError.changed }
        let days = total.days.isEmpty ? nil : try JSONEncoder().encode(
            total.days.keys.sorted().map { ListeningDay(day: $0, seconds: total.days[$0] ?? 0) })
        var restored = work.restoredListening
        guard restored == nil || WorkListeningRecord.read(restored) != nil else { throw WorkRelinkError.changed }
        if let record = WorkListeningRecord.read(restored) {
            var counters = record.counters
            let oldContribution = record.contribution(id: original.id, value: old)
            let newContribution = record.contribution(id: current.id, value: new)
            var contribution = oldContribution
            if recordMode == .add { contribution.add(newContribution) }
            var baseline = WorkListeningHistory(seconds: max(0, total.seconds - contribution.seconds))
            baseline.days = total.days
            for (day, value) in contribution.days { baseline.days[day] = max(0, (total.days[day] ?? 0) - value) }
            if contribution.lastListened == nil { baseline.lastListened = total.lastListened }
            counters[originalID] = baseline
            counters.removeValue(forKey: currentID)
            restored = try BackupManifest.encoder().encode(WorkListeningRecord(history: record.history, counters: counters))
        }

        if recordMode == .add, !preserveOriginalPosition, let last = new.lastListened, old.lastListened.map({ last > $0 }) ?? true {
            original.listeningPosition = current.listeningPosition
        }
        original.playbackSeconds = total.seconds
        original.listeningDays = days
        original.lastListenedAt = total.lastListened
        if recordMode == .add { original.laterPosition = [original.laterPosition, current.laterPosition].compactMap { $0 }.min() }
        // 媒体时长始终采用当前文件，不参与收听统计的继承或叠加。
        original.duration = current.duration
        original.defaultOrder = current.defaultOrder
        work.restoredListening = restored
        if let metadata = archive.trackEdits?.removeValue(forKey: currentID),
           archive.trackEdits?[originalID] == nil { archive.trackEdits?[originalID] = metadata }
        archive.lastAudioPaths?.removeValue(forKey: currentID)
        archive.inventoryCandidateTrackIDs?.removeAll { $0 == currentID }
        if archive.inventoryCandidateTrackIDs?.isEmpty == true { archive.inventoryCandidateTrackIDs = nil }

        var collections = Set(original.collectionItems.compactMap { $0.collection?.id })
        for member in current.collectionItems {
            if let id = member.collection?.id, !collections.insert(id).inserted {
                member.track = nil
                member.collection = nil
                context.delete(member)
            } else {
                member.track = original
            }
        }
        current.collectionItems = []
        current.work = nil
        context.delete(current)
    }
}
