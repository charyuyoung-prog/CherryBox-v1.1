import Foundation

/// 启动时一次性迁出文件，数据库留在原位。仅同卷重命名，不复制后删除大媒体。
nonisolated enum VisibleLibraryMigration {
    private static let journalName = ".visible-library-v1.json"
    private struct Identity: Codable, Equatable {
        let device: UInt64
        let node: UInt64
        let kind: String
        init(_ url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let device = attributes[.systemNumber] as? NSNumber,
                  let node = attributes[.systemFileNumber] as? NSNumber,
                  let kind = attributes[.type] as? FileAttributeType,
                  kind != .typeSymbolicLink else { throw MigrationError.unsafe }
            self.device = device.uint64Value; self.node = node.uint64Value; self.kind = kind.rawValue
        }
    }
    private struct Item: Codable {
        let name: String
        let identity: Identity
    }
    private struct Journal: Codable {
        var version = 1
        let destination: Identity
        let items: [Item]
        var complete = false
    }

    /// journal在私人目录，避免被用户误删；移动后尚未来得及记账也能凭原文件身份恢复。
    static func prepare(privateRoot: URL, visibleRoot: URL) throws {
        let manager = FileManager.default
        let oldRoot = try WorkFiles.canonicalDirectory(privateRoot)
        let log = oldRoot.appendingPathComponent(journalName)
        let hasJournal = manager.fileExists(atPath: log.path)
        let journal: Journal
        if hasJournal {
            let attributes = try manager.attributesOfItem(atPath: log.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.size] as? NSNumber)?.intValue ?? Int.max < 1024 * 1024 else { throw MigrationError.unsafe }
            journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: log))
            guard journal.version == 1 else { throw MigrationError.unsafe }
        } else {
            // 只在首次准备时创建目标。以后目标消失应报错，不能悄悄创建空资料库。
            try manager.createDirectory(at: visibleRoot, withIntermediateDirectories: true)
            let targetIdentity = try Identity(visibleRoot)
            guard targetIdentity.kind == FileAttributeType.typeDirectory.rawValue,
                  targetIdentity.device == (try Identity(oldRoot)).device,
                  oldRoot.path != visibleRoot.standardizedFileURL.path else { throw MigrationError.unsafe }
            let children = try manager.contentsOfDirectory(at: oldRoot, includingPropertiesForKeys: nil)
                .filter { !["Database", "ArchiveAssets", journalName].contains($0.lastPathComponent) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            let items = try children.map { url -> Item in
                let target = visibleRoot.appendingPathComponent(url.lastPathComponent)
                guard !exists(target) else { throw MigrationError.conflict(url.lastPathComponent) }
                return Item(name: url.lastPathComponent, identity: try Identity(url))
            }
            journal = Journal(destination: targetIdentity, items: items)
            // 所有目标先核对，再写原子日志，之后才移动第一项。
            try JSONEncoder().encode(journal).write(to: log, options: .atomic)
        }
        // 迁移完成后源媒体根目录也可以不存在；档案仍能打开，不重建数据库。
        if journal.complete, !exists(visibleRoot) { return }
        guard exists(visibleRoot) else { throw MigrationError.destination }
        let currentDestination = try Identity(visibleRoot)
        guard currentDestination.kind == FileAttributeType.typeDirectory.rawValue else { throw MigrationError.destination }
        // 文件系统身份只保护尚未完成的移动，不拿它当长期资料库身份：
        // 系统迁移／恢复容器可能改变底层编号，已完成的库仍按原相对路径读取。
        if !journal.complete, currentDestination != journal.destination { throw MigrationError.destination }
        var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true
        var targetRoot = visibleRoot
        try targetRoot.setResourceValues(excluded)
        guard !journal.complete else { return }
        for item in journal.items {
            try Task.checkCancellation()
            guard item.name == URL(fileURLWithPath: item.name).lastPathComponent,
                  ![".", "..", "Database", journalName].contains(item.name) else { throw MigrationError.unsafe }
            let source = oldRoot.appendingPathComponent(item.name)
            let destination = visibleRoot.appendingPathComponent(item.name)
            if exists(source) {
                guard !exists(destination) else { throw MigrationError.conflict(item.name) }
                guard try Identity(source) == item.identity,
                      item.identity.device == journal.destination.device else { throw MigrationError.unsafe }
                try manager.moveItem(at: source, to: destination)
            }
            // 同卷移动后必须仍是同一文件／目录，不接受同名但来源不明的目标。
            guard exists(destination), try Identity(destination) == item.identity else { throw MigrationError.destination }
        }
        var finished = journal; finished.complete = true
        try JSONEncoder().encode(finished).write(to: log, options: .atomic)
    }

    private static func exists(_ url: URL) -> Bool {
        // lstat语义也识别断开的符号链接；不能把断链当成空闲目标覆盖。
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }
    private enum MigrationError: LocalizedError {
        case unsafe, destination, conflict(String)
        var errorDescription: String? {
            switch self {
            case .unsafe: "资料库迁移检查未通过，未覆盖或清理原文件。请保留现状并联系开发者核对。"
            case .destination: "可见资料库位置发生变化或迁移尚未完成。请保留原文件，将“资料库”恢复到 CherryBox 文件夹后重试。"
            case .conflict(let name): "可见资料库中已有同名项目“\(name)”，迁移已停止，未覆盖文件。请将冲突项目另存到资料库外，再重试。"
            }
        }
    }
}
