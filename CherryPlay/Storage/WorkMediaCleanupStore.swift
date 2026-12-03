import Foundation
import SwiftData

nonisolated struct WorkMediaCleanupPlan: Sendable {
    let workID: UUID
    let directory: String
    let expectedArchive: Data?
    let archive: Data
    let photoPaths: Set<String>
    let files: [WorkMediaUsage.File]
    let retained: Set<String>
    var selectedPaths: Set<String>? = nil
    var removable: [WorkMediaUsage.File] { files.filter { !retained.contains($0.path) } }
    var removed: [WorkMediaUsage.File] {
        removable.filter { selectedPaths?.contains($0.path) ?? true }
    }
    var bytes: Int64 { removed.reduce(0) { $0 + $1.bytes } }

    func selecting(_ paths: Set<String>) throws -> Self {
        guard !paths.isEmpty, paths.isSubset(of: Set(removable.map(\.path))) else { throw WorkMediaCleanupError.changed }
        var copy = self
        copy.selectedPaths = paths
        return copy
    }
}

nonisolated struct WorkMediaCleanupResult: Sendable {
    var count = 0
    var bytes: Int64 = 0
    var message: String?
}

/// 只清理核对过的作品副本；先保存文字档案，音轨与用户关系始终不删除。
@MainActor enum WorkMediaCleanupStore {
    static func prepare(for work: Work, in context: ModelContext, allowsAllFiles: Bool = false) async throws -> WorkMediaCleanupPlan {
        guard !work.isDeleted, BackupManifest.mediaPath(work.mediaDirectory) else {
            throw WorkMediaCleanupError.changed
        }
        guard work.trackRecordsVersion > 0 else { throw WorkMediaCleanupError.unindexed }
        let id = work.id, directory = work.mediaDirectory, previous = work.overviewArchive
        let photos = try photoPaths(for: id, in: context)
        let cv = work.customCV, aliases = work.customCVAliases
        let worker = Task.detached(priority: .utility) {
            let root = try WorkFiles.url(for: directory)
            let usage = try WorkMediaUsage.scan(root: root)
            guard !usage.directoryMissing, usage.skippedLinks == 0 else { throw WorkMediaCleanupError.links }
            let overview = try WorkPresentation.liveOverview(relativePath: directory, archivedData: previous)
            let roles = PickCatalog.build([PickSource(id: id, overview: overview, customCV: cv, customCVAliases: aliases)])
            let rootPath = try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
            guard let rootPath else { throw WorkMediaCleanupError.changed }
            var protected = photos.union(overview.imagePaths.values)
            for url in [overview.cover].compactMap({ $0 }) + roles.compactMap(\.cover) {
                let path = try url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
                guard let path else { throw WorkMediaCleanupError.changed }
                if ArchiveAssets.isPrivateImage(url) { continue }
                guard path.hasPrefix(rootPath + "/") else { throw WorkMediaCleanupError.changed }
                protected.insert(String(path.dropFirst(rootPath.count + 1)))
            }
            for file in usage.files {
                let url = URL(fileURLWithPath: file.path)
                if WorkPresentation.isMetadataDocument(url)
                    || (file.kind == .images && url.deletingPathExtension().lastPathComponent.lowercased().hasPrefix("character_")) {
                    protected.insert(file.path)
                }
            }
            // 异常或失效的自定义头像引用不猜路径；缺图时先修复再清理。
            guard allowsAllFiles || photos.allSatisfy({ Set(usage.files.map(\.path)).contains($0) || ArchiveAssets.contains(directory: directory, path: $0) }) else { throw WorkMediaCleanupError.missingPhoto }
            var archive = WorkMetadataArchive(overview)
            archive.isUserUpdate = WorkMetadataArchive.read(previous)?.isUserUpdate
            return WorkMediaCleanupPlan(workID: id, directory: directory, expectedArchive: previous,
                archive: try archive.encoded(), photoPaths: photos, files: usage.files, retained: allowsAllFiles ? [] : protected)
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    static func clean(_ plan: WorkMediaCleanupPlan, for work: Work, in context: ModelContext,
                      beforeRemoval: () throws -> Void) async throws -> WorkMediaCleanupResult {
        guard !work.isDeleted, work.id == plan.workID, work.mediaDirectory == plan.directory,
              work.overviewArchive == plan.expectedArchive,
              !plan.removed.isEmpty,
              try photoPaths(for: work.id, in: context) == plan.photoPaths else { throw WorkMediaCleanupError.changed }
        // 先持久保存基础资料；失败时尚未删除任何文件。
        let previous = work.overviewArchive
        work.overviewArchive = plan.archive
        do { try context.save() }
        catch { work.overviewArchive = previous; throw error }
        try beforeRemoval()
        let worker = Task.detached(priority: .utility) {
            var result = try removeFiles(plan)
            do {
                let usage = try WorkMediaUsage.read(relativePath: plan.directory)
                guard usage.skippedLinks == 0 else { throw WorkMediaCleanupError.links }
                return (result, usage.files)
            } catch {
                // 删除已发生，保留成功结果；至少移除本轮已确认删除的路径。
                let removed = Set(plan.removed.prefix(result.count).map(\.path))
                result.message = (result.message.map { $0 + "\n" } ?? "") + "未能重新读取剩余文件，请到更新库存核对。\n\(error.localizedDescription)"
                return (result, plan.files.filter { !removed.contains($0.path) })
            }
        }
        // 开始清理后等待结果，不因关闭页面丢失部分成功的结果。
        let (removedResult, remaining) = try await worker.value
        var result = removedResult
        let oldState = (work.fileCount, work.audioCount, work.overviewArchive)
        do {
            guard var archive = WorkMetadataArchive.read(plan.archive) else { throw WorkMediaCleanupError.changed }
            archive.updateMediaIndex(files: remaining.map(\.path))
            work.overviewArchive = try archive.encoded()
            work.fileCount = remaining.count
            work.audioCount = remaining.filter { $0.isPlayableTrack && !$0.path.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "__MACOSX" || $0 == "_CherryPlayImages" } }.count
            try context.save()
        }
        catch {
            (work.fileCount, work.audioCount, work.overviewArchive) = oldState
            result.message = (result.message.map { $0 + "\n" } ?? "") + "文件已清理，但未能保存媒体状态。档案和进度已保留，请到更新库存核对。"
        }
        if result.count > 0 { MediaContentChanges.shared.publish(work, kinds: .all) }
        return result
    }

    nonisolated static func removeFiles(_ plan: WorkMediaCleanupPlan) throws -> WorkMediaCleanupResult {
        if let selected = plan.selectedPaths {
            guard !selected.isEmpty, selected.isSubset(of: Set(plan.removable.map(\.path))) else { throw WorkMediaCleanupError.changed }
        }
        let root = try WorkFiles.url(for: plan.directory)
        let usage = try WorkMediaUsage.scan(root: root)
        guard !usage.directoryMissing, usage.skippedLinks == 0, usage.files == plan.files else { throw WorkMediaCleanupError.changed }
        guard let rootPath = try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath else { throw WorkMediaCleanupError.changed }
        var result = WorkMediaCleanupResult()
        for file in plan.removed {
            do {
                guard BackupManifest.safePath(file.path) else { throw WorkMediaCleanupError.changed }
                let url = root.appendingPathComponent(file.path)
                let values = try url.resourceValues(forKeys: [.canonicalPathKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      values.canonicalPath == rootPath + "/" + file.path,
                      values.fileSize.map(Int64.init) == file.bytes, values.contentModificationDate == file.modified else {
                    throw WorkMediaCleanupError.changed
                }
                try FileManager.default.removeItem(at: url)
                result.count += 1; result.bytes += file.bytes
            } catch {
                result.message = "清理未全部完成，已清理 \(result.count) 个文件。其余文件保留，请重新检查。\n\(error.localizedDescription)"
                break
            }
        }
        return result
    }

    private static func photoPaths(for id: UUID, in context: ModelContext) throws -> Set<String> {
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        return Set(profiles.compactMap { PickPhoto.read($0.customPhoto) }.filter { $0.workID == id }.map(\.path))
    }
}

nonisolated enum WorkMediaCleanupError: LocalizedError {
    case changed, links, missingPhoto, unindexed
    var errorDescription: String? {
        switch self {
        case .changed: "文件或作品资料已变化，请重新检查清理清单。"
        case .unindexed: "作品音轨清单尚未建立，请先通过「设定 → 更新库存」核对文件，再重新检查。"
        case .links: "媒体目录缺失或包含符号链接，请先检查文件，暂不能清理。"
        case .missingPhoto: "有手动头像引用的图片缺失，请先修复头像后再清理。"
        }
    }
}
