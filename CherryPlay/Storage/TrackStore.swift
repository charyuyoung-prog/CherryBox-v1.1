import Foundation
import SwiftData

/// 导入和库存更新保存音轨元数据；日常展示只读取数据库中的身份、时长与顺序。
@MainActor
enum TrackStore {
    static func loadPresentation(for work: Work, context: ModelContext, includingRemoved: Bool = false,
                                 selectedTracks: [Track]? = nil, readsCurrentFiles: Bool = false,
                                 archiveOnly: Bool = false) async throws -> WorkPresentation {
        let version = MediaContentChanges.shared.version(for: work.id)
        let path = archiveOnly ? "" : work.mediaDirectory
        let localExcluded = Set(work.excludedAudioPaths.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [])
        let remoteExcluded = Set(work.openListExcludedPaths.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [])
        func excluded(_ track: Track) -> Bool {
            (track.openListFile == nil ? localExcluded : remoteExcluded).contains(track.relativePath)
        }
        let tracks = selectedTracks.map { $0.filter { !$0.isDeleted && $0.work?.id == work.id } } ?? work.sourceTracks
        let records = tracks.filter { $0.openListFile == nil }.filter { includingRemoved || !excluded($0) }.map {
            StoredTrack(id: $0.id, relativePath: $0.relativePath,
                        duration: $0.duration, defaultOrder: $0.defaultOrder)
        }
        var presentation = try await readPresentation(path: path, records: records, archivedData: work.overviewArchive,
            coalescingFileAliases: !includingRemoved, revision: readsCurrentFiles || archiveOnly ? nil : version.presentation, workID: work.id)
        let remote = tracks.filter { $0.openListFile != nil && (includingRemoved || $0.openListAvailable && !excluded($0)) }
        var groups: [String: [PresentedTrack]] = [:]
        for track in remote.sorted(by: { $0.defaultOrder < $1.defaultOrder }) {
            guard let file = OpenListFile.read(track.openListFile) else { throw OpenListError.invalidResponse }
            let folder = (track.relativePath as NSString).deletingLastPathComponent
            groups[folder, default: []].append(PresentedTrack(id: track.id, relativePath: track.relativePath,
                title: presentation.overview.trackEdits[track.id.uuidString]?.title ?? ((track.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension,
                duration: track.duration, subtitle: nil, tags: presentation.overview.trackEdits[track.id.uuidString]?.tags ?? [],
                isAvailable: track.openListAvailable, hasOnlineSubtitle: file.subtitle != nil))
        }
        presentation.groups += groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map {
            PresentedTrackGroup(path: $0, title: $0.isEmpty ? "在线音轨" : ($0 as NSString).lastPathComponent, tracks: groups[$0]!)
        }
        presentation.mediaVersion = version
        return presentation
    }

    /// 分批查找最近可见记录；不把全库收听音轨一次加载到内存。
    /// 同步完成查找，批次之间不让用户操作改变偏移；保留未保存的context修改。
    static func lastVisibleListenedTrack(in context: ModelContext, batchSize: Int = 64) throws -> Track? {
        let limit = max(1, batchSize)
        var request = FetchDescriptor<Track>(
            predicate: #Predicate { $0.lastListenedAt != nil },
            sortBy: [SortDescriptor(\Track.lastListenedAt, order: .reverse)])
        request.fetchLimit = limit
        var offset = 0
        while true {
            try Task.checkCancellation()
            request.fetchOffset = offset
            let tracks = try context.fetch(request)
            if let track = tracks.first(where: { ($0.openListFile == nil || $0.openListAvailable) && WorkVisibility.allows($0) }) { return track }
            guard tracks.count >= limit else { return nil }
            offset += tracks.count
        }
    }

    static func scan(relativePath: String, durationPaths: Set<String>? = nil) async throws -> WorkPresentation {
        try await readPresentation(path: relativePath, records: nil, durationPaths: durationPaths)
    }

    /// 新导入与旧作品共用相同顺序：沿用现有分组与文件名排序；路径区分不同目录的同名音轨。
    static func saveRecords(from presentation: WorkPresentation, for work: Work, context: ModelContext) throws {
        guard work.trackRecordsVersion == 0 else { return }
        let root = work.mediaDirectory.isEmpty ? nil : try WorkFiles.url(for: work.mediaDirectory)
        func filePath(_ path: String) throws -> String {
            guard let root else { return path }
            return try WorkFiles.mediaFileURL(for: path, in: root).path
        }
        var existing = try Set(work.localTracks.map { try filePath($0.relativePath) })
        let additions = try presentation.groups.flatMap(\.tracks).filter { try existing.insert(filePath($0.relativePath)).inserted }
        let previousArchive = work.overviewArchive
        if WorkMetadataArchive.read(previousArchive)?.isUserUpdate != true,
           WorkMetadataArchive(presentation.overview).hasContent {
            var archive = WorkMetadataArchive(presentation.overview)
            archive.isUserUpdate = WorkMetadataArchive.read(previousArchive)?.isUserUpdate
            work.overviewArchive = try archive.encoded()
        }
        var inserted: [Track] = []
        var nextOrder = (work.localTracks.map(\.defaultOrder).max() ?? -1) + 1
        for item in additions {
            let track = Track(work: work, relativePath: item.relativePath,
                              duration: item.duration, defaultOrder: nextOrder)
            context.insert(track)
            inserted.append(track)
            nextOrder += 1
        }
        work.trackRecordsVersion = 1
        do {
            try context.save()
        } catch {
            // 不回滚整个 context，以免丢弃其他用户改动；仅撤销本轮补建。
            work.overviewArchive = previousArchive
            work.trackRecordsVersion = 0
            for track in inserted { context.delete(track) }
            throw error
        }
    }


    private static func readPresentation(path: String, records: [StoredTrack]?, archivedData: Data? = nil,
                                         durationPaths: Set<String>? = nil, coalescingFileAliases: Bool = true, revision: UInt64? = nil, workID: UUID? = nil) async throws -> WorkPresentation {
        if let records, let revision, let workID {
            return try await WorkPresentationCache.shared.load(.init(workID: workID, path: path, records: records, archive: archivedData,
                coalescing: coalescingFileAliases, revision: revision))
        }
        let worker = Task.detached(priority: .userInitiated) {
            try await WorkPresentation.load(relativePath: path, storedTracks: records, archivedData: archivedData,
                                            durationPaths: durationPaths, coalescingFileAliases: coalescingFileAliases)
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
}

nonisolated enum TrackOrderError: LocalizedError {
    case tracksChanged
    var errorDescription: String? { "音轨列表已变化，请重新打开排序页面。" }
}
