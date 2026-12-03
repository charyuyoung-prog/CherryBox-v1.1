import Foundation
import SwiftData

/// 创建于detached任务；目录关联的查询、统计合并、关系迁移、删除和提交均不占用界面线程。
@ModelActor actor OpenListAssociationWriter {
    func apply(source: OpenListSource, files: [OpenListEntry], workID: UUID,
               inventory: InventoryScanMode? = nil, repair: OpenListInventoryRepair? = nil, replacingSource: Bool = false,
               separatesRecords: Bool = false, recordsOnly: Bool = false,
               beforeCommit: (@Sendable () throws -> Void)? = nil) throws -> OpenListSyncChanges {
        modelContext.autosaveEnabled = false
        try Task.checkCancellation()
        guard let work = try modelContext.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == workID })).first else {
            throw WorkRelinkError.changed
        }
        if let inventory {
            return try OpenListAssociation.writeInventory(source: source, files: files, to: work, mode: inventory,
                repair: repair, replacingSource: replacingSource, separatesRecords: separatesRecords,
                recordsOnly: recordsOnly, context: modelContext, beforeCommit: beforeCommit)
        }
        return try OpenListAssociation.write(source: source, files: files, to: work, context: modelContext, beforeCommit: beforeCommit)
    }
    func create(source: OpenListSource, files: [OpenListEntry], metadata: OpenListImportMetadata? = nil, beforeCommit: (@Sendable () throws -> Void)? = nil) throws -> UUID {
        modelContext.autosaveEnabled = false
        try Task.checkCancellation()
        let linked = try modelContext.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.trashedAt == nil }))
        guard !linked.contains(where: { OpenListSource.read($0.openListSource) == source }) else { throw OpenListSyncError.alreadyAssociated }
        if let identity = metadata?.identity {
            guard !linked.contains(where: {
                guard let fields = WorkSalesIdentity.archivedFields($0.overviewArchive) else { return false }
                return WorkSalesIdentity.resolve(fields: fields, platform: $0.salesPlatform) == identity
            }) else { throw OpenListImportError.changed }
        }
        let work = Work(customTitle: "")
        var overview = WorkOverview()
        overview.importFallbackTitle = source.folder.last ?? "在线作品"
        if let name = source.folder.last, let range = name.range(of: "(?<![A-Za-z0-9])(?:RJ|BJ)[0-9]{6,8}(?![0-9])", options: [.regularExpression, .caseInsensitive]) {
            overview.fields["车牌"] = String(name[range]).uppercased()
            overview.codeFromFilename = true; work.salesPlatform = WorkSalesIdentity.dlsite
        }
        var movedDirectory: URL?
        var createdCover: ArchivedWorkImage?
        do {
            var archive = WorkMetadataArchive(metadata?.overview ?? overview)
            if archive.coverImage == nil, archive.imagePaths?["cover"] == nil,
               archive.defaultCoverPath == nil, metadata?.overview.cover == nil,
               archive.coverSelectionFrozen != true, let source = BuiltinCatCover.randomURL {
                createdCover = try ArchiveAssets.storeWorkImage(owner: work.id, source: source)
                archive.coverImage = createdCover
            }
            work.overviewArchive = try archive.encoded()
            if let metadata {
                let relative = "Media/" + UUID().uuidString
                let destination = try WorkFiles.url(for: relative)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: metadata.directory, to: destination)
                movedDirectory = destination; work.mediaDirectory = relative
                work.salesPlatform = metadata.identity?.platform
                work.officialTitle = (metadata.overview.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                work.fileCount = metadata.overview.mediaFiles?.count ?? 0
            }
            work.trackRecordsVersion = 1
            modelContext.insert(work)
            _ = try OpenListAssociation.write(source: source, files: files, to: work, context: modelContext, beforeCommit: beforeCommit)
            return work.id
        } catch {
            modelContext.rollback()
            if let movedDirectory { try? FileManager.default.removeItem(at: movedDirectory) }
            if let url = try? createdCover?.url() { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

}

nonisolated enum OpenListSyncError: LocalizedError {
    case alreadyRunning, alreadyAssociated
    var errorDescription: String? {
        switch self {
        case .alreadyRunning: "这部作品的上一项处理尚未结束，请稍后重试。"
        case .alreadyAssociated: "此目录已有对应作品，请选择已有作品。"
        }
    }
}

nonisolated struct OpenListSyncChanges: Sendable {
    let collectionIDs: [UUID]
    let memberIDs: [UUID]
    var inventory: InventoryWorkResult? = nil
    var didWrite = true
}

nonisolated enum OpenListInventoryRepair: Sendable {
    case match(LibraryInventoryScan.MissingFile, path: String, manual: Bool = false, recordMode: TrackRecordInheritance = .add)
    case skip(LibraryInventoryScan.MissingFile)
    case remove(LibraryInventoryScan.MissingFile)

    var file: LibraryInventoryScan.MissingFile {
        switch self {
        case .match(let file, _, _, _), .skip(let file), .remove(let file): file
        }
    }
}
