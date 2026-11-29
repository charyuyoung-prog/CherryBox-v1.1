import Foundation
import SwiftData
import ImageIO

nonisolated struct PreparedWorkArtwork: Sendable {
    let directory: URL
    let file: URL
    let filename: String
}

/// 封面及角色图按作品身份保存独立档案副本，替换保留旧图与人物自定义裁剪。
@MainActor enum WorkArtworkUpdateStore {
    nonisolated static let supportedExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp"]
    /// 按预览的同一裁剪规则生成封面，外部原图不改；输出最长边不超过2400像素。
    nonisolated static func prepareCrop(_ prepared: PreparedWorkArtwork, crop: ArtworkCrop) throws -> PreparedWorkArtwork {
        try Task.checkCancellation()
        guard crop.valid, let source = CGImageSourceCreateWithURL(prepared.file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary), let rendered = crop.render(image) else { throw WorkArtworkUpdateError.format }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CherryPlayCover-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: directory) } }
        let file = directory.appendingPathComponent(UUID().uuidString + ".png")
        guard let output = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else { throw WorkArtworkUpdateError.format }
        CGImageDestinationAddImage(output, rendered, nil)
        guard CGImageDestinationFinalize(output) else { throw WorkArtworkUpdateError.format }
        try Task.checkCancellation()
        completed = true
        return PreparedWorkArtwork(directory: directory, file: file, filename: prepared.filename)
    }

    nonisolated static func prepare(_ source: URL) throws -> PreparedWorkArtwork {
        guard supportedExtensions.contains(source.pathExtension.lowercased()) else { throw WorkArtworkUpdateError.format }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw WorkArtworkUpdateError.format }
        guard let size = values.fileSize, size > 0, size <= 64 * 1024 * 1024 else { throw WorkArtworkUpdateError.size }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CherryPlayArtwork-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(source.pathExtension.lowercased())
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: directory) } }
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let input = try FileHandle(forReadingFrom: source), output = try FileHandle(forWritingTo: file)
        defer { try? input.close(); try? output.close() }
        var copied = 0
        while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            copied += data.count
            guard copied <= 64 * 1024 * 1024 else { throw WorkArtworkUpdateError.size }
            try output.write(contentsOf: data)
        }
        try output.close()
        guard let image = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(image) > 0,
              CGImageSourceCreateThumbnailAtIndex(image, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 600,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) != nil else { throw WorkArtworkUpdateError.format }
        try Task.checkCancellation()
        completed = true
        return PreparedWorkArtwork(directory: directory, file: file, filename: source.lastPathComponent)
    }

    nonisolated static func discard(_ prepared: PreparedWorkArtwork?) {
        guard let prepared else { return }
        try? FileManager.default.removeItem(at: prepared.directory)
    }

    static func save(_ prepared: PreparedWorkArtwork, target: String, for work: Work,
                     expectedArchive: Data?, in context: ModelContext) async throws {
        guard !work.isDeleted, work.trashedAt == nil, work.overviewArchive == expectedArchive else { throw WorkArtworkUpdateError.stale }
        try await saveImage(prepared, target: target, for: work, expectedArchive: expectedArchive, in: context)
    }
    /// 封面与角色图只写档案资源，不依赖／修改用户媒体目录；出错只撤销本次新资源。
    private static func saveImage(_ prepared: PreparedWorkArtwork, target: String, for work: Work, expectedArchive: Data?, in context: ModelContext) async throws {
        let owner = work.id, directory = work.mediaDirectory
        let input: WorkMetadataArchive
        if let stored = WorkMetadataArchive.read(expectedArchive) { input = stored }
        else {
            guard expectedArchive == nil else { throw WorkArtworkUpdateError.stale }
            input = WorkMetadataArchive(try WorkPresentation.overview(relativePath: directory))
        }
        if target != "cover" {
            let roles = PickCatalog.build([PickSource(id: owner, overview: input.applying(to: WorkOverview()))])
            guard roles.contains(where: { $0.id == target }) else { throw WorkArtworkUpdateError.stale }
        }
        let worker = Task.detached(priority: .userInitiated) {
            try ArchiveAssets.storeWorkImage(owner: owner, source: prepared.file)
        }
        let reference = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        var saved = false
        defer {
            if !saved, let url = try? reference.url() { try? FileManager.default.removeItem(at: url) }
        }
        try Task.checkCancellation()
        guard !work.isDeleted, work.trashedAt == nil, work.overviewArchive == expectedArchive, work.mediaDirectory == directory else { throw WorkArtworkUpdateError.stale }
        var archive = input
        if target == "cover" { archive.coverImage = reference }
        else {
            var images = archive.roleImages ?? [:]; images[target] = reference; archive.roleImages = images
            archive.coverFollowingRoleIDs?.removeAll { $0 == target }
        }
        work.overviewArchive = try archive.encoded()
        do { try context.save() }
        catch { work.overviewArchive = expectedArchive; throw error }
        saved = true
        MediaContentChanges.shared.publish(work, kinds: .artwork)
    }

}

nonisolated enum WorkArtworkUpdateError: LocalizedError {
    case format, size, stale
    case adoptedImageUnavailable(String)
    var errorDescription: String? {
        switch self {
        case .adoptedImageUnavailable(let path): "本次导入采用的图片“\(path)”暂时无法读取并保存，导入未完成。请确认该图片已下载且能正常打开后重试。源文件未改动。"
        case .format: "未能读取图片，请选择可正常打开的 PNG、JPG、HEIC 或 WebP 图片。"
        case .size: "图片为空或超过 64 MB，请选择较小的原图。"
        case .stale: "作品或图片资料已变化，请重新打开更新页面。"
        }
    }
}
