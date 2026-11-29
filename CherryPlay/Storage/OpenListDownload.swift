import Foundation

nonisolated enum OpenListDownload {
    /// 先列清单、检查空间，再顺序流式下载；整部完成才发布到待导入区。
    static func folder(client: OpenListClient, path: [String], inbox: URL,
                       progress: @escaping @Sendable (String) async -> Void) async throws -> String {
        guard let workName = path.last else { throw OpenListError.invalidAddress }
        var manifest: [OpenListEntry] = []
        var directories: [[String]] = []
        var visited = 0
        func collect(_ current: [String], depth: Int) async throws {
            try Task.checkCancellation()
            guard depth <= 16 else { throw OpenListError.responseTooLarge }
            await progress("正在检查文件夹…")
            directories.append(current)
            for entry in try await client.list(path: current) {
                visited += 1
                guard visited <= 20_000 else { throw OpenListError.responseTooLarge }
                if entry.name.hasPrefix(".") || entry.name == "__MACOSX" { continue }
                if entry.isDirectory { try await collect(entry.path, depth: depth + 1) }
                else { manifest.append(entry) }
            }
        }
        try await collect(path, depth: 0)
        guard manifest.contains(where: { WorkFiles.playableExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }) else {
            throw PendingImportError.noAudio
        }
        var total: Int64 = 0
        for entry in manifest {
            let sum = total.addingReportingOverflow(entry.size)
            guard !sum.overflow else { throw OpenListError.responseTooLarge }
            total = sum.partialValue
        }
        let manager = FileManager.default
        let cache = try manager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let capacity = try cache.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let capacity, total > max(0, capacity - 100 * 1024 * 1024) { throw CocoaError(.fileWriteOutOfSpace) }
        let batchID = UUID().uuidString
        let container = cache.appendingPathComponent("OpenList-" + batchID, isDirectory: true)
        let stage = container.appendingPathComponent(workName, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: container) }
        func relative(_ remote: [String]) -> [String] { Array(remote.dropFirst(path.count)) }
        for directory in directories {
            let url = relative(directory).reduce(stage) { $0.appendingPathComponent($1, isDirectory: true) }
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        for (index, entry) in manifest.enumerated() {
            try Task.checkCancellation()
            await progress("正在下载 \(index + 1)/\(manifest.count) · \(entry.name)")
            let target = relative(entry.path).reduce(stage) { $0.appendingPathComponent($1) }
            try await client.download(entry, to: target)
        }
        // 全部传输后重新核对清单，目录增删、同名替换均不能冒充完整下载。
        for directory in directories {
            let current = try await client.list(path: directory).filter { !$0.name.hasPrefix(".") && $0.name != "__MACOSX" }
            let originals = manifest.filter { Array($0.path.dropLast()) == directory }
            let expectedFolders = directories.filter { $0 != path && Array($0.dropLast()) == directory }
            guard current.filter({ !$0.isDirectory }).sorted(by: { $0.id < $1.id }) == originals.sorted(by: { $0.id < $1.id }),
                  Set(current.filter(\.isDirectory).map(\.path)) == Set(expectedFolders) else { throw OpenListError.changedFile }
        }
        try Task.checkCancellation()
        let name = batchID + "/" + workName
        try manager.createDirectory(at: inbox, withIntermediateDirectories: true)
        try manager.moveItem(at: container, to: inbox.appendingPathComponent(batchID, isDirectory: true))
        await progress("下载完成，正在建立档案…")
        return name
    }
}
