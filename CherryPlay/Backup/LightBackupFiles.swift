import Foundation
import CryptoKit

nonisolated struct LightBackupFileReceipt: Sendable {
    var workCounts: [UUID: (Int, Int)] = [:]
    var workMediaFiles: [UUID: [String]] = [:]
    var installed: [URL] = []
    var replaced: [(URL, URL)] = []
    var directories: [URL] = []
    func undo() throws {
        for url in installed.reversed() { try FileManager.default.removeItem(at: url) }
        for (backup, target) in replaced.reversed() { try FileManager.default.moveItem(at: backup, to: target) }
        for url in directories.reversed() where (try? FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty) == true { try FileManager.default.removeItem(at: url) }
    }
}
nonisolated enum LightBackupFiles {
    static func install(_ plan: LightBackupRestore.Plan, prepared: PreparedBackup, library: URL, progress: Progress) throws -> LightBackupFileReceipt {
        guard try LightBackupRestore.imageStates(plan.manifest, directories: plan.imageDirectories) == plan.fileStates else { throw BackupError.conflict }
        var receipt = LightBackupFileReceipt()
        let rollback = prepared.directory.appendingPathComponent("imageRollback/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: rollback, withIntermediateDirectories: true)
        func makeDirectory(_ url: URL) throws {
            if FileManager.default.fileExists(atPath: url.path) {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else { throw BackupError.unsafePath }; return
            }
            try makeDirectory(url.deletingLastPathComponent())
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false); receipt.directories.append(url)
        }
        do {
            let targets = try LightBackupRestore.imageTargets(plan.manifest, directories: plan.imageDirectories)
            for (index, pair) in targets.enumerated() {
                try BackupArchive.check(progress)
                let (archivePath, target) = pair
                try makeDirectory(target.deletingLastPathComponent())
                let source = try BackupArchive.safeURL(plan.sourcePaths[archivePath] ?? archivePath, in: prepared.directory)
                let staged = rollback.appendingPathComponent("install-\(index)")
                try FileManager.default.copyItem(at: source, to: staged)
                if FileManager.default.fileExists(atPath: target.path) {
                    let usage = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard usage.isRegularFile == true, usage.isSymbolicLink != true else { throw BackupError.unsafePath }
                    let saved = rollback.appendingPathComponent(String(index))
                    try FileManager.default.moveItem(at: target, to: saved); receipt.replaced.append((saved, target))
                }
                try FileManager.default.moveItem(at: staged, to: target); receipt.installed.append(target)
            }
            var updatedIndexes = Set<URL>()
            for work in plan.manifest.works {
                if plan.scoped {
                    guard plan.imageDirectories[work.id] != nil else { continue }
                } else if plan.destinations[work.id]?.isEmpty != false {
                    receipt.workCounts[work.id] = (0, 0); receipt.workMediaFiles[work.id] = []; continue
                }
                if let imageDirectory = plan.imageDirectories[work.id] {
                    // 旧图片索引和图片使用同一恢复事务。
                    let indexURL = try ArchiveAssets.indexFile(directory: imageDirectory)
                    let firstUpdate = updatedIndexes.insert(indexURL).inserted
                    let staged = rollback.appendingPathComponent("index-" + work.id.uuidString)
                    let existed = firstUpdate && FileManager.default.fileExists(atPath: indexURL.path)
                    if existed { try FileManager.default.copyItem(at: indexURL, to: staged) }
                    try ArchiveAssets.capture(directory: imageDirectory, source: ArchiveAssets.root().appendingPathComponent(imageDirectory))
                    if firstUpdate, FileManager.default.fileExists(atPath: indexURL.path) { receipt.installed.append(indexURL) }
                    if existed { receipt.replaced.append((staged, indexURL)) }
                }
                if plan.scoped { continue }
                guard let path = plan.destinations[work.id], !path.isEmpty else {
                    receipt.workCounts[work.id] = (0, 0); receipt.workMediaFiles[work.id] = []; continue
                }
                let root: URL
                if BackupManifest.mediaPath(path) {
                    root = try BackupArchive.safeURL(path, in: library)
                    if plan.manifest.version < 4 { try makeDirectory(root) }
                } else {
                    guard let accessible = try? WorkFiles.scanURL(for: path) else {
                        receipt.workCounts[work.id] = (0, 0); receipt.workMediaFiles[work.id] = []; continue
                    }
                    root = accessible
                }
                let usage = try WorkMediaUsage.scan(root: root)
                guard usage.skippedLinks == 0 else { throw BackupError.unsafePath }
                receipt.workCounts[work.id] = (usage.files.count, usage.files.count(where: \.isPlayableTrack))
                receipt.workMediaFiles[work.id] = usage.files.map(\.path)
            }
            try BackupArchive.check(progress)
            return receipt
        } catch {
            do { try receipt.undo() }
            catch { throw LightBackupRestoreError.recovery(prepared.directory.path) }
            throw error
        }
    }
}
nonisolated enum LightBackupRestoreError: LocalizedError {
    case recovery(String)
    var errorDescription: String? {
        switch self { case .recovery(let path): "恢复未完成，图片回退材料已保留，请勿清理此目录：\n" + path }
    }
}
