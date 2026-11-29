import Foundation

/// 持久档案图的引用；owner是作品身份，不是源媒体目录。这里只存小引用，不存图片二进制。
nonisolated struct ArchivedWorkImage: Codable, Equatable, Sendable {
    let owner: UUID
    let filename: String
    var valid: Bool {
        filename == URL(fileURLWithPath: filename).lastPathComponent
            && UUID(uuidString: URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent) != nil
            && ArchiveAssets.imageExtensions.contains(URL(fileURLWithPath: filename).pathExtension.lowercased())
    }
    func url() throws -> URL {
        guard valid else { throw CocoaError(.fileReadInvalidFileName) }
        return ArchiveAssets.root().appendingPathComponent("Works/" + owner.uuidString + "/Images/" + filename)
    }
}
