import Foundation
import SwiftData
import CryptoKit
import ZIPFoundation

/// 通用 ZIP，原文件保留相对目录；并附当前资料、独立档案记录和逐文件 SHA256。
nonisolated enum WorkCompleteExport {
    @MainActor static func snapshot(work: Work, context: ModelContext) throws -> BackupManifest {
        var snapshot = try BackupLibrary.snapshot(context, includePersonEntries: true)
        guard let record = snapshot.works.first(where: { $0.id == work.id }) else { throw BackupError.invalid }
        snapshot.works = [record]; snapshot.workLists = []; snapshot.trackCollections = []
        let profiles = snapshot.pickProfiles ?? []
        var IDs = Set(profiles.filter { $0.linkedWorkIDs.contains(work.id) }.map(\.catalogID))
        var pending = Array(IDs)
        while let id = pending.popLast() {
            if let target = profiles.first(where: { $0.catalogID == id })?.mergedIntoCatalogID, IDs.insert(target).inserted { pending.append(target) }
        }
        snapshot.pickProfiles = profiles.filter { IDs.contains($0.catalogID) }.map { profile in
            var copy = profile
            copy.linkedWorkIDs = profile.linkedWorkIDs.filter { $0 == work.id }
            if copy.sourceWorkID != work.id { copy.sourceWorkID = nil }
            return copy
        }
        snapshot.preferences = BackupPreferences(booleans: [:], strings: [:])
        snapshot.version = 4; snapshot.kind = "lightweight"; snapshot.archivesPersonEntries = true
        snapshot.singleWorkExport = work.id
        return snapshot
    }

    struct FileDigest: Codable { let path: String; let bytes: Int64; let sha256: String }
    static func write(root: URL?, directory: URL, record: Data, metadata: String, archiveBackup: URL? = nil, progress: Progress, archiveOnly: Bool = false) throws -> URL {
        let manager = FileManager.default
        var failure: Error?
        var files: [(URL, String, Int64, Date?)] = []; var folders: [String] = []; var total: Int64 = 0
        if !archiveOnly, let root, manager.fileExists(atPath: root.path) {
            let rootInfo = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard rootInfo.isDirectory == true, rootInfo.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
            guard let rootPath = try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath else { throw CocoaError(.fileReadInvalidFileName) }
            let canonical = URL(fileURLWithPath: rootPath, isDirectory: true)
            let destination = directory.resolvingSymlinksInPath().path
            guard destination != canonical.path, !destination.hasPrefix(canonical.path + "/") else { throw BackupError.unsafePath }
            guard let walk = manager.enumerator(at: canonical, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey], errorHandler: { _, error in failure = error; return false }) else { throw CocoaError(.fileReadUnknown) }
            for case let url as URL in walk {
                try BackupArchive.check(progress)
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
                guard info.isSymbolicLink != true, let filePath = try url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath, filePath.hasPrefix(rootPath + "/") else { throw CocoaError(.fileReadInvalidFileName) }
                let path = String(filePath.dropFirst(rootPath.count + 1))
                guard BackupManifest.safePath(path) else { throw BackupError.unsafePath }
                if info.isDirectory == true { folders.append(path) }
                else {
                    guard info.isRegularFile == true, let size = info.fileSize else { throw CocoaError(.fileReadUnknown) }
                    total = try BackupArchive.checkedSum([total, Int64(size)])
                    files.append((url, "原文件/" + path, Int64(size), info.contentModificationDate))
                }
            }
        }
        let originalCount = files.count
        if let archiveBackup {
            let info = try archiveBackup.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize else { throw BackupError.incomplete }
            total = try BackupArchive.checkedSum([total, Int64(size)])
            files.append((archiveBackup, "档案备份.zip", Int64(size), info.contentModificationDate))
        }
        if let failure { throw failure }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let capacity = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let important = capacity.volumeAvailableCapacityForImportantUsage
        let available = (important ?? 0) > 0 ? important : capacity.volumeAvailableCapacity.map(Int64.init)
        if let available, total > max(0, available - 20 * 1024 * 1024) { throw CocoaError(.fileWriteOutOfSpace) }
        let output = directory.appendingPathComponent("完整作品.zip")
        var finished = false
        defer { if !finished { try? manager.removeItem(at: output) } }
        let zip = try Archive(url: output, accessMode: .create)
        func add(_ name: String, _ data: Data) throws {
            try zip.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .none) { offset, count in
                if progress.isCancelled { throw CancellationError() }
                return data.subdata(in: Int(offset)..<(Int(offset) + count))
            }
        }
        var digests: [FileDigest] = []
        for path in folders.sorted() { try zip.addEntry(with: "原文件/" + path + "/", type: .directory, uncompressedSize: Int64(0)) { _, _ in Data() } }
        for (url, path, size, modified) in files.sorted(by: { $0.1 < $1.1 }) {
            if progress.isCancelled { throw CancellationError() }
            let input = try FileHandle(forReadingFrom: url); defer { try? input.close() }
            var digest = SHA256(); var read: Int64 = 0
            try zip.addEntry(with: path, type: .file, uncompressedSize: size, compressionMethod: .none, bufferSize: 1024 * 1024) { offset, count in
                if progress.isCancelled { throw CancellationError() }
                guard offset == read else { throw CocoaError(.fileReadUnknown) }
                let data = try input.read(upToCount: count) ?? Data()
                guard data.count == count else { throw CocoaError(.fileReadCorruptFile) }
                digest.update(data: data); read += Int64(data.count); return data
            }
            let after = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            guard read == size, after.fileSize.map(Int64.init) == size, after.contentModificationDate == modified,
                  try input.read(upToCount: 1)?.isEmpty != false else { throw CocoaError(.fileReadCorruptFile) }
            digests.append(FileDigest(path: path, bytes: size, sha256: digest.finalize().map { String(format: "%02x", $0) }.joined()))
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try add("当前整理资料.md", Data(metadata.utf8))
        try add("作品档案.json", record)
        try add("文件校验.json", encoder.encode(digests))
        try add("导出说明.txt", Data((archiveOnly ? "当前整理资料.md 和作品档案.json 保存本作品的整理资料。档案备份.zip 包含本作品及关联人物的档案与采用图片，可恢复到空资料库。本包只收录档案。\n" : "本次收集 \(originalCount) 个实际可读的原文件。原文件目录保留源目录结构；缺失或未下载的文件无法附带。当前整理资料.md 和作品档案.json 保存本故事的整理记录，包含隐藏音轨。档案备份.zip 保存本故事及关联人物的档案与采用图片。内层包仅支持恢复到空资料库；已有资料库会拒绝导入此单作品包。文件校验.json 包含原文件与内层包的 SHA256。\n").utf8))
        if progress.isCancelled { throw CancellationError() }
        finished = true; return output
    }
}
