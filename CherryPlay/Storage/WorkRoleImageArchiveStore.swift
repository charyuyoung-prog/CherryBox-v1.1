import Foundation
import SwiftData

/// 按原档案图片索引重建原选择，不按当前仍存在的图片重新挑选。
nonisolated enum WorkRoleImageArchiveStore {
    struct Prepared: Sendable {
        var archive: WorkMetadataArchive
        var created: [ArchivedWorkImage] = []
        var unavailable = 0
        var unavailablePaths: [String] = []
        var changed = false
        func discard() {
            for reference in created { if let url = try? reference.url() { try? FileManager.default.removeItem(at: url) } }
        }
    }
    static func prepare(owner: UUID, directory: String, archive: WorkMetadataArchive) throws -> Prepared {
        try Task.checkCancellation()
        var result = Prepared(archive: archive)
        // 只有记录过的路径参与旧选择；不枚举当前目录，避免缺图时采用另一张。
        let root = directory.isEmpty ? nil : try WorkFiles.url(for: directory)
        var base = WorkOverview()
        base.mediaFiles = archive.mediaFiles
        if let root {
            let indexed = try archive.legacyImageDirectory.map { try ArchiveAssets.paths(directory: $0) } ?? (archive.mediaFiles ?? [])
            let paths = indexed.filter {
                BackupManifest.safePath($0) && ["png", "jpg", "jpeg", "heic", "webp"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
            }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            base.artwork = paths.map { root.appendingPathComponent($0) }
            let coverPath = archive.imagePaths?["cover"] ?? archive.defaultCoverPath
                ?? paths.first(where: { ["cover", "folder", "封面"].contains(URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent.lowercased()) })
                ?? paths.first(where: { !$0.split(separator: "/").contains("_CherryPlayImages") })
            base.cover = coverPath.map { root.appendingPathComponent($0) }
        }
        let overview = archive.applying(to: base, mediaRoot: root)
        let roles = PickCatalog.build([PickSource(id: owner, overview: overview)])
        var candidates: [String: URL] = [:]
        for role in roles { if let selected = role.sources.first?.cover { candidates[role.id] = selected } }
        // 保留曾明确采用但暂时没有对应角色的记录，不因资料刷新或归并丢失图。
        if let root {
            for (key, path) in archive.imagePaths ?? [:] where key != "cover" && BackupManifest.safePath(path) {
                candidates[key] = root.appendingPathComponent(path)
            }
        }
        if root == nil {
            result.unavailable += (archive.imagePaths ?? [:]).keys.filter { $0 != "cover" && archive.roleImages?[$0] == nil }.count
        }
        var images = archive.roleImages ?? [:]
        var reused: [String: ArchivedWorkImage] = [:]
        if let cover = archive.coverImage, let url = try? cover.url() { reused[url.standardizedFileURL.path] = cover }
        do {
            for key in candidates.keys.sorted() where images[key] == nil {
                try Task.checkCancellation()
                let selected = candidates[key]!
                if let reference = reused[selected.standardizedFileURL.path] {
                    // 原来跟随作品封面的角色继续跟随已归档封面，不强制固定成自定义角色图。
                    if reference != archive.coverImage { images[key] = reference; result.changed = true }
                    continue
                }
                guard let root, selected.path.hasPrefix(root.path + "/") else { result.unavailable += 1; result.unavailablePaths.append(selected.lastPathComponent); continue }
                let path = String(selected.path.dropFirst(root.path.count + 1))
                guard BackupManifest.safePath(path) else { result.unavailable += 1; result.unavailablePaths.append(selected.lastPathComponent); continue }
                let source: URL
                if ArchiveAssets.contains(directory: directory, path: path) { source = try ArchiveAssets.target(directory: directory, path: path) }
                else {
                    let visible = try WorkFiles.sourceFileURL(for: path, in: root)
                    let old = try WorkFiles.sourceFileURL(for: path, in: WorkFiles.privateLibraryLocation().appendingPathComponent(directory))
                    source = FileManager.default.fileExists(atPath: visible.path) ? visible : old
                }
                do {
                    let reference = try ArchiveAssets.storeWorkImage(owner: owner, source: source)
                    result.created.append(reference); images[key] = reference
                    reused[selected.standardizedFileURL.path] = reference
                    result.changed = true
                } catch let error as CocoaError where [CocoaError.fileReadCorruptFile, .fileReadNoSuchFile, .fileReadNoPermission, .fileReadInvalidFileName, .fileReadUnknown].contains(error.code) {
                    // 固定缺失默认图的原选择，浏览时不得改用封面。
                    if result.archive.imagePaths?[key] == nil {
                        var paths = result.archive.imagePaths ?? [:]; paths[key] = path; result.archive.imagePaths = paths
                        result.changed = true
                    }
                    result.unavailable += 1
                    result.unavailablePaths.append(path)
                }
            }
            result.archive.roleImages = images.isEmpty ? nil : images
            return result
        } catch { result.discard(); throw error }
    }
}

@ModelActor actor WorkRoleImageArchiveMigration {
    struct Report: Sendable { var converted = 0; var unavailable = 0 }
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
                let previous = work.overviewArchive
                guard let archive = WorkMetadataArchive.read(previous) else { continue }
                let prepared: WorkRoleImageArchiveStore.Prepared
                do { prepared = try WorkRoleImageArchiveStore.prepare(owner: work.id, directory: archive.legacyImageDirectory ?? work.mediaDirectory, archive: archive) }
                catch let error as CocoaError where [CocoaError.fileReadCorruptFile, .fileReadNoSuchFile, .fileReadNoPermission, .fileReadInvalidFileName, .fileReadUnknown].contains(error.code) {
                    report.unavailable += 1; continue
                }
                report.unavailable += prepared.unavailable
                guard prepared.changed else { continue }
                do {
                    work.overviewArchive = try prepared.archive.encoded(); try modelContext.save()
                    report.converted += 1
                } catch { work.overviewArchive = previous; prepared.discard(); throw error }
            }
            offset += works.count
        }
    }
}
