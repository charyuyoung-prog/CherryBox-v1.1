import Foundation
import SwiftData

/// 旧封面兼容与完整导入的图片准备入口，只复制确定采用的图，不保存模型、不枚举其他作品。
nonisolated enum WorkCoverArchiveStore {
    struct Prepared: Sendable {
        var archive: WorkMetadataArchive
        var created: ArchivedWorkImage?
        var createdRoles: [ArchivedWorkImage] = []
        var unavailable = false
        func discard() {
            for reference in createdRoles + [created].compactMap({ $0 }) {
                if let url = try? reference.url() { try? FileManager.default.removeItem(at: url) }
            }
        }
    }
    /// 封面不是导入前置条件；失败时尝试内置图，角色图仍按原有规则核对。
    static func prepareImport(owner: UUID, directory: String, archive: WorkMetadataArchive, fallback: URL? = nil, usesBuiltinFallback: Bool = false) throws -> Prepared {
        var result: Prepared
        do { result = try prepare(owner: owner, directory: directory, archive: archive, fallback: fallback) }
        catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            result = Prepared(archive: archive, unavailable: true)
        }
        do {
            let coverFailed = result.unavailable
            if coverFailed {
                result.unavailable = false
                result.archive.imagePaths?.removeValue(forKey: "cover")
                result.archive.defaultCoverPath = nil
                result.archive.coverSelectionFrozen = true
            }
            if result.archive.coverImage == nil,
               coverFailed || (usesBuiltinFallback && result.archive.coverSelectionFrozen != true) {
                result.created = try storeImportCover(owner: owner, source: nil)
                result.archive.coverImage = result.created
                // 保存失败时也不再回退到那张不可用的源封面。
                result.archive.coverSelectionFrozen = true
            }
            let roles = try WorkRoleImageArchiveStore.prepare(owner: owner, directory: directory, archive: result.archive)
            result.createdRoles = roles.created
            guard roles.unavailable == 0 else { throw WorkArtworkUpdateError.adoptedImageUnavailable(roles.unavailablePaths.sorted().first ?? "角色图片") }
            result.archive = roles.archive
            try Task.checkCancellation()
            return result
        } catch { result.discard(); throw error }
    }

    /// 仅新建／接入媒体时使用；不影响已有档案图片的迁移与明确换图保存。
    static func storeImportCover(owner: UUID, source: URL?) throws -> ArchivedWorkImage? {
        for candidate in [source, BuiltinCatCover.randomURL].compactMap({ $0 }) {
            try Task.checkCancellation()
            do { return try ArchiveAssets.storeWorkImage(owner: owner, source: candidate) }
            catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation() }
        }
        return nil
    }
    static func prepare(owner: UUID, directory: String, archive: WorkMetadataArchive, fallback: URL? = nil) throws -> Prepared {
        var result = Prepared(archive: archive)
        guard archive.coverImage == nil, archive.coverSelectionFrozen != true else { return result }
        let imagePaths = try archive.legacyImageDirectory.map { try ArchiveAssets.paths(directory: $0) } ?? (archive.mediaFiles ?? [])
        let indexed = imagePaths.filter {
            ArchiveAssets.imageExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
                && !$0.split(separator: "/").contains("_CherryPlayImages")
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // 使用原档案记录的选择；原图缺失不能自动换成另一张当前存在的图。
        let path = archive.imagePaths?["cover"] ?? archive.defaultCoverPath
            ?? indexed.first(where: { ["cover", "folder", "封面"].contains(URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent.lowercased()) })
            ?? indexed.first
        let source: URL?
        if let path {
            guard BackupManifest.safePath(path), !directory.isEmpty else { result.unavailable = true; return result }
            if ArchiveAssets.contains(directory: directory, path: path) { source = try ArchiveAssets.target(directory: directory, path: path) }
            else {
                let visible = try WorkFiles.sourceFileURL(for: path, in: WorkFiles.url(for: directory))
                let oldRoot = WorkFiles.privateLibraryLocation().appendingPathComponent(directory)
                let old = try WorkFiles.sourceFileURL(for: path, in: oldRoot)
                source = FileManager.default.fileExists(atPath: visible.path) ? visible : old
            }
        } else { source = fallback }
        guard let source else { return result }
        let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true else { result.unavailable = true; return result }
        let image = try ArchiveAssets.storeWorkImage(owner: owner, source: source)
        result.created = image; result.archive.coverImage = image
        return result
    }
}

/// 只在启动准备事件运行；独立context逐批处理，主界面尚未开放，不与UI context交叉读模型。
@ModelActor actor WorkCoverArchiveMigration {
    struct Report: Sendable {
        var converted = 0
        var retained = 0
        var unavailable = 0
    }
    func run() throws -> Report {
        modelContext.autosaveEnabled = false
        var report = Report(), offset = 0
        while true {
            try Task.checkCancellation()
            var request = FetchDescriptor<Work>(sortBy: [SortDescriptor(\Work.importedAt)])
            request.fetchLimit = 64; request.fetchOffset = offset
            let works = try modelContext.fetch(request)
            guard !works.isEmpty else { return report }
            for work in works {
                try Task.checkCancellation()
                if WorkSummaryArchive.read(work.overviewArchive)?.coverImage != nil { report.retained += 1; continue }
                let previous = work.overviewArchive
                let archive: WorkMetadataArchive
                if let stored = WorkMetadataArchive.read(previous) { archive = stored }
                else {
                    guard previous == nil, !work.mediaDirectory.isEmpty,
                          let root = try? WorkFiles.url(for: work.mediaDirectory),
                          FileManager.default.fileExists(atPath: root.path) else { continue }
                    archive = WorkMetadataArchive(try WorkPresentation.overview(directory: root))
                }
                let prepared: WorkCoverArchiveStore.Prepared
                do { prepared = try WorkCoverArchiveStore.prepare(owner: work.id, directory: archive.legacyImageDirectory ?? work.mediaDirectory, archive: archive) }
                catch let error as CocoaError where [CocoaError.fileReadCorruptFile, .fileReadNoSuchFile, .fileReadNoPermission, .fileReadInvalidFileName, .fileReadUnknown].contains(error.code) {
                    report.unavailable += 1; continue
                }
                if prepared.unavailable { report.unavailable += 1; continue }
                guard prepared.created != nil else { continue }
                do {
                    work.overviewArchive = try prepared.archive.encoded()
                    try modelContext.save()
                    report.converted += 1
                } catch {
                    work.overviewArchive = previous; prepared.discard()
                    throw error
                }
            }
            offset += works.count
        }
    }
}
