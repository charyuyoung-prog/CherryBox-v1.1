import Foundation
import SwiftData
import UIKit
import ImageIO

/// 已采用头像保存独立档案图引用及原裁剪参数；workID与path保留为来源线索。
nonisolated struct PickPhoto: Codable, Equatable, Sendable {
    var workID: UUID
    var path: String
    var turns = 0
    var zoom = 1.0
    var horizontal = 0.5
    var vertical = 0.5
    var adjustment: ArtworkAdjustment? = nil
    var assetFilename: String? = nil

    var valid: Bool {
        guard adjustment?.valid != false, assetFilename.map({ (try? ArchiveAssets.portrait($0)) != nil }) ?? true else { return false }
        return BackupManifest.safePath(path) && ["png", "jpg", "jpeg", "heic", "webp"].contains(URL(fileURLWithPath: path).pathExtension.lowercased())
        && (0...3).contains(turns) && zoom.isFinite && (1...4).contains(zoom)
        && horizontal.isFinite && (0...1).contains(horizontal)
        && vertical.isFinite && (0...1).contains(vertical)
    }
    static func read(_ data: Data?) -> Self? {
        guard let data, let photo = try? JSONDecoder().decode(Self.self, from: data), photo.valid else { return nil }
        return photo
    }
    /// 默认来源和候选图片可能经不同目录别名／链接到达同一原图。
    static func sameFile(_ first: URL?, _ second: URL?) -> Bool {
        guard let first, let second else { return false }
        return first.standardizedFileURL.resolvingSymlinksInPath().path == second.standardizedFileURL.resolvingSymlinksInPath().path
    }
    func url(directory: String) throws -> URL {
        if let assetFilename, valid { return try ArchiveAssets.portrait(assetFilename) }
        guard valid, !directory.isEmpty else { throw PickProfileError.invalidPortrait }
        let root = try WorkFiles.url(for: directory).resolvingSymlinksInPath()
        let file = try WorkFiles.mediaFileURL(for: path, in: root).resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/") || ArchiveAssets.isPrivateImage(file) else { throw PickProfileError.invalidPortrait }
        return file
    }
    @MainActor func url(in context: ModelContext?) -> URL? {
        if let assetFilename, valid { return try? ArchiveAssets.portrait(assetFilename) }
        let id = workID
        guard let context, let work = try? context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })).first else { return nil }
        let saved = WorkMetadataArchive.read(work.overviewArchive)?.legacyImageDirectory
        if valid, let url = ArchiveAssets.legacyImage(directory: saved, path: path) { return url }
        return try? url(directory: work.mediaDirectory)
    }

    nonisolated static func thumbnail(_ url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1200,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        // 仅跨任务传递内存数据，没有写入磁盘缓存。
        return UIImage(cgImage: pixels).pngData()
    }
}
