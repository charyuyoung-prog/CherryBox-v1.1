import Foundation
import CryptoKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// 仅保存可重建缩略图；所有磁盘方法由图片解码串行队列调用。
nonisolated enum ArtworkDiskCache {
    private final class Epoch: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 0
        func read() -> UInt64 { lock.lock(); defer { lock.unlock() }; return value }
        func advance() { lock.lock(); defer { lock.unlock() }; value &+= 1 }
    }
    private static let epoch = Epoch()
    static var version: UInt64 { epoch.read() }
    static func invalidate() { epoch.advance() }
    private struct Entry: Codable {
        let source: String
        let key: String
    }
    private static func root() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CherryPlayDerived/Artwork-v1", isDirectory: true)
    }
    private static func key(_ request: ArtworkThumbnailRequest) -> String {
        // 不含仅本次运行有效的序号；实际文件版本／尺寸／裁剪改变即产生不同键。
        let input = "1|\(request.url.path)|\(request.maximumPixels)|\(request.modifiedAt.timeIntervalSinceReferenceDate.bitPattern)|\(request.createdAt.timeIntervalSinceReferenceDate.bitPattern)|\(request.fileSize)|\(request.fileNumber)|\(request.crop?.cacheKey ?? "original")"
        return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func read(_ request: ArtworkThumbnailRequest, version: UInt64) -> DecodedArtworkThumbnail? {
        guard version == self.version, request.isCurrent, let root = root() else { return nil }
        let file = root.appendingPathComponent(key(request) + ".png")
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              version == self.version, request.isCurrent else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return DecodedArtworkThumbnail(image)
    }
    static func write(_ image: DecodedArtworkThumbnail, request: ArtworkThumbnailRequest, version: UInt64) {
        guard version == self.version, request.isCurrent, var root = root() else { return }
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            let name = key(request)
            let file = root.appendingPathComponent(name + ".png")
            let temporary = root.appendingPathComponent(".writing-" + UUID().uuidString)
            defer { try? manager.removeItem(at: temporary) }
            guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(destination, image.image, nil)
            guard CGImageDestinationFinalize(destination), version == self.version else { return }
            let data = try JSONEncoder().encode(Entry(source: request.url.path, key: name))
            try data.write(to: root.appendingPathComponent(name + ".json"), options: .atomic)
            if manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
            try manager.moveItem(at: temporary, to: file)
            prune(root)
        } catch { /* 缓存不可写不影响显示原图。 */ }
    }
    static func removeAll() {
        guard let root = root() else { return }
        try? FileManager.default.removeItem(at: root)
    }
    static func remove(in sourceRoot: URL) {
        guard let root = root(), let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        let prefix = sourceRoot.standardizedFileURL.path + "/"
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let entry = try? JSONDecoder().decode(Entry.self, from: data),
                  entry.key == file.deletingPathExtension().lastPathComponent, entry.source.hasPrefix(prefix) else { continue }
            try? FileManager.default.removeItem(at: root.appendingPathComponent(entry.key + ".png"))
            try? FileManager.default.removeItem(at: file)
        }
    }
    private static func prune(_ root: URL) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else { return }
        let images = files.filter { $0.pathExtension == "png" }.compactMap { file -> (URL, Int, Date)? in
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var bytes = images.reduce(0) { $0 + $1.1 }; var count = images.count
        for (file, size, _) in images where bytes > 256 * 1024 * 1024 || count > 512 {
            try? manager.removeItem(at: file)
            try? manager.removeItem(at: file.deletingPathExtension().appendingPathExtension("json"))
            bytes -= size; count -= 1
        }
    }
}
