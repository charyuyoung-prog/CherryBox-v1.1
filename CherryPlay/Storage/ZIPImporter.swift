import Foundation
import ZIPFoundation

nonisolated struct ImportedFiles: Sendable {
    let title: String
    let mediaDirectory: String
    let fileCount: Int
    let audioCount: Int
}

nonisolated enum ZIPImportError: LocalizedError {
    case unsupported, unsafePath, incomplete, checksum, empty
    var errorDescription: String? {
        switch self {
        case .unsupported: return "仅支持未加密单卷 ZIP。密码包请自行解密；RAR、7z、分卷和 ZIP64 不支持。"
        case .unsafePath: return "压缩包包含重复路径、链接或异常路径，无法安全导入。"
        case .incomplete: return "压缩包不完整，或包含目前不支持的加密文件。请先在电脑上检查压缩包。"
        case .checksum: return "文件校验失败，压缩包可能已损坏。此次导入已撤销。"
        case .empty: return "压缩包中没有可导入的文件。"
        }
    }
}

/// 文件处理在后台任务中执行；只有完整解压并通过校验后才交给资料库保存。
nonisolated enum ZIPImporter {
    static func run(source: URL, library: URL? = nil, update: @Sendable (String, Double) -> Void) throws -> ImportedFiles {
        guard source.pathExtension.lowercased() == "zip" else { throw ZIPImportError.unsupported }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let root = try library ?? WorkFiles.libraryURL()
        let id = UUID().uuidString
        let staging = root.appendingPathComponent("Importing/" + id, isDirectory: true)
        let payload = staging.appendingPathComponent("Files", isDirectory: true)
        try manager.createDirectory(at: payload, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }

        let copy = staging.appendingPathComponent("source.zip")
        update("正在复制压缩包", 0)
        try copySource(source, to: copy, update: update)
        try Task.checkCancellation()
        let expectedCount = try entryCount(in: copy)
        let archive = try Archive(url: copy, accessMode: .read)
        let entries = Array(archive)
        // ZIPFoundation 会在无法读取的条目处终止迭代，必须检查数量，避免部分导入。
        guard entries.count == expectedCount else { throw ZIPImportError.incomplete }
        var paths = Set<String>()
        for entry in entries {
            let path = path(for: entry)
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"),
                  !components.contains(".."), !components.contains("."),
                  entry.type != .symlink else { throw ZIPImportError.unsafePath }
            let target = payload.appendingPathComponent(path).standardizedFileURL
            guard target.path.hasPrefix(payload.path + "/"),
                  paths.insert(target.path.lowercased().precomposedStringWithCanonicalMapping).inserted else {
                throw ZIPImportError.unsafePath
            }
        }
        var fileCount = 0
        var audioCount = 0
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            update("正在解压：" + URL(fileURLWithPath: path(for: entry)).lastPathComponent,
                   0.2 + 0.75 * Double(index) / Double(max(entries.count, 1)))
            let target = payload.appendingPathComponent(path(for: entry))
            if entry.type == .directory {
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard manager.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
                let output = try FileHandle(forWritingTo: target)
                defer { try? output.close() }
                var written: UInt64 = 0
                let crc = try archive.extract(entry, bufferSize: 1024 * 1024) { data in
                    try Task.checkCancellation()
                    written += UInt64(data.count)
                    guard written <= entry.uncompressedSize else { throw ZIPImportError.incomplete }
                    try output.write(contentsOf: data)
                }
                guard written == entry.uncompressedSize, crc == entry.checksum else { throw ZIPImportError.checksum }
                fileCount += 1
                if WorkFiles.playableExtensions.contains(target.pathExtension.lowercased()) { audioCount += 1 }
            }
        }
        guard fileCount > 0 else { throw ZIPImportError.empty }
        try Task.checkCancellation()
        update("正在整理文件", 0.95)
        let relativePath = "Media/" + id
        let final = root.appendingPathComponent(relativePath, isDirectory: true)
        try manager.createDirectory(at: final.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.moveItem(at: payload, to: final)
        // 自动进入唯一的外层作品文件夹，文件原有层级保持不变。
        var browsePath = relativePath
        if let children = try? WorkFiles.children(of: final), children.count == 1, children[0].isDirectory {
            browsePath += "/" + children[0].url.lastPathComponent
        }
        return ImportedFiles(title: source.deletingPathExtension().lastPathComponent,
                             mediaDirectory: browsePath, fileCount: fileCount, audioCount: audioCount)
    }

    static func copySource(_ source: URL, to destination: URL,
                                   update: @Sendable (String, Double) -> Void) throws {
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var copied = 0
        while let data = try input.read(upToCount: 4 * 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            try output.write(contentsOf: data)
            copied += data.count
            if copied % (16 * 1024 * 1024) == 0 {
                update("正在复制压缩包", 0.2 * Double(copied) / Double(max(size, 1)))
            }
        }
    }

    /// 兼容中文 UTF-8 文件名未设置 ZIP 编码标记的包；无法严格解码时沿用原编码。
    static func path(for entry: Entry) -> String {
        let utf8 = entry.path(using: .utf8)
        return utf8.isEmpty ? entry.path : utf8
    }

    /// 读取 ZIP 结束记录；明确拒绝分卷和 ZIP64，而不是悄悄导入部分文件。
    static func entryCount(in url: URL) throws -> Int {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size > 65557 ? size - 65557 : 0)
        let data = try handle.readToEnd() ?? Data()
        guard data.count >= 22 else { throw ZIPImportError.incomplete }
        func u16(_ index: Int) -> Int { Int(data[index]) | Int(data[index + 1]) << 8 }
        for index in stride(from: data.count - 22, through: 0, by: -1) {
            if data[index] == 0x50, data[index + 1] == 0x4b, data[index + 2] == 0x05, data[index + 3] == 0x06,
               index + 22 + u16(index + 20) == data.count {
                let count = u16(index + 10)
                guard u16(index + 4) == 0, u16(index + 6) == 0,
                      u16(index + 8) == count, count != 65535 else { throw ZIPImportError.unsupported }
                return count
            }
        }
        throw ZIPImportError.incomplete
    }
}
