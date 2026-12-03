import Foundation
import SwiftData
import AVFoundation

/// 人工对应的原音轨保持 UUID；文件先校验复制，旧媒体保留以支持撤销。
@MainActor enum WorkAudioReplacement {
    nonisolated struct Preview: Sendable {
        let workID: UUID
        let trackID: UUID
        let directory: String
        let archive: Data?
        let identity: WorkSalesIdentity
        let oldPath: String
        let oldDuration: Double?
        let oldFile: WorkRelinkFile?
        let incoming: WorkRelinkFile
        let duration: Double
    }
    struct Receipt {
        let preview: Preview
        let folder: URL
        let oldPosition: Double
        let installed: WorkRelinkFile
    }
    static func prepare(work: Work, trackID: UUID, source: URL, path: String) async throws -> Preview {
        guard !work.isDeleted, work.trashedAt == nil, BackupManifest.mediaPath(work.mediaDirectory), BackupManifest.safePath(path),
              let track = work.localTracks.first(where: { !$0.isDeleted && $0.id == trackID }),
              BackupManifest.safePath(track.relativePath), let identity = WorkSalesIdentityStore.identity(for: work) else { throw WorkRelinkError.changed }
        let id = work.id, directory = work.mediaDirectory, archive = work.overviewArchive
        let oldPath = track.relativePath, oldDuration = track.duration
        let task = Task.detached(priority: .utility) {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let info = try WorkPresentation.overview(directory: source)
            guard WorkSalesIdentity.resolve(fields: info.fields, platform: nil) == identity else { throw WorkRelinkError.changed }
            let usage = try WorkMediaUsage.scan(root: source)
            guard !usage.directoryMissing, usage.skippedLinks == 0,
                  let file = usage.files.first(where: { $0.isPlayableTrack && $0.path == path }) else { throw WorkRelinkError.changed }
            let incoming = try WorkRelinkFile.read(file, target: path, root: source)
            let time = try await AVURLAsset(url: source.appendingPathComponent(path)).load(.duration)
            let duration = CMTimeGetSeconds(time)
            guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let root = try WorkFiles.url(for: directory), current = try WorkMediaUsage.scan(root: root)
            guard !current.directoryMissing, current.skippedLinks == 0 else { throw WorkRelinkError.destination }
            let oldFile = try current.files.first(where: { $0.path == oldPath }).map { try WorkRelinkFile.read($0, target: oldPath, root: root) }
            return Preview(workID: id, trackID: trackID, directory: directory, archive: archive, identity: identity,
                           oldPath: oldPath, oldDuration: oldDuration, oldFile: oldFile, incoming: incoming, duration: duration)
        }
        let preview = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        try Task.checkCancellation()
        _ = try validate(preview, work: work)
        return preview
    }
    private static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }
    private static func validate(_ preview: Preview, work: Work) throws -> Track {
        guard !work.isDeleted, work.trashedAt == nil, work.id == preview.workID, work.mediaDirectory == preview.directory,
              work.overviewArchive == preview.archive, WorkSalesIdentityStore.identity(for: work) == preview.identity,
              let track = work.localTracks.first(where: { !$0.isDeleted && $0.id == preview.trackID }),
              track.relativePath == preview.oldPath, track.duration == preview.oldDuration,
              work.localTracks.filter({ !$0.isDeleted && key($0.relativePath) == key(preview.oldPath) }).count == 1,
              !work.localTracks.contains(where: { !$0.isDeleted && $0.id != track.id && key($0.relativePath) == key(preview.incoming.targetPath) }) else { throw WorkRelinkError.changed }
        return track
    }
    static func replace(_ preview: Preview, source: URL, work: Work, resetPosition: Bool,
                        context: ModelContext, beforeReplacing: () throws -> Void) async throws -> Receipt {
        guard work.modelContext === context else { throw WorkRelinkError.changed }
        _ = try validate(preview, work: work)
        let folder = try WorkFiles.libraryURL().appendingPathComponent("MediaReplacementRecovery/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var retainFolder = false
        defer { if !retainFolder { try? FileManager.default.removeItem(at: folder) } }
        let staged = folder.appendingPathComponent("incoming")
        let task = Task.detached(priority: .userInitiated) {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let info = try WorkPresentation.overview(directory: source)
            guard WorkSalesIdentity.resolve(fields: info.fields, platform: nil) == preview.identity else { throw WorkRelinkError.changed }
            try preview.incoming.copy(from: source, to: staged)
            let root = try WorkFiles.url(for: preview.directory), usage = try WorkMediaUsage.scan(root: root)
            guard !usage.directoryMissing, usage.skippedLinks == 0 else { throw WorkRelinkError.destination }
            let old = usage.files.first(where: { $0.path == preview.oldPath })
            if let snapshot = preview.oldFile {
                guard let old else { throw WorkRelinkError.changed }
                let current = try WorkRelinkFile.read(old, target: old.path, root: root)
                guard current.digest == snapshot.digest, current.bytes == snapshot.bytes, current.modified == snapshot.modified else { throw WorkRelinkError.changed }
            } else if old != nil { throw WorkRelinkError.changed }
        }
        try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        try Task.checkCancellation()
        _ = try validate(preview, work: work)
        let root = try WorkFiles.url(for: preview.directory), usage = try WorkMediaUsage.scan(root: root)
        guard !usage.directoryMissing, usage.skippedLinks == 0 else { throw WorkRelinkError.destination }
        let conflicts = usage.files.filter { key($0.path) == key(preview.incoming.targetPath) }
        guard conflicts.isEmpty || (preview.incoming.targetPath == preview.oldPath && conflicts.count == 1 && conflicts[0].path == preview.oldPath) else { throw WorkRelinkError.destination }
        let target = root.appendingPathComponent(preview.incoming.targetPath), oldURL = root.appendingPathComponent(preview.oldPath)
        let backup = folder.appendingPathComponent("original")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rootPath = try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
        let parentPath = try target.deletingLastPathComponent().resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
        guard let rootPath, let parentPath, parentPath == rootPath || parentPath.hasPrefix(rootPath + "/") else { throw WorkRelinkError.destination }
        try beforeReplacing()
        let track = try validate(preview, work: work)
        if let old = preview.oldFile {
            let values = try oldURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true, values.fileSize.map(Int64.init) == old.bytes,
                  values.contentModificationDate == old.modified else { throw WorkRelinkError.changed }
        } else if FileManager.default.fileExists(atPath: oldURL.path) { throw WorkRelinkError.changed }
        let oldPosition = track.listeningPosition, counts = (work.fileCount, work.audioCount)
        let oldArchive = work.overviewArchive
        // 日志和原文件都保留在本地恢复区，意外退出时原媒体仍可找回。
        let log: [String: String] = ["workID": work.id.uuidString, "trackID": track.id.uuidString, "directory": preview.directory,
                                    "oldPath": preview.oldPath, "newPath": preview.incoming.targetPath,
                                    "oldDuration": preview.oldDuration.map { String($0) } ?? "", "oldPosition": String(oldPosition), "state": "prepared"]
        try JSONEncoder().encode(log).write(to: folder.appendingPathComponent("receipt.json"), options: .atomic)
        var movedOld = false, installedNew = false
        do {
            if preview.oldFile != nil { try FileManager.default.moveItem(at: oldURL, to: backup); movedOld = true }
            try FileManager.default.moveItem(at: staged, to: target); installedNew = true
            track.relativePath = preview.incoming.targetPath; track.duration = preview.duration
            track.listeningPosition = resetPosition ? 0 : (oldPosition.isFinite ? min(max(0, oldPosition), preview.duration) : 0)
            let current = try WorkMediaUsage.scan(root: root)
            work.fileCount = current.files.count; work.audioCount = current.files.count(where: \.isPlayableTrack)
            if var archive = WorkMetadataArchive.read(oldArchive) {
                archive.updateMediaIndex(files: current.files.map(\.path), durations: [preview.incoming.targetPath: preview.duration])
                work.overviewArchive = try archive.encoded()
            }
            try context.save()
        } catch {
            work.overviewArchive = oldArchive
            track.relativePath = preview.oldPath; track.duration = preview.oldDuration; track.listeningPosition = oldPosition
            (work.fileCount, work.audioCount) = counts
            do {
                if installedNew { try FileManager.default.moveItem(at: target, to: staged) }
                if movedOld { try FileManager.default.moveItem(at: backup, to: oldURL) }
            } catch {
                retainFolder = true
                throw AudioReplacementError.recovery(folder.path)
            }
            throw error
        }
        retainFolder = true
        // 保存成功后没有可失败的关键步骤；实际摘要已由暂存复制校验。
        let values = try? target.resourceValues(forKeys: [.contentModificationDateKey])
        let installed = WorkRelinkFile(sourcePath: preview.incoming.targetPath, targetPath: preview.incoming.targetPath,
                                       bytes: preview.incoming.bytes, modified: values?.contentModificationDate, digest: preview.incoming.digest)
        syncIndex(workID: work.id, remove: preview.oldPath, file: installed)
        var completedLog = log; completedLog["state"] = "saved"
        try? JSONEncoder().encode(completedLog).write(to: folder.appendingPathComponent("receipt.json"), options: .atomic)
        return Receipt(preview: preview, folder: folder, oldPosition: oldPosition, installed: installed)
    }

    static func undo(_ receipt: Receipt, work: Work, context: ModelContext, beforeRestoring: () throws -> Void) async throws {
        let p = receipt.preview
        func track() throws -> Track {
            guard work.modelContext === context, !work.isDeleted, work.trashedAt == nil,
                  work.id == p.workID, work.mediaDirectory == p.directory, work.overviewArchive == p.archive,
                  WorkSalesIdentityStore.identity(for: work) == p.identity,
                  let track = work.localTracks.first(where: { !$0.isDeleted && $0.id == p.trackID }),
                  track.relativePath == p.incoming.targetPath, track.duration == p.duration,
                  !work.localTracks.contains(where: { !$0.isDeleted && $0.id != p.trackID && key($0.relativePath) == key(p.oldPath) }) else { throw WorkRelinkError.changed }
            return track
        }
        _ = try track()
        let root = try WorkFiles.url(for: p.directory)
        let target = root.appendingPathComponent(p.incoming.targetPath), original = root.appendingPathComponent(p.oldPath)
        let backup = receipt.folder.appendingPathComponent("original"), removed = receipt.folder.appendingPathComponent("replaced")
        let task = Task.detached(priority: .utility) {
            let usage = try WorkMediaUsage.scan(root: root)
            guard !usage.directoryMissing, usage.skippedLinks == 0,
                  let file = usage.files.first(where: { $0.path == p.incoming.targetPath }) else { throw WorkRelinkError.changed }
            let current = try WorkRelinkFile.read(file, target: file.path, root: root)
            guard current.digest == receipt.installed.digest, current.bytes == receipt.installed.bytes else { throw WorkRelinkError.changed }
            if let old = p.oldFile {
                let values = try backup.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let file = WorkMediaUsage.File(path: "original", kind: .audio, bytes: Int64(values.fileSize ?? -1), modified: values.contentModificationDate)
                let saved = try WorkRelinkFile.read(file, target: "original", root: receipt.folder)
                guard saved.digest == old.digest else { throw WorkRelinkError.changed }
            }
        }
        try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        try Task.checkCancellation()
        _ = try track()
        let currentUsage = try WorkMediaUsage.scan(root: root)
        guard !currentUsage.directoryMissing, currentUsage.skippedLinks == 0 else { throw WorkRelinkError.destination }
        let currentValues = try target.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard currentValues.fileSize.map(Int64.init) == receipt.installed.bytes else { throw WorkRelinkError.changed }
        if p.oldPath != p.incoming.targetPath, FileManager.default.fileExists(atPath: original.path) { throw WorkRelinkError.destination }
        try beforeRestoring()
        let record = try track(), currentPosition = recordPosition(work, id: p.trackID)
        let counts = (work.fileCount, work.audioCount)
        let oldArchive = work.overviewArchive
        var movedNew = false, restoredOld = false
        do {
            try FileManager.default.moveItem(at: target, to: removed); movedNew = true
            if p.oldFile != nil { try FileManager.default.moveItem(at: backup, to: original); restoredOld = true }
            record.relativePath = p.oldPath; record.duration = p.oldDuration; record.listeningPosition = receipt.oldPosition
            let usage = try WorkMediaUsage.scan(root: root)
            work.fileCount = usage.files.count; work.audioCount = usage.files.count(where: \.isPlayableTrack)
            if var archive = WorkMetadataArchive.read(oldArchive) {
                archive.updateMediaIndex(files: usage.files.map(\.path), durations: p.oldDuration.map { [p.oldPath: $0] } ?? [:])
                work.overviewArchive = try archive.encoded()
            }
            try context.save()
        } catch {
            work.overviewArchive = oldArchive
            record.relativePath = p.incoming.targetPath; record.duration = p.duration; record.listeningPosition = currentPosition
            (work.fileCount, work.audioCount) = counts
            do {
                if restoredOld { try FileManager.default.moveItem(at: original, to: backup) }
                if movedNew { try FileManager.default.moveItem(at: removed, to: target) }
            } catch { throw AudioReplacementError.recovery(receipt.folder.path) }
            throw error
        }
        syncIndex(workID: work.id, remove: p.incoming.targetPath, file: p.oldFile)
    }
    private static func syncIndex(workID: UUID, remove: String, file: WorkRelinkFile?) {
        // 检查缓存写失败仍可重建，不影响已保存的文件和音轨。
        do {
            let url = try LibraryInventoryScan.indexURL(workID)
            var stamps = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([LibraryInventoryScan.Stamp].self, from: $0) } ?? []
            stamps.removeAll { $0.path == remove || $0.path == file?.targetPath }
            if let file { stamps.append(LibraryInventoryScan.Stamp(path: file.targetPath, bytes: file.bytes, modified: file.modified)) }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(stamps).write(to: url, options: .atomic)
        } catch { }
    }
    private static func recordPosition(_ work: Work, id: UUID) -> Double {
        work.localTracks.first(where: { $0.id == id })?.listeningPosition ?? 0
    }

}
nonisolated enum AudioReplacementError: LocalizedError {
    case recovery(String)
    var errorDescription: String? {
        switch self { case .recovery(let path): "文件回退未全部完成，原媒体和恢复记录保留在：\n" + path }
    }
}
