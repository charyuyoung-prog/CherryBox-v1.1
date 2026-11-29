import Foundation

/// 文件路径相对于可见资料库；数据库与迁移日志单独留在私人目录。
nonisolated enum WorkFiles {
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    static let audioExtensions: Set<String> = ["wav", "mp3", "m4a", "aac", "aiff", "aif", "flac", "caf"]

    static let playableExtensions = audioExtensions.union(videoExtensions)

    static func privateLibraryLocation() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CherryPlay", isDirectory: true)
    }
    static func visibleLibraryLocation() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("资料库", isDirectory: true)
    }
    static func privateLibraryURL() throws -> URL {
        let manager = FileManager.default
        let support = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                      appropriateFor: nil, create: true)
        var root = support.appendingPathComponent("CherryPlay", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        return try canonicalDirectory(root)
    }

    static func libraryURL() throws -> URL {
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        // 由启动迁移创建，不在播放／视图读取时重建被移走的资料库。
        return documents.appendingPathComponent("资料库", isDirectory: true).standardizedFileURL
    }

    static func prepareVisibleLibrary() throws {
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        let privateRoot = try privateLibraryURL()
        try ArchiveAssets.bootstrap(privateRoot: privateRoot, visibleRoot: visibleLibraryLocation())
        try VisibleLibraryMigration.prepare(privateRoot: privateRoot,
            visibleRoot: documents.appendingPathComponent("资料库", isDirectory: true))
    }

    static func url(for relativePath: String) throws -> URL {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/"),
              !relativePath.split(separator: "/").contains("..") else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        guard BackupManifest.safePath(relativePath) else { throw CocoaError(.fileReadInvalidFileName) }
        if let (id, child) = try ScanFolderStore.split(relativePath) {
            let root = ScanFolderStore.shared.location(id)
            return child.isEmpty ? root : root.appendingPathComponent(child, isDirectory: true)
        }
        return try libraryURL().appendingPathComponent(relativePath, isDirectory: true)
    }

    /// 档案逻辑路径不随源文件改名；空对应明确保持缺失，不能回退读取同名文件。
    static func audioFileURL(path: String, id: UUID, mappings: [String: String], in root: URL) throws -> URL {
        if let source = mappings[path] {
            if source.isEmpty { return privateLibraryLocation().appendingPathComponent("UnavailableTracks/" + id.uuidString) }
            guard BackupManifest.safePath(source) else { throw CocoaError(.fileReadInvalidFileName) }
            return try mediaFileURL(for: source, in: root)
        }
        return try mediaFileURL(for: path, in: root)
    }

    /// 用户明确扫描时验证来源权限和目录边界；浏览路径仍只查内存。
    static func scanURL(for directory: String) throws -> URL {
        guard BackupManifest.safePath(directory) else { throw CocoaError(.fileReadInvalidFileName) }
        if let (id, path) = try ScanFolderStore.split(directory) {
            let root = try ScanFolderStore.shared.requireLocation(.init(id: id, name: ""))
            return path.isEmpty ? root : try PendingWorkMove.sourceURL(path, inbox: root)
        }
        return try PendingWorkMove.sourceURL(directory, inbox: libraryURL().resolvingSymlinksInPath())
    }

    /// URL 的 symlink 解析可能仍保留 /var 别名；枚举和截取路径必须使用同一规范根目录。
    static func canonicalDirectory(_ directory: URL) throws -> URL {
        let values = try directory.resourceValues(forKeys: [.canonicalPathKey, .isDirectoryKey])
        guard values.isDirectory == true, let path = values.canonicalPath else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// 只读兼容旧扫描的 /var 与 /private/var 长度差错误，不改音轨身份或持久路径。
    /// 仅在原路径不存在、UUID 根目录及已知别名前缀完全对应、候选为根内普通文件时回退。
    static func mediaFileURL(for relativePath: String, in root: URL) throws -> URL {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/"),
              !relativePath.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        if let archived = ArchiveAssets.image(for: relativePath, in: root) { return archived }
        return try sourceFileURL(for: relativePath, in: root)
    }

    static func sourceFileURL(for relativePath: String, in root: URL) throws -> URL {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/"),
              !relativePath.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let original = root.appendingPathComponent(relativePath)
        guard !FileManager.default.fileExists(atPath: original.path),
              UUID(uuidString: root.lastPathComponent) != nil,
              root.path.hasPrefix("/private/var/") || root.path.hasPrefix("/private/tmp/") else { return original }
        // 历史代码按别名根长度截取规范文件路径，会多留下 UUID 尾部及分隔符。
        let aliasDifference = "/private".count
        let prefix = String(root.path.suffix(aliasDifference - 1)) + "/"
        guard relativePath.hasPrefix(prefix) else { return original }
        let corrected = String(relativePath.dropFirst(prefix.count))
        guard !corrected.isEmpty else { return original }
        let candidate = root.appendingPathComponent(corrected)
        guard let values = try? candidate.resourceValues(forKeys: [.canonicalPathKey, .isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let canonical = values.canonicalPath, canonical.hasPrefix(root.path + "/") else { return original }
        return URL(fileURLWithPath: canonical)
    }

    static func children(of directory: URL) throws -> [LocalFile] {
        try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles])
            .map { url in
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                return LocalFile(url: url, isDirectory: values.isDirectory == true, size: values.fileSize ?? 0)
            }
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
            }
    }
}

nonisolated struct LocalFile: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let isDirectory: Bool
    let size: Int
    var icon: String {
        if isDirectory { return "folder.fill" }
        if WorkFiles.playableExtensions.contains(url.pathExtension.lowercased()) { return "waveform" }
        switch url.pathExtension.lowercased() {
        case "srt", "vtt", "lrc": return "captions.bubble"
        case "jpg", "jpeg", "png", "webp": return "photo"
        default: return "doc.text"
        }
    }
}
