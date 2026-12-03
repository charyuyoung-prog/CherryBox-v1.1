import Foundation
import SwiftData
import AVFoundation

/// 确认现有文件基线，可明确选择同步时长；不替换媒体或重建音轨身份。
@MainActor enum InventoryFileReview {
    nonisolated struct Preview: Sendable {
        let workID: UUID
        let trackID: UUID
        let logicalPath: String
        let directory: String
        let oldDuration: Double?
        let currentDuration: Double
        let file: WorkRelinkFile
        let index: Data
    }

    static func prepare(work: Work, stamp: LibraryInventoryScan.Stamp) async throws -> Preview {
        guard !work.isDeleted, work.trashedAt == nil, BackupManifest.safePath(stamp.path),
              BackupManifest.safePath(work.mediaDirectory) else { throw WorkRelinkError.changed }
        let mappings = WorkMetadataArchive.read(work.overviewArchive)?.audioFilePaths ?? [:]
        let tracks = work.localTracks.filter { !$0.isDeleted && (mappings[$0.relativePath] ?? $0.relativePath) == stamp.path }
        guard tracks.count == 1 else { throw WorkRelinkError.changed }
        let id = work.id, trackID = tracks[0].id, logicalPath = tracks[0].relativePath, directory = work.mediaDirectory, duration = tracks[0].duration
        let worker = Task.detached(priority: .utility) {
            let index = try Data(contentsOf: LibraryInventoryScan.indexURL(id))
            let baseline = try JSONDecoder().decode([LibraryInventoryScan.Stamp].self, from: index)
            guard baseline.contains(where: { $0.path == stamp.path && $0 != stamp }) else { throw WorkRelinkError.changed }
            let root = try WorkFiles.scanURL(for: directory)
            let usage = try WorkMediaUsage.scan(root: root)
            guard !usage.directoryMissing, usage.skippedLinks == 0,
                  let file = usage.files.first(where: { $0.isPlayableTrack && $0.path == stamp.path }),
                  file.bytes == stamp.bytes, file.modified == stamp.modified else { throw WorkRelinkError.changed }
            let snapshot = try WorkRelinkFile.read(file, target: file.path, root: root)
            let time = try await AVURLAsset(url: root.appendingPathComponent(file.path)).load(.duration)
            let seconds = CMTimeGetSeconds(time)
            guard seconds.isFinite, seconds > 0 else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            return Preview(workID: id, trackID: trackID, logicalPath: logicalPath, directory: directory, oldDuration: duration,
                           currentDuration: seconds, file: snapshot, index: index)
        }
        let preview = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        try validate(preview, work: work)
        return preview
    }

    private static func validate(_ preview: Preview, work: Work) throws {
        let tracks = work.localTracks.filter { !$0.isDeleted && $0.relativePath == preview.logicalPath }
        let mappings = WorkMetadataArchive.read(work.overviewArchive)?.audioFilePaths ?? [:]
        guard !work.isDeleted, work.trashedAt == nil, work.id == preview.workID,
              work.mediaDirectory == preview.directory, tracks.count == 1,
              (mappings[preview.logicalPath] ?? preview.logicalPath) == preview.file.sourcePath,
              tracks[0].id == preview.trackID, tracks[0].duration == preview.oldDuration else { throw WorkRelinkError.changed }
    }

    static func accept(_ preview: Preview, work: Work, updatingDuration: Bool = false,
                       context: ModelContext? = nil, beforeUpdating: (() throws -> Void)? = nil) async throws {
        guard preview.currentDuration.isFinite, preview.currentDuration > 0 else { throw WorkRelinkError.changed }
        if updatingDuration {
            guard let context, work.modelContext === context else { throw WorkRelinkError.changed }
        }
        try validate(preview, work: work)
        let worker = Task.detached(priority: .utility) {
            let root = try WorkFiles.scanURL(for: preview.directory)
            let usage = try WorkMediaUsage.scan(root: root)
            guard !usage.directoryMissing, usage.skippedLinks == 0,
                  let file = usage.files.first(where: { $0.isPlayableTrack && $0.path == preview.file.sourcePath }) else { throw WorkRelinkError.changed }
            let current = try WorkRelinkFile.read(file, target: file.path, root: root)
            guard current.bytes == preview.file.bytes, current.modified == preview.file.modified,
                  current.digest == preview.file.digest else { throw WorkRelinkError.changed }
        }
        try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        try validate(preview, work: work)
        let url = try LibraryInventoryScan.indexURL(preview.workID)
        guard try Data(contentsOf: url) == preview.index else { throw WorkRelinkError.changed }
        var baseline = try JSONDecoder().decode([LibraryInventoryScan.Stamp].self, from: preview.index)
        guard let position = baseline.firstIndex(where: { $0.path == preview.file.sourcePath }) else { throw WorkRelinkError.changed }
        baseline[position] = LibraryInventoryScan.Stamp(path: preview.file.sourcePath, bytes: preview.file.bytes, modified: preview.file.modified)
        let updatedIndex = try LibraryInventoryScan.encodedBaseline(baseline)
        if updatingDuration, let context {
            // 释放正在播放的当前音轨并保存最新位置后，再读取需要调整的位置。
            try beforeUpdating?()
            try validate(preview, work: work)
            guard let track = work.localTracks.first(where: { !$0.isDeleted && $0.id == preview.trackID }) else { throw WorkRelinkError.changed }
            let oldPosition = track.listeningPosition
            let oldArchive = work.overviewArchive
            if var archive = WorkMetadataArchive.read(oldArchive), archive.mediaAudioDurations != nil {
                archive.mediaAudioDurations?[preview.file.sourcePath] = preview.currentDuration
                work.overviewArchive = try archive.encoded()
            }
            track.duration = preview.currentDuration
            track.listeningPosition = oldPosition.isFinite ? min(max(0, oldPosition), preview.currentDuration) : 0
            do { try context.save() }
            catch {
                work.overviewArchive = oldArchive
                track.duration = preview.oldDuration
                track.listeningPosition = oldPosition
                throw error
            }
        }
        if updatingDuration { MediaContentChanges.shared.publish(work, kinds: .all) }
        // 数据库先保存；失败不清提示。缓存写失败不撤销已经持久化的时长。
        do { try updatedIndex.write(to: url, options: .atomic) }
        catch {
            if updatingDuration { throw InventoryFileReviewError.baselineAfterSave(error.localizedDescription) }
            throw error
        }
    }
}

nonisolated enum InventoryFileReviewError: LocalizedError {
    case baselineAfterSave(String)
    var errorDescription: String? {
        switch self {
        case .baselineAfterSave(let reason): "音轨时长及播放位置已保存，但检查基线未保存，变化提示仍保留。请重新扫描后核对。\n" + reason
        }
    }
}
