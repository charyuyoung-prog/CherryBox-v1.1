import Foundation

/// 只读取作品目录的文件大小，不打开媒体内容、不改动数据库或文件。
nonisolated struct WorkMediaUsage: Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case audio, video, images, text, other
        var id: String { rawValue }
        var title: String {
            switch self {
            case .audio: "音频"
            case .video: "视频"
            case .images: "图片"
            case .text: "文字与字幕"
            case .other: "其他文件"
            }
        }
        var symbol: String {
            switch self {
            case .audio: "waveform"
            case .video: "film"
            case .images: "photo"
            case .text: "doc.text"
            case .other: "doc"
            }
        }
    }
    struct File: Identifiable, Equatable, Sendable {
        var id: String { path }
        let path: String
        let kind: Kind
        let bytes: Int64
        let modified: Date?
        var isPlayableTrack: Bool {
            WorkFiles.playableExtensions.contains((path as NSString).pathExtension.lowercased())
        }
    }
    var files: [File] = []
    var directoryMissing = false
    var skippedLinks = 0
    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    func files(of kind: Kind) -> [File] { files.filter { $0.kind == kind } }
    static func sizeLabel(_ bytes: Int64) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func read(relativePath: String) throws -> Self {
        guard !relativePath.isEmpty else { return Self(directoryMissing: true) }
        return try scan(root: WorkFiles.url(for: relativePath))
    }

    static func scan(root: URL) throws -> Self {
        try Task.checkCancellation()
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let rootValues: URLResourceValues
        do { rootValues = try root.resourceValues(forKeys: keys.union([.canonicalPathKey])) }
        catch CocoaError.fileReadNoSuchFile { return Self(directoryMissing: true) }
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        guard let canonicalPath = rootValues.canonicalPath else { throw CocoaError(.fileReadUnknown) }
        let root = URL(fileURLWithPath: canonicalPath, isDirectory: true)
        var readError: Error?
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                  options: [], errorHandler: { _, error in
            readError = error
            return false
        }) else { throw CocoaError(.fileReadUnknown) }
        var result = Self()
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true {
                if values.isDirectory == true { enumerator.skipDescendants() }
                result.skippedLinks += 1
                continue
            }
            guard values.isRegularFile == true else { continue }
            guard url.path.hasPrefix(root.path + "/") else { throw CocoaError(.fileReadInvalidFileName) }
            guard let size = values.fileSize, size >= 0 else { throw CocoaError(.fileReadUnknown) }
            let path = String(url.path.dropFirst(root.path.count + 1))
            result.files.append(File(path: path, kind: kind(for: url.pathExtension.lowercased()), bytes: Int64(size), modified: values.contentModificationDate))
        }
        if let readError { throw readError }
        result.files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return result
    }

    private static func kind(for ext: String) -> Kind {
        if WorkFiles.audioExtensions.contains(ext) { return .audio }
        if ["mp4", "mov", "m4v", "mkv", "webm", "avi"].contains(ext) { return .video }
        if ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp", "tif", "tiff", "avif"].contains(ext) { return .images }
        if ["md", "txt", "srt", "vtt", "ass", "ssa", "lrc", "json"].contains(ext) { return .text }
        return .other
    }
}
