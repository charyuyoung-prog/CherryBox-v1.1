import Foundation
import SwiftData

/// ZIP 解压到新的 UUID 目录后，只给纯文字空档案接入媒体；原文字与整理保留。
enum WorkZIPArchiveStore {
    static func isEmpty(_ work: Work) -> Bool {
        !work.isDeleted && work.trashedAt == nil && work.mediaDirectory.isEmpty && work.localTracks.filter { !$0.isDeleted }.isEmpty
    }
    /// 在异步复制前取得纯值；保存时仍需重新核对原档案。
    static func archive(_ presentation: WorkPresentation, for work: Work, expectedArchive: Data?) throws -> WorkMetadataArchive {
        guard isEmpty(work), work.overviewArchive == expectedArchive,
              var archive = WorkMetadataArchive.read(expectedArchive) else { throw ZIPImportPreviewError.changed }
        let scanned = WorkMetadataArchive(presentation.overview)
        archive.mediaFiles = scanned.mediaFiles
        archive.mediaAudioDurations = scanned.mediaAudioDurations
        archive.trackTags = (archive.trackTags ?? [:]).merging(scanned.trackTags ?? [:]) { original, _ in original }
        return archive
    }
    static func attach(_ presentation: WorkPresentation, imported: ImportedFiles, to work: Work,
                       expectedArchive: Data?, identity: WorkSalesIdentity, preparedArchive: WorkMetadataArchive, in context: ModelContext) throws {
        try Task.checkCancellation()
        guard isEmpty(work), work.overviewArchive == expectedArchive,
              WorkSalesIdentityStore.identity(for: work) == identity,
              WorkSalesIdentity.resolve(fields: presentation.overview.fields, platform: nil) == identity else {
            throw ZIPImportPreviewError.changed
        }
        let items = presentation.groups.flatMap(\.tracks)
        guard !items.isEmpty else { throw PendingImportError.noAudio }
        guard Set(items.map(\.relativePath)).count == items.count else { throw ZIPImportPreviewError.changed }
        let previous = (work.mediaDirectory, work.fileCount, work.audioCount, work.trackRecordsVersion)
        let data = try preparedArchive.encoded()
        var inserted: [Track] = []
        work.overviewArchive = data
        work.mediaDirectory = imported.mediaDirectory
        work.fileCount = imported.fileCount; work.audioCount = items.count; work.trackRecordsVersion = 1
        for (index, item) in items.enumerated() {
            let track = Track(work: work, relativePath: item.relativePath, duration: item.duration, defaultOrder: index)
            context.insert(track); inserted.append(track)
        }
        do { try context.save() }
        catch {
            for track in inserted { context.delete(track) }
            (work.mediaDirectory, work.fileCount, work.audioCount, work.trackRecordsVersion) = previous
            work.overviewArchive = expectedArchive
            throw error
        }
    }
}
