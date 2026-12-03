import Foundation
import SwiftData

/// 只移动 App 自有待导入目录；持久记录使移动与落库之间的中断可以恢复。
nonisolated enum PendingWorkMove {
    struct Receipt: Codable, Sendable {
        let source: String
        let destination: String
        let fileCount: Int
    }
    static func journal(_ receipt: Receipt, library: URL) -> URL {
        library.appendingPathComponent("PendingImports/" + receipt.destination.split(separator: "/").last! + ".json")
    }
    static func sourceURL(_ path: String, inbox: URL) throws -> URL {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let source = inbox.appendingPathComponent(path)
        guard source.resolvingSymlinksInPath().path == source.standardizedFileURL.path else { throw CocoaError(.fileReadInvalidFileName) }
        return source
    }
    static func prepare(_ entry: PendingWorkScan.Entry, inbox: URL, library: URL) throws -> Receipt {
        let trace = PerformanceTrace.begin(.pendingMovePreparation)
        defer { trace.end() }
        let manager = FileManager.default
        let source = try sourceURL(entry.id, inbox: inbox)
        guard try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw CocoaError(.fileReadInvalidFileName) }
        var count = 0
        var enumerationFailed = false
        guard let files = manager.enumerator(at: source, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey], errorHandler: { _, _ in enumerationFailed = true; return false }) else { throw CocoaError(.fileReadUnknown) }
        for case let url as URL in files {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
            if values.isRegularFile == true { count += 1 }
            guard count <= 100_000 else { throw CocoaError(.fileReadTooLarge) }
        }
        guard !enumerationFailed else { throw CocoaError(.fileReadUnknown) }
        let receipt = Receipt(source: entry.id, destination: "Media/" + UUID().uuidString, fileCount: count)
        let log = journal(receipt, library: library)
        try manager.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(receipt).write(to: log, options: .atomic)
        let destination = library.appendingPathComponent(receipt.destination)
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Task.checkCancellation()
        do {
            let moveTrace = PerformanceTrace.begin(.pendingMove)
            defer { moveTrace.end() }
            try manager.moveItem(at: source, to: destination)
        }
        catch { throw error }
        return receipt
    }
    static func finish(_ receipt: Receipt, library: URL) throws {
        try FileManager.default.removeItem(at: journal(receipt, library: library))
    }
    static func restore(_ receipt: Receipt, inbox: URL, library: URL) throws {
        let manager = FileManager.default
        let source = try sourceURL(receipt.source, inbox: inbox)
        let destination = library.appendingPathComponent(receipt.destination)
        if manager.fileExists(atPath: destination.path) {
            guard !manager.fileExists(atPath: source.path) else { throw CocoaError(.fileWriteFileExists) }
            try manager.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: destination, to: source)
        } else if !manager.fileExists(atPath: source.path) {
            throw CocoaError(.fileNoSuchFile)
        }
        try finish(receipt, library: library)
    }
    static func recover(inbox: URL, library: URL, savedPaths: Set<String>) throws {
        let logs = library.appendingPathComponent("PendingImports")
        guard FileManager.default.fileExists(atPath: logs.path) else { return }
        for log in try FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: nil) where log.pathExtension == "json" {
            let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: log))
            let parts = receipt.destination.split(separator: "/")
            guard parts.count == 2, parts[0] == "Media", UUID(uuidString: String(parts[1])) != nil,
                  journal(receipt, library: library).lastPathComponent == log.lastPathComponent else { throw CocoaError(.fileReadCorruptFile) }
            if savedPaths.contains(receipt.destination) { try finish(receipt, library: library) }
            else { try restore(receipt, inbox: inbox, library: library) }
        }
    }
}

@MainActor enum PendingWorkImport {
    static func run(_ entry: PendingWorkScan.Entry, context: ModelContext, allowDuplicate: Bool = false, existing: Work? = nil, inPlace: Bool = false) async throws {
        if let existing { try validateEmpty(existing, entry: entry) }
        let oldPath = existing?.mediaDirectory ?? "", oldFiles = existing?.fileCount ?? 0
        let oldAudio = existing?.audioCount ?? 0, oldVersion = existing?.trackRecordsVersion ?? 0
        let oldArchive = existing?.overviewArchive
        let oldScanPath = existing?.libraryScanPath
        let library = try WorkFiles.libraryURL().resolvingSymlinksInPath()
        let inbox = inPlace ? library : try PendingWorkScan.inboxURL().resolvingSymlinksInPath()
        if inPlace { try validateUnlinked(entry.boundPath, context: context) }
        let mover = Task.detached(priority: .utility) {
            if inPlace {
                let source = try LibraryFolderScan.sourceURL(entry)
                let usage = try WorkMediaUsage.scan(root: source)
                guard !usage.directoryMissing, usage.skippedLinks == 0, usage.files.count <= 100_000 else { throw WorkRelinkError.changed }
                return PendingWorkMove.Receipt(source: entry.id, destination: entry.boundPath, fileCount: usage.files.count)
            }
            return try PendingWorkMove.prepare(entry, inbox: inbox, library: library)
        }
        let receipt = try await withTaskCancellationHandler(operation: { try await mover.value }, onCancel: { mover.cancel() })
        var inserted: Work?
        var added: [Track] = []
        var changedExisting = false
        var preparedCover: WorkCoverArchiveStore.Prepared?
        do {
            try Task.checkCancellation()
            var presentation = try await TrackStore.scan(relativePath: receipt.destination)
            try Task.checkCancellation()
            guard let original = entry.overview else { throw ZIPImportPreviewError.changed }
            let preview = ZIPImportPreview(title: entry.title, code: entry.code, identity: entry.identity, overview: original)
            presentation.overview = try preview.validatedOverview(presentation.overview)
            presentation.groups = presentation.groups.compactMap { group in
                var copy = group
                copy.tracks = copy.tracks.filter { $0.duration.map { $0.isFinite && $0 > 0 } == true }
                return copy.tracks.isEmpty ? nil : copy
            }
            guard presentation.trackCount > 0 else { throw PendingImportError.noAudio }
            let title = (presentation.overview.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing {
                try validateEmpty(existing, entry: entry)
                guard presentation.trackCount > 0 else { throw PendingImportError.noAudio }
                guard existing.overviewArchive == oldArchive else { throw ZIPImportPreviewError.changed }
                guard var archive = WorkMetadataArchive.read(oldArchive) else { throw ZIPImportPreviewError.changed }
                let scannedArchive = WorkMetadataArchive(presentation.overview)
                archive.mediaFiles = scannedArchive.mediaFiles
                archive.mediaAudioDurations = scannedArchive.mediaAudioDurations
                archive.trackTags = (archive.trackTags ?? [:]).merging(scannedArchive.trackTags ?? [:]) { original, _ in original }
                let owner = existing.id, directory = receipt.destination, input = archive, fallback = presentation.overview.cover
                let task = Task.detached(priority: .utility) {
                    try WorkCoverArchiveStore.prepareImport(owner: owner, directory: directory, archive: input, fallback: fallback)
                }
                preparedCover = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
                try Task.checkCancellation()
                try validateEmpty(existing, entry: entry)
                guard existing.overviewArchive == oldArchive else { throw ZIPImportPreviewError.changed }
                guard preparedCover?.unavailable == false else { throw ZIPImportPreviewError.changed }
                archive = preparedCover!.archive
                if inPlace { try validateUnlinked(entry.boundPath, context: context) }
                let data = try archive.encoded()
                changedExisting = true
                existing.overviewArchive = data
                existing.mediaDirectory = receipt.destination
                if inPlace { existing.libraryScanPath = entry.boundPath }
                existing.fileCount = receipt.fileCount
                existing.audioCount = presentation.trackCount; existing.trackRecordsVersion = 1
                for (index, item) in presentation.groups.flatMap(\.tracks).enumerated() {
                    let track = Track(work: existing, relativePath: item.relativePath, duration: item.duration, defaultOrder: index)
                    context.insert(track); added.append(track)
                }
                try context.save()
                if !inPlace { try? PendingWorkMove.finish(receipt, library: library) }
                return
            }
            if !allowDuplicate, let identity = entry.identity, !(try WorkSalesIdentityStore.candidates(for: identity, in: context)).isEmpty { throw ZIPImportPreviewError.changed }
            let work = Work(customTitle: "")
            work.officialTitle = title; work.salesPlatform = entry.identity?.platform
            work.mediaDirectory = receipt.destination
            if inPlace { work.libraryScanPath = entry.boundPath }
            work.fileCount = receipt.fileCount
            work.audioCount = presentation.trackCount
            let owner = work.id, directory = receipt.destination
            let input = WorkMetadataArchive(presentation.overview), fallback = presentation.overview.cover
            let task = Task.detached(priority: .utility) {
                try WorkCoverArchiveStore.prepareImport(owner: owner, directory: directory, archive: input,
                                                        fallback: fallback, usesBuiltinFallback: true)
            }
            preparedCover = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            try Task.checkCancellation()
            guard preparedCover?.unavailable == false else { throw ZIPImportPreviewError.changed }
            if !allowDuplicate, let identity = entry.identity, !(try WorkSalesIdentityStore.candidates(for: identity, in: context)).isEmpty { throw ZIPImportPreviewError.changed }
            if inPlace { try validateUnlinked(entry.boundPath, context: context) }
            presentation.overview = preparedCover!.archive.applying(to: presentation.overview, mediaRoot: try WorkFiles.url(for: receipt.destination))
            context.insert(work); inserted = work
            try TrackStore.saveRecords(from: presentation, for: work, context: context)
        } catch {
            preparedCover?.discard()
            if let inserted { context.delete(inserted) }
            if let existing, changedExisting {
                for track in added { context.delete(track) }
                existing.mediaDirectory = oldPath; existing.fileCount = oldFiles
                existing.audioCount = oldAudio; existing.trackRecordsVersion = oldVersion
                existing.overviewArchive = oldArchive
                existing.libraryScanPath = oldScanPath
            }
            if !inPlace {
                do { try PendingWorkMove.restore(receipt, inbox: inbox, library: library) }
                catch { throw PendingImportError.recovery(error.localizedDescription) }
            }
            throw error
        }
        // 已保存的档案不因日志清理失败而回退；下次扫描按数据库状态清理日志。
        if !inPlace { try? PendingWorkMove.finish(receipt, library: library) }
    }

    /// 正在使用的故事仍独占来源；回收站中的旧档案不参与新建档。
    private static func validateUnlinked(_ path: String, context: ModelContext) throws {
        guard BackupManifest.safePath(path) else { throw WorkRelinkError.changed }
        try WorkFolderAssociation.checkOwnership(paths: [path], context: context)
    }

    private static func validateEmpty(_ work: Work, entry: PendingWorkScan.Entry) throws {
        guard !work.isDeleted, work.trashedAt == nil, work.mediaDirectory.isEmpty,
              work.localTracks.isEmpty,
              let identity = entry.identity, WorkSalesIdentityStore.identity(for: work) == identity else {
            throw PendingImportError.notEmpty
        }
    }

    static func saveArchive(_ overview: WorkOverview, context: ModelContext, allowDuplicate: Bool = false, libraryScanPath: String? = nil) throws -> Work {
        let title = (overview.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let identity = WorkSalesIdentity.resolve(fields: overview.fields, platform: nil)
        guard !title.isEmpty || overview.importFallbackTitle != nil else { throw ZIPImportPreviewError.incompleteMetadata }
        if !allowDuplicate, let identity, !(try WorkSalesIdentityStore.candidates(for: identity, in: context)).isEmpty { throw ZIPImportPreviewError.changed }
        var archive = WorkMetadataArchive(overview)
        archive.imagePaths = nil; archive.isUserUpdate = true
        let work = Work(customTitle: "")
        work.libraryScanPath = libraryScanPath
        work.officialTitle = title; work.salesPlatform = identity?.platform
        let createdCover: ArchivedWorkImage?
        if archive.coverImage == nil, archive.coverSelectionFrozen != true {
            createdCover = try WorkCoverArchiveStore.storeImportCover(owner: work.id, source: overview.cover)
            archive.coverImage = createdCover
            archive.coverSelectionFrozen = true
        } else { createdCover = nil }
        do {
            work.overviewArchive = try archive.encoded()
            work.trackRecordsVersion = 1
            context.insert(work)
            do { try context.save() } catch { context.delete(work); throw error }
            return work
        } catch {
            if let url = try? createdCover?.url() { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    static func archive(_ entry: PendingWorkScan.Entry, context: ModelContext, allowDuplicate: Bool = false, inPlace: Bool = false) async throws {
        if inPlace { try validateUnlinked(entry.boundPath, context: context) }
        if let metadata = entry.metadataURL {
            let document = try inPlace ? LibraryFolderScan.sourceURL(entry) : metadata
            let reader = Task.detached(priority: .utility) { try WorkMetadataFileImport.read(document) }
            let current = try await withTaskCancellationHandler(operation: { try await reader.value }, onCancel: { reader.cancel() })
            try Task.checkCancellation()
            guard let original = entry.overview,
                  try WorkMetadataArchive(current.overview).encoded() == WorkMetadataArchive(original).encoded() else { throw ZIPImportPreviewError.changed }
            if inPlace { try validateUnlinked(entry.boundPath, context: context) }
            _ = try saveArchive(current.overview, context: context, allowDuplicate: allowDuplicate, libraryScanPath: inPlace ? entry.boundPath : nil)
            return
        }
        let root = try inPlace ? LibraryFolderScan.sourceURL(entry) : PendingWorkMove.sourceURL(entry.id, inbox: PendingWorkScan.inboxURL().resolvingSymlinksInPath())
        let reader = Task.detached(priority: .utility) { try PendingWorkScan.scan(root, singleWork: true) }
        let scan = try await withTaskCancellationHandler(operation: { try await reader.value }, onCancel: { reader.cancel() })
        try Task.checkCancellation()
        guard scan.entries.count == 1, scan.issues.isEmpty, let current = scan.entries.first,
              current.id.isEmpty, current.title == entry.title, current.code == entry.code,
              current.identity == entry.identity, let overview = current.overview else { throw ZIPImportPreviewError.changed }
        if inPlace { try validateUnlinked(entry.boundPath, context: context) }
        let coverReader = Task.detached(priority: .utility) { try WorkPresentation.overview(directory: root).cover }
        let cover = try await withTaskCancellationHandler(operation: { try await coverReader.value }, onCancel: { coverReader.cancel() })
        try Task.checkCancellation()
        if inPlace { try validateUnlinked(entry.boundPath, context: context) }
        var archivedOverview = overview
        archivedOverview.cover = cover
        _ = try saveArchive(archivedOverview, context: context, allowDuplicate: allowDuplicate, libraryScanPath: inPlace ? entry.boundPath : nil)
    }
}
nonisolated enum PendingImportError: LocalizedError {
    case recovery(String), notEmpty, noAudio
    var errorDescription: String? {
        switch self {
        case .noAudio: return "来源没有可识别音轨，档案和来源均保留，暂不接入媒体。"
        case .notEmpty: return "该档案已有媒体目录或音轨，不能按空档案整部接入。请核对补回缺失音轨。"
        case .recovery(let message): return "未完成导入，文件回退需要处理：" + message + "。媒体仍保留，请勿重复放入同名文件夹。" }
    }
}
