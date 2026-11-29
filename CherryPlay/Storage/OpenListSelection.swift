import Foundation
import Observation
import SwiftData

/// 选择与目录导航独立；最近一层规则优先，支持整文件夹选中后排除单个文件。
@MainActor @Observable final class OpenListSelection {
    struct Rule { let entry: OpenListEntry; let selected: Bool }
    private(set) var rules: [String: Rule] = [:]
    var count: Int { rules.values.filter(\.selected).count }
    func contains(_ entry: OpenListEntry) -> Bool {
        rules.values.filter { entry.path.starts(with: $0.entry.path) }
            .max { $0.entry.path.count < $1.entry.path.count }?.selected ?? false
    }
    func mixed(_ entry: OpenListEntry) -> Bool {
        rules.values.contains { $0.entry.path != entry.path && $0.entry.path.starts(with: entry.path) && $0.selected != contains(entry) }
    }
    func toggle(_ entry: OpenListEntry) {
        let value = !contains(entry)
        rules = rules.filter { !$0.value.entry.path.starts(with: entry.path) }
        rules[entry.id] = Rule(entry: entry, selected: value)
    }
    func clear() { rules.removeAll() }
    func select(_ entries: [OpenListEntry]) {
        for entry in entries where !contains(entry) { toggle(entry) }
    }
    func files(client: OpenListClient) async throws -> [OpenListEntry] {
        let snapshot = Array(rules.values)
        func includes(_ entry: OpenListEntry) -> Bool {
            snapshot.filter { entry.path.starts(with: $0.entry.path) }.max { $0.entry.path.count < $1.entry.path.count }?.selected ?? false
        }
        let selected = snapshot.filter(\.selected).map(\.entry)
        let roots = selected.filter { entry in !selected.contains { $0.path != entry.path && entry.path.starts(with: $0.path) } }
        var result: [OpenListEntry] = []; var count = 0
        func collect(_ entry: OpenListEntry, depth: Int) async throws {
            try Task.checkCancellation(); count += 1
            guard depth <= 16, count <= 20000 else { throw OpenListError.responseTooLarge }
            if entry.isDirectory {
                if includes(entry) || selected.contains(where: { $0.path.starts(with: entry.path) }) {
                    for child in try await client.list(path: entry.path) where !child.name.hasPrefix(".") && child.name != "__MACOSX" {
                        try await collect(child, depth: depth + 1)
                    }
                }
            } else if includes(entry) { result.append(entry) }
        }
        for entry in roots { try await collect(entry, depth: 0) }
        return result.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
}

@MainActor enum OpenListSelectedDownload {
    static func run(selection: OpenListSelection, connection: OpenListConnection, source: OpenListSource,
                    work: Work, context: ModelContext,
                    progress: @escaping (String) -> Void) async throws {
        let client = OpenListClient(connection: connection)
        progress("正在检查选择范围…")
        let files = try await selection.files(client: client)
        guard !files.isEmpty, files.allSatisfy({ $0.path.starts(with: source.folder) && $0.path.count > source.folder.count }) else { throw OpenListError.missing }
        var total: Int64 = 0
        for file in files {
            let sum = total.addingReportingOverflow(file.size)
            guard !sum.overflow else { throw OpenListError.responseTooLarge }; total = sum.partialValue
        }
        let manager = FileManager.default
        let cache = try manager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let capacity = try cache.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        // 导入已有原生流程会在同卷暂存一份；预留两倍空间，整批完整后再接入。
        if let capacity, total > max(0, capacity - 100 * 1024 * 1024) / 2 { throw CocoaError(.fileWriteOutOfSpace) }
        let stage = cache.appendingPathComponent("OpenListSelection-" + UUID().uuidString)
        try manager.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: stage) }
        for (index, file) in files.enumerated() {
            progress("正在下载 \(index + 1)/\(files.count) · \(file.name)")
            let target = file.path.dropFirst(source.folder.count).reduce(stage) { $0.appendingPathComponent($1) }
            try await client.download(file, to: target)
        }
        try Task.checkCancellation()
        guard OpenListSource.read(work.openListSource) == source else { throw WorkRelinkError.changed }
        let previous = work.mediaDirectory
        let allocated = previous.isEmpty
        if allocated {
            work.mediaDirectory = "Media/" + UUID().uuidString
            try manager.createDirectory(at: WorkFiles.url(for: work.mediaDirectory), withIntermediateDirectories: true)
        }
        do {
            progress("下载完成，正在接入本作品的本地媒体…")
            let children = try manager.contentsOfDirectory(at: stage, includingPropertiesForKeys: nil)
            try await WorkFileImportStore.importFiles(children, folder: "", newFolder: "", work: work, context: context)
            // 下载不改变作品正在查看的来源，也不主动切换播放。
        } catch {
            if allocated {
                let directory = try? WorkFiles.url(for: work.mediaDirectory)
                work.mediaDirectory = previous
                if let directory { try? manager.removeItem(at: directory) }
            }
            throw error
        }
    }
}
