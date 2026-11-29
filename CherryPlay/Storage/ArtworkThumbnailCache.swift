import Foundation
import CoreGraphics
import ImageIO

/// 文件版本与尺寸共同标识缩略图；读取轻量文件属性，不扫描目录或读图片内容。
nonisolated struct ArtworkThumbnailRequest: Hashable, Sendable {
    let url: URL
    let version: ArtworkContentVersion
    let maximumPixels: Int
    let modifiedAt: Date
    let createdAt: Date
    let fileSize: UInt64
    let fileNumber: UInt64
    let crop: ArtworkCrop?

    @MainActor init?(url: URL, maximumPixels: Int, crop: ArtworkCrop? = nil) {
        let file = url.resolvingSymlinksInPath().standardizedFileURL
        self.init(url: file, maximumPixels: maximumPixels, crop: crop,
                  version: MediaContentChanges.shared.artworkVersion(for: file))
    }
    init?(url: URL, maximumPixels: Int, crop: ArtworkCrop?, version: ArtworkContentVersion) {
        guard crop?.valid != false else { return nil }
        guard url.isFileURL else { return nil }
        let file = url.resolvingSymlinksInPath().standardizedFileURL
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let modified = attributes[.modificationDate] as? Date,
              let created = attributes[.creationDate] as? Date,
              let size = attributes[.size] as? NSNumber,
              let number = attributes[.systemFileNumber] as? NSNumber else { return nil }
        self.crop = crop
        self.version = version
        self.url = file
        self.maximumPixels = min(2048, max(64, maximumPixels))
        modifiedAt = modified; createdAt = created
        fileSize = size.uint64Value; fileNumber = number.uint64Value
    }

    @MainActor var refreshed: Self? {
        let current = MediaContentChanges.shared.artworkVersion(for: url)
        if current == version { return self }
        return Self(url: url, maximumPixels: maximumPixels, crop: crop, version: current)
    }

    /// 按实际显示点数和屏幕倍率请求，128像素分档避免小幅布局变化反复解码。
    static func pixels(for size: CGSize, scale: CGFloat, maximum: Int) -> Int? {
        guard size.width.isFinite, size.height.isFinite, scale.isFinite,
              size.width > 0, size.height > 0, scale > 0 else { return nil }
        let limit = min(2048, max(64, maximum))
        let needed = min(CGFloat(limit), max(size.width, size.height) * scale)
        return min(limit, max(64, Int(ceil(needed / 128)) * 128))
    }

    func hasSameContent(as other: Self) -> Bool {
        url == other.url && version == other.version && modifiedAt == other.modifiedAt && createdAt == other.createdAt
            && fileSize == other.fileSize && fileNumber == other.fileNumber && crop == other.crop
    }

    var cacheKey: NSString {
        "\(url.path)\u{0}\(version.cleared):\(version.files)\u{0}\(maximumPixels)\u{0}\(modifiedAt.timeIntervalSinceReferenceDate.bitPattern)\u{0}\(createdAt.timeIntervalSinceReferenceDate.bitPattern)\u{0}\(fileSize)\u{0}\(fileNumber)\u{0}\(crop?.cacheKey ?? "original")" as NSString
    }
    var isCurrent: Bool { Self(url: url, maximumPixels: maximumPixels, crop: crop, version: version) == self }
}

/// CGImage 是不可变解码结果；只有此引用从解码队列返回，不跨任务传 UIKit 对象。
nonisolated final class DecodedArtworkThumbnail: @unchecked Sendable {
    let image: CGImage
    let cost: Int
    init(_ image: CGImage) {
        self.image = image
        cost = image.bytesPerRow * image.height
    }
}

/// 封面、角色与问候裁剪共享内存缓存；主线程只管理请求，解码／裁剪串行执行。
@MainActor enum ArtworkThumbnailCache {
    private static let cache: NSCache<NSString, DecodedArtworkThumbnail> = {
        let cache = NSCache<NSString, DecodedArtworkThumbnail>()
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 96
        return cache
    }()
    private struct Flight {
        let id: UUID
        let task: Task<DecodedArtworkThumbnail?, Never>
    }
    private static var pending: [ArtworkThumbnailRequest: Flight] = [:]
    private static var recentRequests: [ArtworkThumbnailRequest] = []
    private static var generation = 0
    nonisolated private static let queue = DispatchQueue(label: "CherryPlay.artwork-thumbnails", qos: .userInitiated)

    static func cached(_ request: ArtworkThumbnailRequest) -> DecodedArtworkThumbnail? {
        guard request.version == MediaContentChanges.shared.artworkVersion(for: request.url) else { return nil }
        return cache.object(forKey: request.cacheKey)
    }

    /// 尺寸变化时首帧可显示同一文件版本／同一裁剪的已有图，后台仍加载目标清晰度。
    static func displayed(_ request: ArtworkThumbnailRequest) -> DecodedArtworkThumbnail? {
        if let hit = cached(request) { return hit }
        let candidates = recentRequests.filter { $0.hasSameContent(as: request) && cached($0) != nil }
        let choice = candidates.filter { $0.maximumPixels >= request.maximumPixels }
            .min { $0.maximumPixels < $1.maximumPixels }
            ?? candidates.max { $0.maximumPixels < $1.maximumPixels }
        return choice.flatMap(cached)
    }

    static func load(_ request: ArtworkThumbnailRequest) async -> DecodedArtworkThumbnail? {
        guard !Task.isCancelled, request.isCurrent, request.version == MediaContentChanges.shared.artworkVersion(for: request.url) else { return nil }
        if let hit = cached(request) { return hit }
        let startedGeneration = generation
        let diskVersion = ArtworkDiskCache.version
        let flight: Flight
        if let existing = pending[request] { flight = existing }
        else {
            flight = Flight(id: UUID(), task: Task {
                if request.crop != nil, let disk = await readDisk(request, version: diskVersion) { return disk }
                if let crop = request.crop,
                   let base = ArtworkThumbnailRequest(url: request.url, maximumPixels: request.maximumPixels),
                   let original = await load(base), !Task.isCancelled {
                    return await render(original, crop: crop, request: request, diskVersion: diskVersion)
                }
                return request.crop == nil ? await decode(request, diskVersion: diskVersion) : nil
            })
            pending[request] = flight
        }
        let decoded = await flight.task.value
        if pending[request]?.id == flight.id { pending[request] = nil }
        guard startedGeneration == generation, request.isCurrent, request.version == MediaContentChanges.shared.artworkVersion(for: request.url), let decoded else { return nil }
        // 取消一个页面的等待不取消其他页面共享的解码；结果仍可供后续复用。
        let result = cached(request) ?? decoded
        cache.setObject(result, forKey: request.cacheKey, cost: result.cost)
        recentRequests.removeAll { $0 == request || cached($0) == nil }
        recentRequests.append(request)
        if recentRequests.count > 96 { recentRequests.removeFirst(recentRequests.count - 96) }
        return Task.isCancelled ? nil : result
    }

    /// 按作品目录清除原图缩略图、裁剪结果和在途请求；其他作品继续复用。
    static func remove(in root: URL) {
        ArtworkDiskCache.invalidate()
        queue.async { ArtworkDiskCache.remove(in: root) }
        let prefix = root.standardizedFileURL.path + "/"
        let affected = Set(recentRequests.filter { $0.url.path.hasPrefix(prefix) } + pending.keys.filter { $0.url.path.hasPrefix(prefix) })
        for request in affected {
            cache.removeObject(forKey: request.cacheKey)
            pending.removeValue(forKey: request)?.task.cancel()
        }
        recentRequests.removeAll { affected.contains($0) }
    }

    static func removeAll() {
        ArtworkDiskCache.invalidate()
        queue.async { ArtworkDiskCache.removeAll() }
        generation += 1
        MediaContentChanges.shared.didClearArtwork()
        cache.removeAllObjects()
        recentRequests.removeAll()
        for flight in pending.values { flight.task.cancel() }
        pending.removeAll()
    }

    static func clearAllAndWait() async {
        removeAll()
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    nonisolated private static func readDisk(_ request: ArtworkThumbnailRequest, version: UInt64) async -> DecodedArtworkThumbnail? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: ArtworkDiskCache.read(request, version: version)) }
        }
    }

    nonisolated private static func render(_ original: DecodedArtworkThumbnail, crop: ArtworkCrop, request: ArtworkThumbnailRequest, diskVersion: UInt64) async -> DecodedArtworkThumbnail? {
        await withCheckedContinuation { continuation in
            queue.async {
                let result = autoreleasepool { crop.render(original.image).map(DecodedArtworkThumbnail.init) }
                if let result { ArtworkDiskCache.write(result, request: request, version: diskVersion) }
                continuation.resume(returning: result)
            }
        }
    }

    nonisolated private static func decode(_ request: ArtworkThumbnailRequest, diskVersion: UInt64) async -> DecodedArtworkThumbnail? {
        await withCheckedContinuation { continuation in
            queue.async {
                let result: DecodedArtworkThumbnail? = autoreleasepool {
                    if let disk = ArtworkDiskCache.read(request, version: diskVersion) { return disk }
                    guard request.isCurrent,
                          let source = CGImageSourceCreateWithURL(request.url as CFURL,
                              [kCGImageSourceShouldCache: false] as CFDictionary),
                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: request.maximumPixels,
                            kCGImageSourceShouldCacheImmediately: true
                          ] as CFDictionary), request.isCurrent else { return nil }
                    let decoded = DecodedArtworkThumbnail(image)
                    ArtworkDiskCache.write(decoded, request: request, version: diskVersion)
                    return decoded
                }
                continuation.resume(returning: result)
            }
        }
    }
}

/// 纯值加载输入可在绘制时构造；文件属性检查只在异步任务中执行。
nonisolated struct ArtworkLoadInput: Equatable, Sendable {
    let url: URL?
    let pixels: Int
    let crop: ArtworkCrop?
    let version: ArtworkContentVersion
    @MainActor init(url: URL?, pixels: Int, crop: ArtworkCrop? = nil) {
        self.url = url; self.pixels = pixels; self.crop = crop
        version = url.map { MediaContentChanges.shared.artworkVersion(for: $0) } ?? ArtworkContentVersion()
    }
    func request() async -> ArtworkThumbnailRequest? {
        guard let url else { return nil }
        return await Task.detached(priority: .userInitiated) {
            ArtworkThumbnailRequest(url: url, maximumPixels: pixels, crop: crop, version: version)
        }.value
    }
}
