import Foundation
import SwiftData

/// 补回缺失音频或追加明确选中的新音轨；旧音轨身份、进度与关系不改写。
@MainActor enum WorkRelinkStore {
    static func restore(_ review: WorkRelinkReview, source: URL, work: Work, expectedArchive: Data?,
                        directory: String, expectedIdentity: WorkSalesIdentity? = nil,
                        addingExtraPaths: Set<String> = [], restoreMissing: Bool = true,
                        sourceConfirmed: Bool = false, in context: ModelContext) async throws -> Int {
        guard !review.requiresSourceConfirmation || sourceConfirmed else { throw WorkRelinkError.changed }
        let workID = work.id
        try validate(review, work: work, id: workID, directory: directory, archive: expectedArchive)
        if let expectedIdentity, WorkSalesIdentityStore.identity(for: work) != expectedIdentity { throw WorkRelinkError.changed }
        let extra = review.extraTracks.filter { addingExtraPaths.contains($0.id) }
        guard extra.count == addingExtraPaths.count, extra.allSatisfy(\.canAdd) else { throw WorkRelinkError.changed }
        let files = restoreMissing ? review.rows.filter { $0.isCandidate && !$0.wasAvailable }.flatMap(\.files) : []
        guard !files.isEmpty || !extra.isEmpty,
              Set(files.map(\.targetPath)).count == files.count,
              files.allSatisfy({ BackupManifest.safePath($0.targetPath) && BackupManifest.safePath($0.sourcePath) }) else { throw WorkRelinkError.changed }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("CherryPlayRelinking-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let worker = Task.detached(priority: .userInitiated) {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let sourceUsage = try WorkMediaUsage.scan(root: source)
            guard !sourceUsage.directoryMissing, sourceUsage.skippedLinks == 0 else { throw WorkRelinkError.changed }
            let sourceInfo = try WorkRelinkReview.sourceOverview(source, preview: review.sourcePreview)
            guard try WorkMetadataArchive(sourceInfo).encoded() == review.sourceArchive else { throw WorkRelinkError.changed }
            var selected = files
            // 新音轨没有旧进度身份；仅对明确选中的文件取摘要，不预读全部额外音频。
            for item in extra {
                try Task.checkCancellation()
                selected.append(try WorkRelinkFile.read(item.audio, target: item.audio.path, root: source))
                if let subtitle = item.subtitle { selected.append(try WorkRelinkFile.read(subtitle, target: subtitle.path, root: source)) }
            }
            var unique: [WorkRelinkFile] = []
            for file in selected {
                if let previous = unique.first(where: { $0.targetPath.precomposedStringWithCanonicalMapping.lowercased() == file.targetPath.precomposedStringWithCanonicalMapping.lowercased() }) {
                    guard previous.sourcePath == file.sourcePath, previous.digest == file.digest else { throw WorkRelinkError.changed }
                } else { unique.append(file) }
            }
            selected = unique
            guard selected.allSatisfy({ BackupManifest.safePath($0.targetPath) && BackupManifest.safePath($0.sourcePath) }) else { throw WorkRelinkError.changed }
            for (index, file) in selected.enumerated() {
                try Task.checkCancellation()
                try file.copy(from: source, to: staging.appendingPathComponent(String(index)))
            }
            return selected
        }
        let selected = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        try validate(review, work: work, id: workID, directory: directory, archive: expectedArchive)
        if let expectedIdentity, WorkSalesIdentityStore.identity(for: work) != expectedIdentity { throw WorkRelinkError.changed }
        var saved = false
        let destinationDirectory = directory.isEmpty ? "Media/" + UUID().uuidString : directory
        let root = try WorkFiles.url(for: destinationDirectory)
        if directory.isEmpty {
            guard !FileManager.default.fileExists(atPath: root.path) else { throw WorkRelinkError.destination }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        defer { if !saved && directory.isEmpty { try? FileManager.default.removeItem(at: root) } }
        let usage = try WorkMediaUsage.scan(root: root)
        guard !usage.directoryMissing, usage.skippedLinks == 0,
              let rootPath = try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath else { throw WorkRelinkError.destination }
        let currentPaths = Set(usage.files.map { $0.path.precomposedStringWithCanonicalMapping.lowercased() })
        let trackPaths = Set(work.localTracks.filter { !$0.isDeleted }.map { $0.relativePath.precomposedStringWithCanonicalMapping.lowercased() })
        guard extra.allSatisfy({ !trackPaths.contains($0.id.precomposedStringWithCanonicalMapping.lowercased()) }) else { throw WorkRelinkError.changed }
        for file in selected where currentPaths.contains(file.targetPath.precomposedStringWithCanonicalMapping.lowercased())
            || FileManager.default.fileExists(atPath: root.appendingPathComponent(file.targetPath).path) { throw WorkRelinkError.destination }
        var inserted: [URL] = []
        let previous = (work.fileCount, work.audioCount, work.trackRecordsVersion, work.mediaDirectory, work.overviewArchive)
        var newTracks: [Track] = []
        defer {
            if !saved {
                (work.fileCount, work.audioCount, work.trackRecordsVersion, work.mediaDirectory, work.overviewArchive) = previous
                for track in newTracks { context.delete(track) }
                for url in inserted.reversed() { try? FileManager.default.removeItem(at: url) }
            }
        }
        for (index, file) in selected.enumerated() {
            let destination = root.appendingPathComponent(file.targetPath)
            let parent = destination.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            guard let parentPath = try parent.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath,
                  parentPath == rootPath || parentPath.hasPrefix(rootPath + "/") else { throw WorkRelinkError.destination }
            // moveItem 在目标已存在时失败，不替换当前图片、字幕或新写入的媒体。
            try FileManager.default.moveItem(at: staging.appendingPathComponent(String(index)), to: destination)
            inserted.append(destination)
        }
        work.fileCount = usage.files.count + selected.count
        // 补回旧音轨与追加新音轨都改变实际库存，不能只在追加分支更新数量。
        work.audioCount = usage.files.count(where: \.isPlayableTrack) + selected.filter {
            WorkFiles.playableExtensions.contains(($0.targetPath as NSString).pathExtension.lowercased())
        }.count
        work.mediaDirectory = destinationDirectory
        if var archive = WorkMetadataArchive.read(work.overviewArchive) {
            archive.mediaFiles = Array(Set(usage.files.map(\.path) + selected.map(\.targetPath))).sorted()
            work.overviewArchive = try archive.encoded()
        }
        if !extra.isEmpty {
            let nextOrder = (work.localTracks.filter { !$0.isDeleted }.map(\.defaultOrder).max() ?? -1)
            guard nextOrder <= Int.max - extra.count else { throw WorkRelinkError.changed }
            for (index, item) in extra.enumerated() {
                let track = Track(work: work, relativePath: item.id, duration: item.duration, defaultOrder: nextOrder + index + 1)
                context.insert(track); newTracks.append(track)
            }
            work.trackRecordsVersion = 1
        }
        try context.save()
        saved = true
        MediaContentChanges.shared.publish(work, kinds: .files(selected.map(\.targetPath)))
        return (restoreMissing ? review.candidates : 0) + extra.count
    }

    private static func validate(_ review: WorkRelinkReview, work: Work, id: UUID, directory: String, archive: Data?) throws {
        guard !work.isDeleted, work.trashedAt == nil, work.id == id, work.mediaDirectory == directory,
              (BackupManifest.mediaPath(directory) || (directory.isEmpty && work.localTracks.filter { !$0.isDeleted }.isEmpty)),
              work.overviewArchive == archive, review.sameWork else { throw WorkRelinkError.changed }
        let live = work.localTracks.filter { !$0.isDeleted }
        guard live.count == review.rows.count, Set(live.map(\.id)).count == live.count,
              review.rows.allSatisfy({ row in live.contains { $0.id == row.id && $0.relativePath == row.path && $0.duration == row.duration } }) else { throw WorkRelinkError.changed }
    }
}
