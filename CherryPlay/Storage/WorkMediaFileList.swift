import Foundation

/// 只整理已读取的文件快照；筛选和目录导航不访问磁盘，选择汇总不在每行重复计算。
nonisolated struct WorkMediaFileList: Sendable {
    enum Filter: String, CaseIterable, Identifiable, Sendable {
        case all = "所有", audio = "音频", documents = "文档", other = "其他"
        var id: String { rawValue }
        func matches(_ file: WorkMediaUsage.File) -> Bool {
            guard self != .all else { return true }
            let ext = (file.path as NSString).pathExtension.lowercased()
            if ["srt", "vtt", "ass", "ssa", "lrc"].contains(ext) { return self == .audio }
            if file.kind == .audio { return self == .audio }
            if file.kind == .images { return self == .documents }
            if ["pdf", "txt", "md", "json"].contains(ext) { return self == .documents }
            return self == .other
        }
    }
    struct Folder: Sendable {
        let path: String
        var folders: [String] = []
        var files: [WorkMediaUsage.File] = []
        var selectable = Set<String>()
        var count = 0
        var bytes: Int64 = 0
    }
    private let files: [WorkMediaUsage.File]
    private let byPath: [String: WorkMediaUsage.File]
    let retained: Set<String>
    private(set) var filter: Filter = .all
    private(set) var folders: [String: Folder] = [:]
    private(set) var selectedPaths = Set<String>()
    private(set) var selectedBytes: Int64 = 0
    var selectable: Set<String> { folders[""]?.selectable ?? [] }

    init(files: [WorkMediaUsage.File], retained: Set<String>) {
        self.files = files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        self.byPath = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        self.retained = retained
        rebuildFolders()
        refreshSelection()
    }

    mutating func changeFilter(_ filter: Filter) {
        guard self.filter != filter else { return }
        self.filter = filter
        selectedPaths = []
        rebuildFolders()
        refreshSelection()
    }

    mutating func toggleSelection(_ paths: Set<String>) {
        let allowed = paths.intersection(selectable)
        guard !allowed.isEmpty else { return }
        if allowed.isSubset(of: selectedPaths) { selectedPaths.subtract(allowed) }
        else { selectedPaths.formUnion(allowed) }
        refreshSelection()
    }

    func page(in directory: String) -> WorkMediaFilePage {
        var page = WorkMediaFilePage(directory: directory, filter: filter)
        if filter == .all {
            let folder = folders[directory]
            page.folders = (folder?.folders ?? []).compactMap { path in
                guard let child = folders[path] else { return nil }
                return WorkMediaFilePage.Folder(path: path, count: child.count, selectable: child.selectable)
            }
            let direct = folder?.files ?? []
            let paths = Set(direct.map(\.path)).subtracting(retained)
            if !direct.isEmpty { page.groups = [.init(path: directory, files: direct, selectable: paths)] }
        } else {
            var grouped: [String: [WorkMediaUsage.File]] = [:]
            for file in files where filter.matches(file) && (directory.isEmpty || file.path.hasPrefix(directory + "/")) {
                grouped[(file.path as NSString).deletingLastPathComponent, default: []].append(file)
            }
            page.groups = grouped.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { path in
                let found = grouped[path] ?? []
                return .init(path: path, files: found, selectable: Set(found.map(\.path)).subtracting(retained))
            }
        }
        for group in page.groups {
            page.fileCount += group.files.count
            page.selectable.formUnion(group.selectable)
        }
        // 全选针对可见项：可见目录代表自身子树，直属文件各出现一次。
        for folder in page.folders { page.selectable.formUnion(folder.selectable) }
        return page
    }

    private mutating func rebuildFolders() {
        folders = ["": Folder(path: "")]
        var children: [String: Set<String>] = [:]
        for file in files where filter.matches(file) {
            let parts = file.path.split(separator: "/").dropLast()
            var ancestors = [""]
            var parent = ""
            for part in parts {
                let path = parent.isEmpty ? String(part) : parent + "/" + part
                if folders[path] == nil { folders[path] = Folder(path: path) }
                children[parent, default: []].insert(path)
                ancestors.append(path)
                parent = path
            }
            folders[parent]?.files.append(file)
            for path in ancestors {
                folders[path]?.count += 1
                folders[path]?.bytes += file.bytes
                if !retained.contains(file.path) { folders[path]?.selectable.insert(file.path) }
            }
        }
        for (path, values) in children {
            folders[path]?.folders = values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    private mutating func refreshSelection() {
        selectedBytes = selectedPaths.reduce(0) { $0 + (byPath[$1]?.bytes ?? 0) }
    }
}
