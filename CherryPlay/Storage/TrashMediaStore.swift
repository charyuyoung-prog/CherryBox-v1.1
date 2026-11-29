import Foundation

/// 删除前先隔离 App 自己的目录；日志用于重启后恢复失败事务或继续释放空间。
nonisolated enum TrashMediaStore {
    struct Ticket: Codable, Sendable {
        let id: UUID
        let original: String
    }
    static func stage(id: UUID, path: String) throws -> Ticket {
        let ticket = Ticket(id: id, original: path)
        let root = try WorkFiles.libraryURL().resolvingSymlinksInPath()
        let bucket = root.appendingPathComponent("TrashMedia/" + id.uuidString)
        guard !FileManager.default.fileExists(atPath: bucket.path) else { throw TrashError.unsafe }
        try verifyParent(root: root)
        if !path.isEmpty {
            guard BackupManifest.mediaPath(path) else { throw TrashError.unsafe }
            let source = root.appendingPathComponent(path).standardizedFileURL
            guard try hasNoLinks(source, root: root) else { throw TrashError.unsafe }
            let usage = try WorkMediaUsage.scan(root: source)
            guard usage.skippedLinks == 0 else { throw TrashError.unsafe }
        }
        try FileManager.default.createDirectory(at: bucket, withIntermediateDirectories: true)
        do {
            try JSONEncoder().encode(ticket).write(to: bucket.appendingPathComponent("journal.json"), options: .atomic)
            if !path.isEmpty {
                let source = root.appendingPathComponent(path)
                if FileManager.default.fileExists(atPath: source.path) {
                    try FileManager.default.moveItem(at: source, to: bucket.appendingPathComponent("Files"))
                }
            }
        } catch { try? FileManager.default.removeItem(at: bucket); throw error }
        return ticket
    }

    static func undo(_ ticket: Ticket) throws {
        let root = try WorkFiles.libraryURL().resolvingSymlinksInPath()
        let bucket = try checkedBucket(ticket, root: root)
        let payload = bucket.appendingPathComponent("Files")
        if FileManager.default.fileExists(atPath: payload.path) {
            guard try WorkMediaUsage.scan(root: payload).skippedLinks == 0 else { throw TrashError.unsafe }
            guard !ticket.original.isEmpty else { throw TrashError.unsafe }
            let target = root.appendingPathComponent(ticket.original).standardizedFileURL
            guard try hasNoLinks(target, root: root),
                  !FileManager.default.fileExists(atPath: target.path) else { throw TrashError.unsafe }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: payload, to: target)
        }
        try FileManager.default.removeItem(at: bucket)
    }

    static func finish(_ ticket: Ticket) throws {
        // 旧接口兼容：档案删除不授权删除源文件，旧隔离项一律恢复。
        try undo(ticket)
    }

    static func tickets() throws -> [Ticket] {
        let root = try WorkFiles.libraryURL().resolvingSymlinksInPath()
        try verifyParent(root: root)
        let directory = root.appendingPathComponent("TrashMedia")
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).compactMap { bucket -> Ticket? in
            guard UUID(uuidString: bucket.lastPathComponent) != nil,
                  try hasNoLinks(bucket, root: root) else { throw TrashError.unsafe }
            let journal = bucket.appendingPathComponent("journal.json")
            if !FileManager.default.fileExists(atPath: journal.path) {
                // 创建日志前或完成清除后中断，仅清掉已确认没有任何文件的空目录。
                guard try FileManager.default.contentsOfDirectory(atPath: bucket.path).isEmpty else { throw TrashError.unsafe }
                try FileManager.default.removeItem(at: bucket)
                return nil
            }
            guard try hasNoLinks(journal, root: root),
                  (try journal.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) < 16384 else { throw TrashError.unsafe }
            let ticket = try JSONDecoder().decode(Ticket.self, from: Data(contentsOf: journal))
            _ = try checkedBucket(ticket, root: root)
            guard bucket.lastPathComponent == ticket.id.uuidString else { throw TrashError.unsafe }
            return ticket
        }
    }

    /// 系统目录可能有合法别名，逐级检查库内路径，不能用解析后的字符串判定链接。
    private static func hasNoLinks(_ url: URL, root: URL) throws -> Bool {
        let base = root.standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.starts(with: base), parts.count > base.count else { return false }
        var current = root
        for part in parts.dropFirst(base.count) {
            current.appendPathComponent(part)
            do {
                let values = try FileManager.default.attributesOfItem(atPath: current.path)
                if values[.type] as? FileAttributeType == .typeSymbolicLink { return false }
            } catch CocoaError.fileReadNoSuchFile { return true }
        }
        return true
    }
    private static func verifyParent(root: URL) throws {
        let directory = root.appendingPathComponent("TrashMedia")
        guard try hasNoLinks(directory, root: root) else { throw TrashError.unsafe }
    }
    private static func checkedBucket(_ ticket: Ticket, root: URL) throws -> URL {
        guard ticket.original.isEmpty || BackupManifest.mediaPath(ticket.original) else { throw TrashError.unsafe }
        try verifyParent(root: root)
        let bucket = root.appendingPathComponent("TrashMedia/" + ticket.id.uuidString)
        guard try hasNoLinks(bucket, root: root) else { throw TrashError.unsafe }
        return bucket
    }
}
