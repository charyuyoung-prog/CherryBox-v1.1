import Foundation
import SwiftData

/// 手动清理私人档案中已失去引用的图片。旧版媒体镜像和源文件夹不参与枚举。
nonisolated enum ArchiveImageCleanup {
    struct Report {
        var removed = 0
        var bytes: Int64 = 0
        var failed = 0

        var message: String {
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            let result = removed == 0 ? "没有可清理的图片副本。" : "已清理 \(removed) 张图片副本，释放 \(size)。"
            return failed == 0 ? result : "已清理 \(removed) 张，释放 \(size)。另有 \(failed) 张清理失败，可重试。"
        }
    }

    @MainActor static func run(in context: ModelContext) async throws -> Report {
        let root = ArchiveAssets.root()
        let support = root.deletingLastPathComponent().deletingLastPathComponent()
        let startedAt = Date()
        let candidates = try await Task.detached(priority: .utility) {
            let archive = try BackupArchive.safeURL("CherryPlay/ArchiveAssets", in: support)
            return try candidatePaths(in: archive)
        }.value
        guard !candidates.isEmpty else { return Report() }
        try Task.checkCancellation()
        // 磁盘枚举之后取最新引用。引用核对到删除期间不挂起，避免和界面保存交错。
        let works = try context.fetch(FetchDescriptor<Work>())
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        let keep = try referencedNames(works: works.map { ($0.overviewArchive, $0.documentOrganization) },
                                       profiles: profiles.map { ($0.customPhoto, $0.archivedEntryData) })
        let archive = try BackupArchive.safeURL("CherryPlay/ArchiveAssets", in: support)
        return remove(candidates, in: archive, keeping: keep, startedAt: startedAt)
    }

    static func referencedNames(works: [(Data?, Data?)], profiles: [(Data?, Data?)]) throws -> Set<String> {
        let decoder = JSONDecoder()
        var names = Set<String>()
        func keep(_ path: String) {
            names.insert(BackupManifest.canonical((path as NSString).lastPathComponent))
        }
        for (metadata, organization) in works {
            if let metadata {
                let archive = try decoder.decode(WorkMetadataArchive.self, from: metadata)
                if let cover = archive.coverImage { keep(cover.filename) }
                for image in (archive.roleImages ?? [:]).values { keep(image.filename) }
                for image in (archive.documentImages ?? [:]).values { keep(image.filename) }
                // 旧记录还可用逻辑路径指向档案图。按文件名保守匹配，涵盖路径别名。
                if let path = archive.defaultCoverPath { keep(path) }
                for path in (archive.imagePaths ?? [:]).values { keep(path) }
                for path in archive.mediaFiles ?? [] where imageName((path as NSString).lastPathComponent) { keep(path) }
                for (_, path) in archive.dlsiteDescription?.imageReferences ?? [] {
                    if let path { keep(path) }
                }
            }
            if let organization {
                let documents = try decoder.decode(WorkDocumentOrganization.self, from: organization)
                for path in documents.order + documents.excluded { keep(path) }
            }
        }
        for (photo, entry) in profiles {
            if let photo {
                let image = try decoder.decode(PickPhoto.self, from: photo)
                keep(image.assetFilename ?? image.path)
            }
            if let entry, let image = try decoder.decode(DetachedPickArchive.self, from: entry).coverAsset {
                keep(image)
            }
        }
        return names
    }

    static func candidatePaths(in root: URL) throws -> [String] {
        guard try directory(root) else { return [] }
        let works = try children(of: "Works", in: root)
        var folders = ["ProfileImages"]
        for owner in works where UUID(uuidString: owner.lastPathComponent) != nil {
            folders.append("Works/\(owner.lastPathComponent)/Images")
        }
        return try folders.flatMap { folder in
            try children(of: folder, in: root).compactMap { file in
                let name = file.lastPathComponent
                guard imageName(name) else { return nil }
                let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                guard values.isSymbolicLink != true, values.isRegularFile == true else { return nil }
                return folder + "/" + name
            }
        }
    }

    static func remove(_ candidates: [String], in root: URL, keeping names: Set<String>, startedAt: Date) -> Report {
        var report = Report()
        for path in candidates {
            let parts = path.split(separator: "/")
            guard let name = parts.last.map(String.init), imageName(name),
                  (parts.count == 2 && parts[0] == "ProfileImages") ||
                    (parts.count == 4 && parts[0] == "Works" && UUID(uuidString: String(parts[1])) != nil && parts[2] == "Images"),
                  !names.contains(BackupManifest.canonical(name)) else { continue }
            do {
                guard try directory(root) else { break }
                // 每次删除前验证所有路径组件，防止指向源文件夹的链接被跟随。
                let file = try BackupArchive.safeURL(path, in: root)
                let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey,
                                                                       .creationDateKey, .attributeModificationDateKey])
                guard values.isSymbolicLink != true, values.isRegularFile == true,
                      let created = values.creationDate, let changed = values.attributeModificationDate,
                      created < startedAt, changed < startedAt else { continue }
                try FileManager.default.removeItem(at: file)
                report.removed += 1
                report.bytes += Int64(values.fileSize ?? 0)
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch BackupError.unsafePath {
                continue
            } catch {
                report.failed += 1
            }
        }
        return report
    }

    private static func imageName(_ name: String) -> Bool {
        let file = name as NSString
        return UUID(uuidString: file.deletingPathExtension) != nil && ArchiveAssets.imageExtensions.contains(file.pathExtension.lowercased())
    }

    private static func directory(_ url: URL) throws -> Bool {
        do {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values.isDirectory == true && values.isSymbolicLink != true
        } catch CocoaError.fileReadNoSuchFile { return false }
    }

    private static func children(of path: String, in root: URL) throws -> [URL] {
        // safeURL拒绝软链接。跳过形状与普通档案目录不符的分支。
        do {
            let folder = try BackupArchive.safeURL(path, in: root)
            guard try directory(folder) else { return [] }
            return try FileManager.default.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey], options: [.skipsHiddenFiles])
        } catch BackupError.unsafePath { return [] }
    }
}
