import Foundation
import ImageIO

/// 档案的原始图片，和数据库同属私人持久资料，不是可清理缓存。
/// 新封面按作品身份独立保存；Media镜像暂保留为过渡兼容，其他入口后续逐步收敛。
nonisolated enum ArchiveAssets {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "avif"]
    private struct Index: Codable {
        var paths: [String] = []
        var covers: [String: String] = [:]
    }
    /// 明确采用一张封面时保存；不枚举其他图片，不改源文件，不在绘制或只读扫描调用。
    static func storeWorkImage(owner: UUID, source: URL) throws -> ArchivedWorkImage {
        try Task.checkCancellation()
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(image) > 0,
              CGImageSourceCreateThumbnailAtIndex(image, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 32, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let reference = ArchivedWorkImage(owner: owner, filename: UUID().uuidString + "." + source.pathExtension.lowercased())
        let destination = try reference.url()
        do {
            try copy(source, to: destination)
            try Task.checkCancellation()
            return reference
        } catch {
            // 只撤销这次新建的副本，不清理旧档案或源文件。
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
    static func portrait(_ filename: String) throws -> URL {
        guard filename == URL(fileURLWithPath: filename).lastPathComponent,
              UUID(uuidString: URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent) != nil,
              imageExtensions.contains(URL(fileURLWithPath: filename).pathExtension.lowercased()) else { throw CocoaError(.fileReadInvalidFileName) }
        return root().appendingPathComponent("ProfileImages/" + filename)
    }
    static func storePortrait(source: URL) throws -> String {
        try Task.checkCancellation()
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(image) > 0,
              CGImageSourceCreateThumbnailAtIndex(image, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 32, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let name = UUID().uuidString + "." + source.pathExtension.lowercased()
        let destination = try portrait(name)
        do {
            try copy(source, to: destination)
            try Task.checkCancellation()
            return name
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
    static func root() -> URL { WorkFiles.privateLibraryLocation().appendingPathComponent("ArchiveAssets", isDirectory: true) }
    private static func components(_ directory: String) throws -> (String, String) {
        let parts = directory.split(separator: "/").map(String.init)
        guard safe(directory), parts.count >= 2, parts[0] == "Media", UUID(uuidString: parts[1]) != nil else { throw CocoaError(.fileReadInvalidFileName) }
        return (parts[1], parts.dropFirst(2).joined(separator: "/"))
    }
    private static func safe(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }
    static func target(directory: String, path: String) throws -> URL {
        _ = try components(directory)
        guard safe(path), imageExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased()) else { throw CocoaError(.fileReadInvalidFileName) }
        return root().appendingPathComponent(directory).appendingPathComponent(path)
    }
    static func greeting(_ filename: String) throws -> URL {
        guard filename == URL(fileURLWithPath: filename).lastPathComponent, UUID(uuidString: URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent) != nil else { throw CocoaError(.fileReadInvalidFileName) }
        return root().appendingPathComponent("GreetingImages/" + filename)
    }
    static func indexFile(directory: String) throws -> URL { indexURL(try components(directory).0) }
    static func capture(mediaRoot: URL) throws {
        let base = WorkFiles.visibleLibraryLocation().standardizedFileURL.path + "/"
        let path = mediaRoot.standardizedFileURL.path
        guard path.hasPrefix(base) else { throw CocoaError(.fileReadInvalidFileName) }
        try capture(directory: String(path.dropFirst(base.count)), source: mediaRoot)
    }
    private static func indexURL(_ id: String) -> URL { root().appendingPathComponent("Indexes/" + id + ".json") }
    private static func readIndex(_ id: String) throws -> Index {
        let file = indexURL(id)
        guard FileManager.default.fileExists(atPath: file.path) else { return Index() }
        let value = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard value.isRegularFile == true, value.isSymbolicLink != true, (value.fileSize ?? Int.max) < 4 * 1024 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: file))
        guard index.paths.allSatisfy(safe), index.covers.values.allSatisfy({ $0.isEmpty || safe($0) }) else { throw CocoaError(.fileReadCorruptFile) }
        return index
    }
    /// 只在后台准备页面时读取小索引；缓存命中不调用，不扫描媒体目录。
    static func paths(directory: String) throws -> [String] {
        guard let (id, nested) = try? components(directory) else { return [] }
        let prefix = nested.isEmpty ? "" : nested + "/"
        return try readIndex(id).paths.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }
    static func cover(directory: String) throws -> String? {
        guard let (id, nested) = try? components(directory) else { return nil }
        guard let path = try readIndex(id).covers[nested], !path.isEmpty else { return nil }
        let prefix = nested.isEmpty ? "" : nested + "/"
        guard path.hasPrefix(prefix) else { throw CocoaError(.fileReadCorruptFile) }
        return String(path.dropFirst(prefix.count))
    }
    static func contains(directory: String, path: String) -> Bool {
        guard let url = try? target(directory: directory, path: path),
              let value = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return value.isRegularFile == true && value.isSymbolicLink != true
    }
    static func legacyImage(directory: String?, path: String) -> URL? {
        guard let directory, contains(directory: directory, path: path) else { return nil }
        return try? target(directory: directory, path: path)
    }
    /// 路径解析只定位已有档案图，不触发复制或枚举。音频／字幕始终走源文件。
    static func image(for path: String, in mediaRoot: URL) -> URL? {
        let base = WorkFiles.visibleLibraryLocation().standardizedFileURL.path + "/"
        let media = mediaRoot.standardizedFileURL.path
        guard media.hasPrefix(base) else { return nil }
        let directory = String(media.dropFirst(base.count))
        guard contains(directory: directory, path: path) else { return nil }
        return try? target(directory: directory, path: path)
    }
    static func isPrivateImage(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(root().standardizedFileURL.path + "/Media/")
            || url.standardizedFileURL.path.hasPrefix(root().standardizedFileURL.path + "/Works/")
    }
    private static func copy(_ source: URL, to destination: URL) throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: destination.path) else { return }
        let value = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard value.isRegularFile == true, value.isSymbolicLink != true, let size = value.fileSize, size > 0, size <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".archiving-" + UUID().uuidString)
        defer { try? manager.removeItem(at: temporary) }
        try manager.copyItem(at: source, to: temporary)
        guard try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else { throw CocoaError(.fileReadCorruptFile) }
        try manager.moveItem(at: temporary, to: destination)
    }
    /// 仅导入、明确更新或一次性兼容迁移时调用。已有档案图不可被外部同名替换覆盖。
    static func capture(directory: String, source: URL? = nil) throws {
        let (id, nested) = try components(directory)
        let source = try source ?? WorkFiles.url(for: directory)
        let usage = try WorkMediaUsage.scan(root: source)
        guard usage.skippedLinks == 0 else { throw CocoaError(.fileReadInvalidFileName) }
        if usage.directoryMissing { return }
        let prefix = nested.isEmpty ? "" : nested + "/"
        var index = try readIndex(id)
        var paths = Set(index.paths)
        for file in usage.files where imageExtensions.contains(URL(fileURLWithPath: file.path).pathExtension.lowercased()) {
            try Task.checkCancellation()
            let destination = try target(directory: directory, path: file.path)
            try copy(source.appendingPathComponent(file.path), to: destination)
            paths.insert(prefix + file.path)
        }
        index.paths = paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // 冻结每一可能作品根目录的默认封面，不随源图片删减／新增而换成其他图。
        var folders = Set([nested])
        for path in index.paths {
            var parent = (path as NSString).deletingLastPathComponent
            while true {
                folders.insert(parent)
                if parent.isEmpty { break }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        for folder in folders where index.covers[folder] == nil {
            let start = folder.isEmpty ? "" : folder + "/"
            let candidates = index.paths.filter { $0.hasPrefix(start) && !$0.split(separator: "/").contains("_CherryPlayImages") }
            index.covers[folder] = candidates.first { ["cover", "folder", "封面"].contains(URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent.lowercased()) } ?? candidates.first ?? ""
        }
        let file = indexURL(id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(index).write(to: file, options: .atomic)
    }
    /// 只兼容偏好中实际采用的问候图；作品封面由WorkCoverArchiveMigration按档案选择处理。
    /// 不再扫Media复制整部图库，未采用的大图／坏图不应阻止打开资料库。
    static func bootstrap(privateRoot: URL, visibleRoot: URL) throws {
        let marker = root().appendingPathComponent(".initial-greeting-capture-v2")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        try FileManager.default.createDirectory(at: root(), withIntermediateDirectories: true)
        let strings = [HomeGreetingPreferences.key: UserDefaults.standard.string(forKey: HomeGreetingPreferences.key) ?? "",
            HomeGreetingPreferences.landscapeKey: UserDefaults.standard.string(forKey: HomeGreetingPreferences.landscapeKey) ?? ""]
        let selected = Set(HomeGreetingPreferences.allEntries(in: strings).compactMap { $0.image?.filename })
        for name in selected {
            let target = try greeting(name)
            for library in [privateRoot, visibleRoot] {
                let source = library.appendingPathComponent("GreetingImages/" + name)
                if FileManager.default.fileExists(atPath: source.path) { try copy(source, to: target); break }
            }
        }
        try Data("2".utf8).write(to: marker, options: .atomic)
    }
}
