import Foundation
import SwiftData

/// 音轨成员移除保留记录和媒体；显式重新添加复用原身份与进度。
@MainActor enum WorkAudioManagementStore {
    /// 一次保存增减与排序草稿；失败只撤回本次修改。
    static func saveDraft(_ items: [PresentedTrack], visiblePaths: Set<String>, to work: Work,
                          expectedPaths: Set<String>, context: ModelContext) throws -> [UUID] {
        let paths = Set(items.map(\.relativePath))
        let records = Dictionary(work.sourceTracks.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
        let archive = WorkMetadataArchive.read(work.overviewArchive)
        var seen = Set<String>()
        let mediaRecords = work.sourceTracks.sorted {
            if $0.defaultOrder != $1.defaultOrder { return $0.defaultOrder < $1.defaultOrder }
            if $0.relativePath != $1.relativePath { return $0.relativePath < $1.relativePath }
            return $0.id.uuidString < $1.id.uuidString
        }.filter { track in
            guard !work.usesOpenList, let inventory = archive?.mediaAudioDurations else { return true }
            let source = archive?.audioFilePaths?[track.relativePath] ?? track.relativePath
            return inventory[source] != nil && seen.insert(source).inserted
        }
        guard !work.isDeleted, work.trashedAt == nil,
              Set(mediaRecords.map(\.relativePath)) == expectedPaths,
              paths == expectedPaths, paths.count == items.count,
              visiblePaths.isSubset(of: paths),
              items.allSatisfy({ BackupManifest.safePath($0.relativePath) && records[$0.relativePath]?.id == $0.id }) else { throw TrackOrderError.tracksChanged }
        let previous = work.usesOpenList ? work.openListExcludedPaths : work.excludedAudioPaths
        let orders = work.sourceTracks.map { ($0, $0.defaultOrder) }
        var kept: [Track] = []
        for (position, item) in items.enumerated() {
            guard let track = records[item.relativePath] else { throw TrackOrderError.tracksChanged }
            track.defaultOrder = position
            if visiblePaths.contains(item.relativePath) { kept.append(track) }
        }
        let retainedHistory = excludedPaths(for: work).subtracting(expectedPaths)
        try setExcluded(retainedHistory.union(paths.subtracting(visiblePaths)), for: work)
        do { try context.save(); return kept.map(\.id) }
        catch {
            if work.usesOpenList { work.openListExcludedPaths = previous } else { work.excludedAudioPaths = previous }
            for (track, order) in orders { track.defaultOrder = order }
            throw error
        }
    }

    private static func setExcluded(_ paths: Set<String>, for work: Work) throws {
        let data = try JSONEncoder().encode(paths.sorted())
        if work.usesOpenList { work.openListExcludedPaths = data } else { work.excludedAudioPaths = data }
    }

    static func excludedPaths(for work: Work, online: Bool? = nil) -> Set<String> {
        guard let data = (online ?? work.usesOpenList) ? work.openListExcludedPaths : work.excludedAudioPaths else { return [] }
        return Set((try? JSONDecoder().decode([String].self, from: data)) ?? [])
    }

    static func add(_ items: [PresentedTrack], to work: Work, context: ModelContext) throws {
        guard work.modelContext === context, !work.isDeleted, work.trashedAt == nil else { throw TrackOrderError.tracksChanged }
        let previous = work.excludedAudioPaths
        var excluded = Set((work.excludedAudioPaths.flatMap { try? JSONDecoder().decode([String].self, from: $0) }) ?? [])
        var nextOrder = (work.localTracks.map(\.defaultOrder).max() ?? -1) + 1
        var inserted: [Track] = []
        let root = try WorkFiles.url(for: work.mediaDirectory)
        // 与库存扫描共用路径恢复规则，重新添加时复用旧记录及其收听进度。
        let mappings = WorkMetadataArchive.read(work.overviewArchive)?.audioFilePaths ?? [:]
        let byID = Dictionary(uniqueKeysWithValues: work.localTracks.map { ($0.id, $0) })
        let aliases = try Dictionary(grouping: work.localTracks.sorted { $0.defaultOrder < $1.defaultOrder }) {
            try WorkFiles.audioFileURL(path: $0.relativePath, id: $0.id, mappings: mappings, in: root).path
        }
        var recordedFiles = aliases.compactMapValues(\.first)
        let sorted = items.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        let resolvedItems = try sorted.map { item -> (PresentedTrack, String) in
            if let known = byID[item.id] {
                return (item, try WorkFiles.audioFileURL(path: known.relativePath, id: known.id, mappings: mappings, in: root).path)
            }
            // “重新加入”来自当前文件清单时，路径是实际源路径，不能再套旧逻辑路径的对应。
            return (item, try WorkFiles.mediaFileURL(for: item.relativePath, in: root).path)
        }
        let logical = Set(work.localTracks.map(\.relativePath))
        let additions = resolvedItems.filter { recordedFiles[$0.1] == nil }
        guard additions.allSatisfy({ !logical.contains($0.0.relativePath) }),
              Set(additions.map { $0.0.relativePath }).count == additions.count else { throw AudioAdditionError.pathConflict }
        for (item, file) in resolvedItems {
            if let track = recordedFiles[file] {
                // 恢复已有音轨只改变显隐，不把它移到末尾。
                for alias in aliases[file] ?? [track] {
                    excluded.remove(alias.relativePath)
                }
            } else {
                let track = Track(work: work, relativePath: item.relativePath, duration: item.duration, defaultOrder: nextOrder)
                context.insert(track); inserted.append(track); recordedFiles[file] = track; nextOrder += 1
            }
        }
        work.excludedAudioPaths = try JSONEncoder().encode(excluded.sorted())
        do { try context.save() }
        catch {
            work.excludedAudioPaths = previous
            for track in inserted { context.delete(track) }
            throw error
        }
    }

    static func edit(_ ids: [UUID], for work: Work, context: ModelContext) throws {
        let excluded = excludedPaths(for: work)
        let active = work.sourceTracks.filter { !excluded.contains($0.relativePath) }
        let indexed = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        guard Set(ids).count == ids.count, ids.allSatisfy({ indexed[$0] != nil }) else { throw TrackOrderError.tracksChanged }
        let keep = Set(ids)
        var removed = excluded
        for track in active where !keep.contains(track.id) { removed.insert(track.relativePath) }
        let previous = work.usesOpenList ? work.openListExcludedPaths : work.excludedAudioPaths
        let orders = work.sourceTracks.map { ($0, $0.defaultOrder) }
        try setExcluded(removed, for: work)
        let fullOrder = work.sourceTracks.sorted {
            $0.defaultOrder == $1.defaultOrder ? $0.relativePath < $1.relativePath : $0.defaultOrder < $1.defaultOrder
        }
        var next = ids.makeIterator()
        for (position, track) in fullOrder.enumerated() {
            // 隐藏项仍占据原顺序位置，剩余可见项只在可见槽位内重新排序。
            if keep.contains(track.id), let id = next.next() { indexed[id]?.defaultOrder = position }
            else { track.defaultOrder = position }
        }
        do { try context.save() }
        catch {
            if work.usesOpenList { work.openListExcludedPaths = previous } else { work.excludedAudioPaths = previous }
            for (track, order) in orders { track.defaultOrder = order }
            throw error
        }
    }
}

nonisolated enum AudioAdditionError: LocalizedError {
    case pathConflict
    var errorDescription: String? { "这个文件与档案中的旧路径重名，尚未明确对应。请通过重新关联文件夹核对，原音轨和记录已保留。" }
}
