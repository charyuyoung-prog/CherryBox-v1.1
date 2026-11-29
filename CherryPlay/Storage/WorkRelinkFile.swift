import Foundation
import CryptoKit

/// 预览选中的源文件快照；摘要核对的是预览与复制之间的内容，不冒充旧音频指纹。
nonisolated struct WorkRelinkFile: Sendable {
    let sourcePath: String
    let targetPath: String
    let bytes: Int64
    let modified: Date?
    let digest: String

    static func read(_ file: WorkMediaUsage.File, target: String, root: URL) throws -> Self {
        let url = root.appendingPathComponent(file.path)
        let before = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .canonicalPathKey, .isRegularFileKey, .isSymbolicLinkKey])
        let rootPath = try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
        guard let rootPath, before.canonicalPath == rootPath + "/" + file.path,
              before.isRegularFile == true, before.isSymbolicLink != true,
              before.fileSize.map(Int64.init) == file.bytes, before.contentModificationDate == file.modified else { throw WorkRelinkError.changed }
        let digest = try transfer(url, destination: nil, bytes: file.bytes)
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard values.fileSize.map(Int64.init) == file.bytes, values.contentModificationDate == file.modified else { throw WorkRelinkError.changed }
        return Self(sourcePath: file.path, targetPath: target, bytes: file.bytes, modified: file.modified, digest: digest)
    }

    func copy(from root: URL, to destination: URL) throws {
        let source = root.appendingPathComponent(sourcePath)
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .canonicalPathKey])
        let rootPath = try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
        guard let rootPath, values.canonicalPath == rootPath + "/" + sourcePath,
              values.isRegularFile == true, values.isSymbolicLink != true,
              values.fileSize.map(Int64.init) == bytes, values.contentModificationDate == modified else { throw WorkRelinkError.changed }
        let copied = try Self.transfer(source, destination: destination, bytes: bytes)
        let after = try source.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard copied == digest, after.fileSize.map(Int64.init) == bytes, after.contentModificationDate == modified else { throw WorkRelinkError.changed }
    }

    private static func transfer(_ source: URL, destination: URL?, bytes: Int64) throws -> String {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var output: FileHandle?
        if let destination {
            // staging 是每次恢复独立创建的目录，不会覆盖已有用户文件。
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            output = try FileHandle(forWritingTo: destination)
        }
        defer { try? output?.close() }
        var hash = SHA256()
        var transferred: Int64 = 0
        while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            transferred += Int64(data.count)
            guard transferred <= bytes else { throw WorkRelinkError.changed }
            hash.update(data: data)
            try output?.write(contentsOf: data)
        }
        try output?.synchronize()
        guard transferred == bytes else { throw WorkRelinkError.changed }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated enum WorkRelinkError: LocalizedError {
    case changed, destination
    var errorDescription: String? {
        switch self {
        case .changed: "作品、音轨或源文件已变化，请重新选择原目录并核对。"
        case .destination: "恢复位置已有文件、目录缺失或含符号链接，未覆盖任何原文件。请重新检查。"
        }
    }
}
