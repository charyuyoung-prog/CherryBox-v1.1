import Foundation
import SwiftData

/// 待听仅保存原音轨上的标记和顺序，不复制音频，也不永久保存封面或字幕路径。
@MainActor enum LaterListeningStore {
    static func tracks(in context: ModelContext) throws -> [Track] {
        let request = FetchDescriptor<Track>(predicate: #Predicate { $0.laterPosition != nil })
        return try context.fetch(request).sorted {
            if $0.laterPosition != $1.laterPosition { return $0.laterPosition! < $1.laterPosition! }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    static func add(_ track: Track) throws {
        guard !track.isDeleted, let context = track.modelContext else { throw LaterListeningError.unavailable }
        guard track.laterPosition == nil else { return }
        let last = try tracks(in: context).compactMap(\.laterPosition).max() ?? -1
        guard last < Int.max else { throw LaterListeningError.orderLimit }
        track.laterPosition = last + 1
        do { try context.save() }
        catch { track.laterPosition = nil; throw error }
    }

    static func remove(_ track: Track) throws {
        guard let previous = track.laterPosition else { return }
        guard !track.isDeleted, let context = track.modelContext else { throw LaterListeningError.unavailable }
        track.laterPosition = nil
        do { try context.save() }
        catch { track.laterPosition = previous; throw error }
    }
}

nonisolated enum LaterListeningError: LocalizedError {
    case unavailable, orderLimit
    var errorDescription: String? {
        switch self {
        case .unavailable: "音轨记录暂不可用，请返回作品重新选择。"
        case .orderLimit: "稍后再听的顺序已达到上限。"
        }
    }
}
