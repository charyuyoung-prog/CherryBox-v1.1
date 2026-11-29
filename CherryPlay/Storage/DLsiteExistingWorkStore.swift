import Foundation
import SwiftData

/// 从当前作品发起采集：补空白资料，介绍追加到原有文字字段，不建立第二份作品。
@MainActor enum DLsiteExistingWorkStore {
    static func apply(_ metadata: DLsiteMetadataDraft, cover: PreparedWorkArtwork?, images: [String: PreparedWorkArtwork], work: Work, hasCover: Bool, context: ModelContext) async throws {
        guard !work.isDeleted, work.trashedAt == nil else { throw WorkMetadataUpdateError.stale }
        let previousArchive = work.overviewArchive
        let previousSynopsis = work.customSynopsis, previousCharacters = work.customCharacters
        let previousCV = work.customCV, previousAliases = work.customCVAliases
        let previousTitle = work.officialTitle, previousDirectory = work.mediaDirectory, previousCount = work.fileCount
        var archive = WorkMetadataArchive.read(previousArchive) ?? WorkMetadataArchive(WorkOverview())
        if metadata.description?.textOnly.sections.isEmpty == false, archive.dlsiteDescription != nil { throw DLsiteExistingWorkError.existingSource }
        let description = metadata.description?.textOnly
        if let description {
            guard description.valid, description.code == metadata.code else { throw DLsiteMetadataError.mismatchedCode }
        }
        let routed = try description?.appendingIntroduction(synopsis: previousSynopsis ?? archive.synopsis, characters: previousCharacters ?? archive.characters)
        var archivedCover: ArchivedWorkImage?
        var archivedDocuments: [String: ArchivedWorkImage] = [:]
        var completed = false
        defer {
            if !completed {
                WorkDocumentStore.discardImages(archivedDocuments.values)
                if let url = try? archivedCover?.url() { try? FileManager.default.removeItem(at: url) }
            }
        }
        let owner = work.id
        if !hasCover, archive.coverImage == nil, archive.imagePaths?["cover"] == nil,
           archive.coverSelectionFrozen != true, let cover {
            let worker = Task.detached(priority: .utility) { try ArchiveAssets.storeWorkImage(owner: owner, source: cover.file) }
            archivedCover = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            archive.coverImage = archivedCover
        }
        archivedDocuments = try await WorkDocumentStore.archiveImages(images, owner: owner)
        if !archivedDocuments.isEmpty {
            archive.documentImages = (archive.documentImages ?? [:]).merging(archivedDocuments) { original, _ in original }
        }
        if var value = description, !value.sections.isEmpty {
            for index in value.sections.indices { value.sections[index].destination = nil }
            archive.dlsiteDescription = value
        }
        for (key, value) in metadata.sourceFields where archive.fields[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false { archive.fields[key] = value }
        let collectedCV = try description?.indexCollectedCharacters(in: &archive, workID: work.id,
            customCV: previousCV, aliases: previousAliases) ?? previousCV
        let encoded = try archive.encoded()
        try Task.checkCancellation()
        guard !work.isDeleted, work.trashedAt == nil, work.overviewArchive == previousArchive,
              work.customSynopsis == previousSynopsis, work.customCharacters == previousCharacters,
              work.customCV == previousCV, work.customCVAliases == previousAliases, work.officialTitle == previousTitle, work.mediaDirectory == previousDirectory, work.fileCount == previousCount else { throw WorkMetadataUpdateError.stale }
        work.overviewArchive = encoded
        work.customCV = collectedCV
        if let routed {
            work.customSynopsis = routed.synopsis.isEmpty ? previousSynopsis : routed.synopsis
            work.customCharacters = routed.characters.isEmpty ? previousCharacters : routed.characters
        }
        if previousTitle.isEmpty { work.officialTitle = metadata.title ?? "" }
        do {
            try context.save(); completed = true
            if archivedCover != nil || !archivedDocuments.isEmpty { MediaContentChanges.shared.publish(work, kinds: .artwork) }
        }
        catch {
            work.overviewArchive = previousArchive; work.customSynopsis = previousSynopsis; work.customCharacters = previousCharacters
            work.officialTitle = previousTitle; work.customCV = previousCV
            throw error
        }
    }
}

nonisolated enum DLsiteExistingWorkError: LocalizedError {
    case existingSource
    var errorDescription: String? { "此作品已有采集记录，请先使用“整理已采集内容”；本次未覆盖旧记录。" }
}
