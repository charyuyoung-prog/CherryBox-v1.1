import Foundation

/// 导入页的只读目标目录准备；只传路径值，不将 SwiftData 模型带到后台。
nonisolated enum WorkImportFolders {
    static func load(relativePath: String) async throws -> [String] {
        try await load { try WorkFiles.url(for: relativePath) }
    }

    static func load(root: URL) async throws -> [String] {
        try await load { root }
    }

    private static func load(root: @escaping @Sendable () throws -> URL) async throws -> [String] {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try scan(root: root())
        }
        return try await withTaskCancellationHandler {
            let result = try await worker.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            worker.cancel()
        }
    }

    private static func scan(root: URL) throws -> [String] {
        let trace = PerformanceTrace.begin(.fileImportFolders)
        defer { trace.end() }
        try Task.checkCancellation()
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return [""] }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let rootValues = try root.resourceValues(forKeys: keys)
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let root = try WorkFiles.canonicalDirectory(root)
        var failure: Error?
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles], errorHandler: { _, error in
                failure = error
                return false
            }) else { throw CocoaError(.fileReadUnknown) }
        var result = [""]
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            if values.isDirectory == true {
                let path = String(url.path.dropFirst(root.path.count + 1))
                if path.hasPrefix("_CherryPlay") { enumerator.skipDescendants(); continue }
                result.append(path)
            }
        }
        if let failure { throw failure }
        try Task.checkCancellation()
        let sorted = result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        try Task.checkCancellation()
        return sorted
    }
}
