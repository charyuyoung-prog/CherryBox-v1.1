import Foundation
import SwiftData

nonisolated enum WorkFileImportError: LocalizedError {
    case folder, collision(String), unsafe
    var errorDescription: String? {
        switch self {
        case .folder: "文件夹名称无效，请使用单个名称，不能包含斜线、冒号或 ..。"
        case .collision(let name): "目标中已有同名文件：\(name)。未覆盖文件，请选择其他目标文件夹。"
        case .unsafe: "不能导入符号链接或作品目录外的路径。"
        }
    }
}

/// 复制新文件后才补建音轨；失败撤回本次副本，不改外部原文件。
@MainActor enum WorkFileImportStore {
    static func importFiles(_ urls: [URL], folder: String, newFolder: String, work: Work, context: ModelContext) async throws {
        let name = newFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.isEmpty || (BackupManifest.safePath(name) && !name.contains("/") && !name.contains(":") && name != "." && name != ".." && !name.hasPrefix(".")) else { throw WorkFileImportError.folder }
        let root = try WorkFiles.url(for: work.mediaDirectory).resolvingSymlinksInPath()
        guard folder.isEmpty || BackupManifest.safePath(folder) else { throw WorkFileImportError.unsafe }
        var destination = root
        for component in folder.split(separator: "/").map(String.init) + (name.isEmpty ? [] : [name]) {
            destination.appendPathComponent(component)
            if FileManager.default.fileExists(atPath: destination.path) {
                let values = try destination.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                guard values.isSymbolicLink != true, values.isDirectory == true else { throw WorkFileImportError.unsafe }
            }
        }
        let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { opened.forEach { $0.stopAccessingSecurityScopedResource() } }
        let copied = try await Task.detached(priority: .userInitiated) {
            let trace = PerformanceTrace.begin(.fileImportCopy, count: urls.count)
            defer { trace.end() }
            let manager = FileManager.default
            // 在目标卷暂存，复制完成前不让新文件参与作品扫描。
            let staging = root.appendingPathComponent(".Import-" + UUID().uuidString)
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? manager.removeItem(at: staging) }
            var staged: [(URL, URL)] = []
            var directoryTargets = Set<URL>()
            var seen = Set<String>()
            for source in urls {
                try Task.checkCancellation()
                let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isSymbolicLink != true else { throw WorkFileImportError.unsafe }
                var files = [source]
                if values.isDirectory == true {
                    files = []
                    directoryTargets.insert(destination.appendingPathComponent(source.lastPathComponent))
                    var failure: Error?
                    guard let enumerator = manager.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles], errorHandler: { _, error in failure = error; return false }) else { throw CocoaError(.fileReadUnknown) }
                    while let file = enumerator.nextObject() as? URL {
                        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
                        guard info.isSymbolicLink != true else { throw WorkFileImportError.unsafe }
                        if info.isRegularFile == true { files.append(file) }
                        if info.isDirectory == true {
                            let relative = source.lastPathComponent + "/" + String(file.path.dropFirst(source.path.count + 1))
                            directoryTargets.insert(destination.appendingPathComponent(relative))
                        }
                    }
                    if let failure { throw failure }
                }
                for file in files {
                    try Task.checkCancellation()
                    let relative = values.isDirectory == true ? source.lastPathComponent + "/" + String(file.path.dropFirst(source.path.count + 1)) : source.lastPathComponent
                    let final = destination.appendingPathComponent(relative)
                    guard seen.insert(final.path).inserted, !manager.fileExists(atPath: final.path) else { throw WorkFileImportError.collision(relative) }
                    let temporary = staging.appendingPathComponent(relative)
                    try manager.createDirectory(at: temporary.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try manager.copyItem(at: file, to: temporary)
                    staged.append((temporary, final))
                }
            }
            var moved: [URL] = []
            var createdDirectories: [URL] = []
            do {
                let targets = directoryTargets.sorted { $0.pathComponents.count < $1.pathComponents.count }
                    + staged.map { $0.1.deletingLastPathComponent() }
                for target in targets {
                    if manager.fileExists(atPath: target.path) {
                        let info = try target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                        guard info.isDirectory == true, info.isSymbolicLink != true else { throw WorkFileImportError.collision(target.lastPathComponent) }
                    }
                    var parent = target
                    var missing: [URL] = []
                    while !manager.fileExists(atPath: parent.path), parent.path.hasPrefix(root.path + "/") {
                        missing.append(parent); parent.deleteLastPathComponent()
                    }
                    for directory in missing.reversed() {
                        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
                        createdDirectories.append(directory)
                    }
                }
                for (temporary, final) in staged {
                    try Task.checkCancellation()
                    try manager.moveItem(at: temporary, to: final); moved.append(final)
                }
                return (moved, createdDirectories)
            } catch {
                for file in moved.reversed() { try? manager.removeItem(at: file) }
                for directory in createdDirectories.reversed() where (try? manager.contentsOfDirectory(atPath: directory.path).isEmpty) == true { try? manager.removeItem(at: directory) }
                throw error
            }
        }.value
        let refreshTrace = PerformanceTrace.begin(.fileImportRefresh, count: copied.0.count)
        defer { refreshTrace.end() }
        let previous = (work.fileCount, work.audioCount, work.overviewArchive)
        do {
            let paths = Set(copied.0.map { String($0.path.dropFirst(root.path.count + 1)) })
            // 字幕和附件导入不重读所有旧音频时长；只对本轮新复制的音频读取。
            let scan = try await TrackStore.scan(relativePath: work.mediaDirectory, durationPaths: paths)
            let scannedTracks = scan.groups.flatMap(\.tracks)
            let added = scannedTracks.filter { paths.contains($0.relativePath) }
            // 沿用用户资料，只更新实际媒体索引和数量；补回原路径不重复累计。
            var archive = WorkMetadataArchive.read(work.overviewArchive) ?? WorkMetadataArchive(scan.overview)
            archive.updateMediaIndex(files: scan.overview.mediaFiles ?? [], durations: scan.overview.mediaAudioDurations ?? [:])
            work.overviewArchive = try archive.encoded()
            work.fileCount = archive.mediaFiles?.count ?? 0
            work.audioCount = scannedTracks.count
            try WorkAudioManagementStore.add(added, to: work, context: context)
            MediaContentChanges.shared.publish(work, kinds: .files(Array(paths)))
        } catch {
            (work.fileCount, work.audioCount, work.overviewArchive) = previous
            for file in copied.0.reversed() { try? FileManager.default.removeItem(at: file) }
            for directory in copied.1.reversed() where (try? FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty) == true { try? FileManager.default.removeItem(at: directory) }
            throw error
        }
    }
}
