import Foundation

/// 当前根目录只用于发现新档案；每部故事继续使用自己的固定来源。
nonisolated enum LibraryFolderScan {
    static func scan(linkedPaths: Set<String>, selection: ScanFolderStore.Selection = .defaultFolder) throws -> PendingWorkScan.Result {
        let root = try ScanFolderStore.shared.requireLocation(selection).resolvingSymlinksInPath()
        var excluded: Set<String> = []
        if selection.isDefault { excluded = ["InventorySnapshots", "PendingImports", "GreetingImages", "ProfileImages", "Trash", "ArchiveAssets", "Database"] }
        for path in linkedPaths {
            let url = try WorkFiles.url(for: path).resolvingSymlinksInPath()
            guard url.path != root.path, !root.path.hasPrefix(url.path + "/") else { throw ScanFolderStore.FolderError.alreadyLinked }
            if url.path.hasPrefix(root.path + "/") { excluded.insert(String(url.path.dropFirst(root.path.count + 1))) }
        }
        var result = try PendingWorkScan.scan(root, excludingFolders: excluded)
        for index in result.entries.indices { result.entries[index].sourceBinding = selection.binding(result.entries[index].id) }
        return result
    }
    static func sourceURL(_ entry: PendingWorkScan.Entry) throws -> URL {
        if let (id, path) = try ScanFolderStore.split(entry.boundPath) {
            let root = try ScanFolderStore.shared.requireLocation(.init(id: id, name: ""))
            return path.isEmpty ? root : try PendingWorkMove.sourceURL(path, inbox: root)
        }
        return try PendingWorkMove.sourceURL(entry.boundPath, inbox: WorkFiles.libraryURL().resolvingSymlinksInPath())
    }
}
