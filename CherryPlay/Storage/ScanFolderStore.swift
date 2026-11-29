import Foundation

/// 一个当前扫描位置；旧来源继续保留访问凭据。路径读取只查内存，不在绘制时解析书签。
nonisolated final class ScanFolderStore: @unchecked Sendable {
    static let shared = ScanFolderStore()
    static let prefix = ".linked/"
    struct Selection: Sendable, Equatable {
        let id: UUID?
        let name: String
        var isDefault: Bool { id == nil }
        static let defaultFolder = Selection(id: nil, name: "文件 → 我的 iPhone → CherryBox → 资料库")
        func binding(_ path: String) -> String { id.map { ScanFolderStore.prefix + $0.uuidString + (path.isEmpty ? "" : "/" + path) } ?? path }
    }
    struct Change: Sendable {
        let selection: Selection
        let changedRoots: Set<UUID>
    }
    private struct Identity: Codable, Equatable {
        let device: UInt64
        let node: UInt64
        init(_ url: URL) throws {
            let values = try FileManager.default.attributesOfItem(atPath: url.path)
            guard values[.type] as? FileAttributeType == .typeDirectory,
                  let device = values[.systemNumber] as? NSNumber,
                  let node = values[.systemFileNumber] as? NSNumber else { throw FolderError.unavailable }
            self.device = device.uint64Value; self.node = node.uint64Value
        }
    }
    private struct Root: Codable {
        let id: UUID
        let name: String
        var bookmark: Data
        let identity: Identity
    }
    private struct Catalog: Codable {
        var version = 1
        var selected: UUID?
        var roots: [Root] = []
    }
    private struct Access {
        let url: URL
        let location: URL
        let started: Bool
        func close() { if started { url.stopAccessingSecurityScopedResource() } }
    }
    enum FolderError: LocalizedError {
        case unavailable, damaged, alreadyLinked
        var errorDescription: String? {
            switch self {
            case .unavailable: "扫描文件夹暂时无法访问。请重新选择原文件夹；档案与收听记录已保留。"
            case .damaged: "文件夹关联记录无法读取。请保留现有资料以便核对；未覆盖记录或改动源文件。"
            case .alreadyLinked: "这个文件夹已经关联故事，请在故事页核对原关联；本次不重复建档。"
            }
        }
    }
    private let file: URL
    private let operation = NSLock()
    private let state = NSLock()
    private var catalog = Catalog()
    private var accesses: [UUID: Access] = [:]
    private var initialized = false
    private var failed = false
    #if DEBUG
    struct Counts: Equatable, Sendable {
        var catalogLoads = 0
        var bookmarkResolutions = 0
        var bookmarkCreations = 0
        var saves = 0
    }
    private var counts = Counts()
    var debugCounts: Counts { state.withLock { counts } }
    #endif

    init(file: URL = WorkFiles.privateLibraryLocation().appendingPathComponent("Database/ScanFolders-v1.json")) { self.file = file }
    deinit { for access in accesses.values { access.close() } }

    /// 启动／明确准备事件调用，磁盘和书签操作在后台完成。损坏记录不回退为空设置。
    func prepare() throws {
        try operation.withLock {
            if state.withLock({ initialized }) {
                if state.withLock({ failed }) { throw FolderError.damaged }
                return
            }
            do {
                #if DEBUG
                state.withLock { counts.catalogLoads += 1 }
                #endif
                let input: Catalog
                if FileManager.default.fileExists(atPath: file.path) {
                    let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                    guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) <= 4 * 1024 * 1024 else { throw FolderError.damaged }
                    input = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
                } else { input = Catalog() }
                guard input.version == 1, input.roots.count <= 256,
                      Set(input.roots.map(\.id)).count == input.roots.count,
                      input.selected == nil || input.roots.contains(where: { $0.id == input.selected }) else { throw FolderError.damaged }
                var resolved: [UUID: Access] = [:]
                for root in input.roots {
                    var stale = false
                    #if DEBUG
                    state.withLock { counts.bookmarkResolutions += 1 }
                    #endif
                    guard let url = try? URL(resolvingBookmarkData: root.bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
                    let started = url.startAccessingSecurityScopedResource()
                    let access = Access(url: url, location: url.resolvingSymlinksInPath(), started: started)
                    // 路径上的同名新目录不能冒充原来源；失联只影响媒体可用性。
                    guard let identity = try? Identity(url), identity == root.identity else { access.close(); continue }
                    resolved[root.id] = access
                }
                state.withLock { catalog = input; accesses = resolved; initialized = true }
            } catch {
                state.withLock { initialized = true; failed = true }
                throw FolderError.damaged
            }
        }
    }
    func current() throws -> Selection {
        try state.withLock {
            guard initialized, !failed else { throw FolderError.damaged }
            guard let id = catalog.selected else { return .defaultFolder }
            guard let root = catalog.roots.first(where: { $0.id == id }) else { throw FolderError.damaged }
            return Selection(id: id, name: root.name)
        }
    }
    func reset() throws {
        try operation.withLock {
            try persist(Catalog())
            let previous = state.withLock { () -> [Access] in
                let previous = Array(accesses.values)
                catalog = Catalog(); accesses = [:]; initialized = true; failed = false
                return previous
            }
            for access in previous { access.close() }
        }
    }
    /// 明确选择事件才保存；保存失败、取消均不改变当前位置或旧访问凭据。
    func select(_ url: URL?) throws -> Selection { try choose(url).selection }
    func choose(_ url: URL?, selecting: Bool = true) throws -> Change {
        try prepare()
        return try operation.withLock {
            try Task.checkCancellation()
            var next = state.withLock { catalog }
            guard let url else {
                next.selected = nil
                try persist(next)
                state.withLock { catalog = next }
                return Change(selection: .defaultFolder, changedRoots: [])
            }
            let opened = url.startAccessingSecurityScopedResource()
            var retained = false
            defer { if opened && !retained { url.stopAccessingSecurityScopedResource() } }
            let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw FolderError.unavailable }
            let canonical = try WorkFiles.canonicalDirectory(url)
            // 自有默认目录没有另一份根身份，避免同一位置产生两套路径。
            if canonical.path == WorkFiles.visibleLibraryLocation().resolvingSymlinksInPath().path {
                next.selected = nil; try persist(next)
                state.withLock { catalog = next }
                return Change(selection: .defaultFolder, changedRoots: [])
            }
            _ = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            let identity = try Identity(url)
            #if DEBUG
            state.withLock { counts.bookmarkCreations += 1 }
            #endif
            let bookmark = try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
            let known = next.roots.first { $0.identity == identity }
            let id = known?.id ?? UUID()
            let record = Root(id: id, name: url.lastPathComponent, bookmark: bookmark, identity: identity)
            if let index = next.roots.firstIndex(where: { $0.id == id }) { next.roots[index] = record }
            else { guard next.roots.count < 256 else { throw FolderError.unavailable }; next.roots.append(record) }
            if selecting { next.selected = id }
            try Task.checkCancellation()
            try persist(next)
            let update = state.withLock { () -> ([Access], Set<UUID>) in
                let replaced = accesses.filter { $0.key == id || $0.value.location.path == canonical.path }
                var changed = Set(replaced.filter { $0.key != id || $0.value.location.path != canonical.path }.keys)
                if accesses[id] == nil { changed.insert(id) }
                for key in replaced.keys { accesses.removeValue(forKey: key) }
                accesses[id] = Access(url: url, location: canonical, started: opened)
                catalog = next
                return (Array(replaced.values), changed)
            }
            retained = true
            for old in update.0 { old.close() }
            return Change(selection: Selection(id: id, name: record.name), changedRoots: update.1)
        }
    }
    private func persist(_ value: Catalog) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
        #if DEBUG
        state.withLock { counts.saves += 1 }
        #endif
    }
    /// 只查内存。旧根不可用时返回独立缺失位置供档案展示，不回退到当前扫描目录。
    func location(_ id: UUID) -> URL {
        state.withLock { accesses[id]?.location }
            ?? WorkFiles.privateLibraryLocation().appendingPathComponent("UnavailableSources/" + id.uuidString)
    }
    func requireLocation(_ selection: Selection) throws -> URL {
        try operation.withLock {
            guard let id = selection.id else { return try WorkFiles.libraryURL() }
            guard let access = state.withLock({ accesses[id] }) else { throw FolderError.unavailable }
            guard (try? Identity(access.url)) == state.withLock({ catalog.roots.first { $0.id == id }?.identity }) else {
                let previous = state.withLock { accesses.removeValue(forKey: id) }
                previous?.close()
                throw FolderError.unavailable
            }
            return access.location
        }
    }
    /// 明确关联时检查目录所有权；只用已准备根的位置生成可查询的来源别名。
    func bindingAliases(for directory: URL) -> Set<String> {
        let path = directory.path
        let own = WorkFiles.visibleLibraryLocation().resolvingSymlinksInPath().path
        let roots = state.withLock { accesses.map { ($0.key, $0.value.location.path) } }
        var result: Set<String> = []
        if path.hasPrefix(own + "/") { result.insert(String(path.dropFirst(own.count + 1))) }
        for (id, base) in roots {
            if path == base || path.hasPrefix(base + "/") {
                let child = path == base ? "" : String(path.dropFirst(base.count + 1))
                result.insert(Selection(id: id, name: "").binding(child))
            } else if base.hasPrefix(path + "/") {
                // 所选父目录包含另一个已注册根；也要核对那个根及其子故事的所有权。
                result.insert(Selection(id: id, name: "").binding(""))
            }
        }
        return result.filter { !$0.isEmpty }
    }
    static func split(_ path: String) throws -> (UUID, String)? {
        guard path.hasPrefix(prefix) else { return nil }
        let parts = path.dropFirst(prefix.count).split(separator: "/", maxSplits: 1).map(String.init)
        guard let first = parts.first, let id = UUID(uuidString: first), parts.count <= 2,
              parts.count == 1 || BackupManifest.safePath(parts[1]) else { throw CocoaError(.fileReadInvalidFileName) }
        return (id, parts.count == 1 ? "" : parts[1])
    }
}
