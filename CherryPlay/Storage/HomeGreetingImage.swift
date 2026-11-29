import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 每份问候独立持有原图副本与裁剪参数，不修改名片照片。
nonisolated struct HomeGreetingImage: Codable, Equatable, Identifiable, Sendable {
    var filename: String
    var turns = 0
    var zoom = 1.0
    var horizontal = 0.5
    var vertical = 0.5
    var adjustment: ArtworkAdjustment? = nil
    var id: String { filename }
    var relativePath: String { "GreetingImages/" + filename }
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "gif", "bmp"]
    static func validFilename(_ name: String) -> Bool {
        let url = URL(fileURLWithPath: name)
        return name == url.lastPathComponent && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
            && extensions.contains(url.pathExtension.lowercased())
    }
    var valid: Bool {
        guard adjustment?.valid != false else { return false }
        return Self.validFilename(filename) && (0...3).contains(turns) && zoom.isFinite && (1...4).contains(zoom)
        && horizontal.isFinite && (0...1).contains(horizontal) && vertical.isFinite && (0...1).contains(vertical)
    }
    func url() throws -> URL {
        guard valid else { throw CocoaError(.fileReadInvalidFileName) }
        return try ArchiveAssets.greeting(filename)
    }
    static func store(_ data: Data) throws -> Self {
        guard data.count <= 64 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source),
              let ext = UTType(type as String)?.preferredFilenameExtension, extensions.contains(ext) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let result = Self(filename: UUID().uuidString + "." + ext)
        let file = try result.url()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return result
    }
}
