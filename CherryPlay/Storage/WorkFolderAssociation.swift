import Foundation
import SwiftData
import AVFoundation

/// 关联只保存来源与显式对应；档案逻辑路径、原轨及源文件始终原位保留。
@MainActor enum WorkFolderAssociation {
    nonisolated struct Input: Sendable {
        let id: UUID
        let directory: String
        let archive: Data?
        let records: [StoredTrack]
        let identity: WorkSalesIdentity?
    }
    nonisolated struct Row: Identifiable, Sendable {
        let id: UUID
        let path: String
        let title: String
        let duration: Double?
        let currentPath: String?
        let suggested: String?
    }
    nonisolated struct Preview: Sendable {
        let input: Input
        let source: URL
        let canonical: URL
        let device: UInt64
        let node: UInt64
        let files: [WorkMediaUsage.File]
        let audio: [String]
        let rows: [Row]
        let aliases: Set<String>
        let rematchingTrack: Bool
        let allowsExistingTracks: Bool
        let reservedPaths: Set<String>
        let scannedCandidates: [String: UUID]
    }
    nonisolated struct Checked: Sendable {
        let preview: Preview
        let mappings: [String: String]
        let files: [WorkRelinkFile]
        let newTracks: [StoredTrack]
        let newBindings: [String: String]
    }
    enum Failure: LocalizedError {
        case changed, conflict, duration, ownership, confirmation
        var errorDescription: String? {
            switch self {
            case .changed: "文件、档案或对应关系已变化，请重新核对。未搬动或删除源文件。"
            case .conflict: "来源车牌与故事档案不一致，请选择这部故事的文件夹。"
            case .duration: "所选文件与原音轨的时长不一致，暂不沿用原收听记录。请重新核对对应。"
            case .ownership: "这个目录或其上下层已关联其他故事，请先核对原关联。"
            case .confirmation: "请先核对文件属于这部故事，并确认每条对应仍是原来的录音。"
            }
        }
    }
    static func input(_ work: Work, context: ModelContext) throws -> Input {
        guard work.modelContext === context, !work.isDeleted, work.trashedAt == nil else { throw Failure.changed }
        return Input(id: work.id, directory: work.mediaDirectory, archive: work.overviewArchive,
            records: work.localTracks.filter { !$0.isDeleted }.map { StoredTrack(id: $0.id, relativePath: $0.relativePath, duration: $0.duration, defaultOrder: $0.defaultOrder) },
            identity: WorkSalesIdentityStore.identity(for: work))
    }
    nonisolated private static func identity(_ url: URL) throws -> (UInt64, UInt64) {
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        guard values[.type] as? FileAttributeType == .typeDirectory,
              let device = values[.systemNumber] as? NSNumber, let node = values[.systemFileNumber] as? NSNumber else { throw Failure.changed }
        return (device.uint64Value, node.uint64Value)
    }
    nonisolated static func read(source: URL, input: Input, rematching: LibraryInventoryScan.MissingFile? = nil,
                                 requiresScannedCandidate: Bool = false, allowsExistingTracks: Bool = false) throws -> Preview {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        let root = try WorkFiles.canonicalDirectory(source), identity = try identity(root)
        let defaultRoot = WorkFiles.visibleLibraryLocation().resolvingSymlinksInPath().path
        guard root.path != defaultRoot, !defaultRoot.hasPrefix(root.path + "/") else { throw Failure.ownership }
        let usage = try WorkMediaUsage.scan(root: root)
        guard !usage.directoryMissing, usage.skippedLinks == 0, usage.files.count <= 100_000,
              Set(input.records.map(\.id)).count == input.records.count,
              Set(input.records.map(\.relativePath)).count == input.records.count,
              input.records.allSatisfy({ BackupManifest.safePath($0.relativePath) }) else { throw Failure.changed }
        let info = try WorkRelinkReview.sourceOverview(root)
        if let current = input.identity, let found = WorkSalesIdentity.resolve(fields: info.fields, platform: nil), current != found { throw Failure.conflict }
        let archive = WorkMetadataArchive.read(input.archive)
        guard input.archive == nil || archive != nil else { throw Failure.changed }
        var audio = usage.files.filter(\.isPlayableTrack).map(\.path).filter {
            !$0.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "__MACOSX" || $0 == "_CherryPlayImages" }
        }
        guard audio.allSatisfy({ BackupManifest.safePath($0) }),
              Set(audio.map { $0.precomposedStringWithCanonicalMapping.lowercased() }).count == audio.count else { throw Failure.changed }
        let available = Set(audio)
        var rows = input.records.sorted { $0.defaultOrder < $1.defaultOrder }.map { track in
            let previous = archive?.audioFilePaths?[track.relativePath] ?? track.relativePath
            return Row(id: track.id, path: track.relativePath,
                title: archive?.trackEdits?[track.id.uuidString]?.title ?? ((track.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension,
                duration: track.duration, currentPath: previous.isEmpty ? nil : previous,
                suggested: available.contains(previous) ? previous : nil)
        }
        var reservedPaths = Set<String>()
        var scannedCandidates: [String: UUID] = [:]
        if let rematching {
            let boundRoot = try WorkFiles.canonicalDirectory(WorkFiles.scanURL(for: input.directory))
            let mappings = archive?.audioFilePaths ?? [:]
            guard root == boundRoot, let row = rows.first(where: { $0.id == rematching.id }),
                  (row.currentPath ?? "") == rematching.path,
                  allowsExistingTracks || !available.contains(rematching.path) else { throw Failure.changed }
            let candidates = Set(archive?.inventoryCandidateTrackIDs ?? [])
            let matched = Set(archive?.manuallyMatchedTrackIDs ?? [])
            var occupied = Set<String>()
            for other in rows where other.id != row.id && other.currentPath != nil {
                let url = try WorkFiles.audioFileURL(path: other.path, id: other.id, mappings: mappings, in: root)
                let path = url.path.hasPrefix(root.path + "/") ? String(url.path.dropFirst(root.path.count + 1)) : ""
                if allowsExistingTracks, matched.contains(other.id.uuidString), available.contains(path) {
                    reservedPaths.insert(path)
                } else if (allowsExistingTracks || candidates.contains(other.id.uuidString)), available.contains(path) {
                    guard scannedCandidates.updateValue(other.id, forKey: path) == nil else { throw Failure.changed }
                } else { occupied.insert(url.path) }
            }
            audio.removeAll { path in
                (!allowsExistingTracks && path == row.currentPath) || occupied.contains(root.appendingPathComponent(path).path) || requiresScannedCandidate && scannedCandidates[path] == nil
            }
            rows = [row]
        }
        return Preview(input: input, source: source, canonical: root, device: identity.0, node: identity.1, files: usage.files,
            audio: audio, rows: rows, aliases: ScanFolderStore.shared.bindingAliases(for: root),
            rematchingTrack: rematching != nil, allowsExistingTracks: allowsExistingTracks, reservedPaths: reservedPaths, scannedCandidates: scannedCandidates)
    }
    nonisolated static func checkFolder(_ preview: Preview) async throws -> Checked {
        guard !preview.rematchingTrack, !preview.audio.isEmpty else { throw Failure.confirmation }
        var used = Set<String>()
        let choices = Dictionary(uniqueKeysWithValues: preview.rows.map { row in
            let path = row.suggested.flatMap { used.insert($0).inserted ? $0 : nil }
            return (row.id, path ?? "")
        })
        return try await check(preview, choices: choices, confirmed: true, recognizingNewTracks: true)
    }

    nonisolated static func check(_ preview: Preview, choices: [UUID: String], confirmed: Bool,
                                  recognizingNewTracks: Bool = false) async throws -> Checked {
        guard confirmed else { throw Failure.confirmation }
        guard Set(choices.keys) == Set(preview.rows.map(\.id)) else { throw Failure.changed }
        let selected = choices.values.filter { !$0.isEmpty }
        guard !preview.rematchingTrack || selected.count == 1 else { throw Failure.confirmation }
        guard Set(selected).count == selected.count, selected.allSatisfy({ preview.audio.contains($0) && !preview.reservedPaths.contains($0) }) else { throw Failure.changed }
        let access = preview.source.startAccessingSecurityScopedResource()
        defer { if access { preview.source.stopAccessingSecurityScopedResource() } }
        let usage = try WorkMediaUsage.scan(root: preview.source), actual = try identity(preview.source)
        guard actual.0 == preview.device, actual.1 == preview.node, usage.skippedLinks == 0, usage.files == preview.files else { throw Failure.changed }
        let all = Dictionary(uniqueKeysWithValues: usage.files.map { ($0.path, $0) })
        var files: [WorkRelinkFile] = [], mappings: [String: String] = [:]
        for row in preview.rows {
            try Task.checkCancellation()
            let path = choices[row.id]!
            mappings[row.path] = path
            if path.isEmpty { continue }
            guard let file = all[path] else { throw Failure.changed }
            let duration = try await AVURLAsset(url: preview.source.appendingPathComponent(path)).load(.duration)
            try Task.checkCancellation()
            let seconds = CMTimeGetSeconds(duration)
            guard seconds.isFinite, seconds > 0 else { throw Failure.duration }
            if !preview.allowsExistingTracks, let old = row.duration, old.isFinite, old > 0, abs(seconds - old) > 0.25 {
                guard recognizingNewTracks else { throw Failure.duration }
                mappings[row.path] = ""
                continue
            }
            files.append(try WorkRelinkFile.read(file, target: row.path, root: preview.source))
        }
        var newTracks: [StoredTrack] = []
        var newBindings: [String: String] = [:]
        if !preview.rematchingTrack && (recognizingNewTracks || preview.input.records.isEmpty) {
            let bound = Set(mappings.values.filter { !$0.isEmpty })
            var occupied = Set(preview.rows.map(\.path)).union(preview.audio)
            for sourcePath in preview.audio where !bound.contains(sourcePath) {
                try Task.checkCancellation()
                let url = preview.source.appendingPathComponent(sourcePath)
                let duration = try await AVURLAsset(url: url).load(.duration)
                try Task.checkCancellation()
                let seconds = CMTimeGetSeconds(duration)
                guard seconds.isFinite, seconds > 0 else { throw Failure.duration }
                let id = UUID()
                var path = sourcePath
                if mappings[path] != nil {
                    let folder = (path as NSString).deletingLastPathComponent
                    let ext = (path as NSString).pathExtension
                    repeat {
                        let name = UUID().uuidString + "." + ext
                        path = folder.isEmpty ? name : folder + "/" + name
                    } while !occupied.insert(path).inserted
                    newBindings[path] = sourcePath
                }
                newTracks.append(StoredTrack(id: id, relativePath: path, duration: seconds, defaultOrder: newTracks.count))
            }
        }
        return Checked(preview: preview, mappings: mappings, files: files, newTracks: newTracks, newBindings: newBindings)
    }
    private static func validate(_ input: Input, work: Work, context: ModelContext) throws {
        guard work.modelContext === context, !work.isDeleted, work.trashedAt == nil, work.id == input.id,
              work.mediaDirectory == input.directory, work.overviewArchive == input.archive else { throw Failure.changed }
        let live = work.localTracks.filter { !$0.isDeleted }
        guard live.count == input.records.count, input.records.allSatisfy({ old in live.contains { $0.id == old.id && $0.relativePath == old.relativePath && $0.duration == old.duration } }) else { throw Failure.changed }
    }
    static func checkOwnership(_ preview: Preview, context: ModelContext) throws {
        let aliases = preview.aliases.union(ScanFolderStore.shared.bindingAliases(for: preview.canonical))
        try checkOwnership(aliases: aliases, excluding: preview.input.id, context: context)
    }

    static func checkOwnership(paths: [String], excluding ownID: UUID? = nil, context: ModelContext) throws {
        var aliases = Set(paths.filter { !$0.isEmpty })
        for path in paths where !path.isEmpty {
            let url = try WorkFiles.url(for: path).resolvingSymlinksInPath()
            aliases.formUnion(ScanFolderStore.shared.bindingAliases(for: url))
        }
        try checkOwnership(aliases: aliases, excluding: ownID, context: context)
    }

    private static func checkOwnership(aliases: Set<String>, excluding ownID: UUID?, context: ModelContext) throws {
        guard !aliases.isEmpty else { return }
        var ancestors: Set<String> = []
        for alias in aliases {
            let parts = alias.split(separator: "/").map(String.init)
            for count in 1...parts.count where parts[0] != ".linked" || count >= 2 {
                ancestors.insert(parts.prefix(count).joined(separator: "/"))
            }
        }
        let prefixes = aliases.map { $0 + "/" }
        let activeWorks = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.trashedAt == nil }))
        for other in activeWorks where other.id != ownID {
            let paths = [other.mediaDirectory, other.libraryScanPath].compactMap { $0 }
            if paths.contains(where: { path in
                ancestors.contains(path) || prefixes.contains(where: { path.hasPrefix($0) })
            }) {
                throw Failure.ownership
            }
        }
    }
    static func apply(_ checked: Checked, work: Work, context: ModelContext, beforeUpdating: (() throws -> Void)? = nil) async throws -> String? {
        let preview = checked.preview
        guard Set(checked.mappings.keys) == Set(preview.rows.map(\.path)),
              !preview.rematchingTrack || checked.files.count == 1,
              Set(checked.mappings.values.filter { !$0.isEmpty }).count == checked.mappings.values.filter({ !$0.isEmpty }).count,
              Set(checked.files.map(\.sourcePath)) == Set(checked.mappings.values.filter { !$0.isEmpty }),
              checked.files.allSatisfy({ checked.mappings[$0.targetPath] == $0.sourcePath }) else { throw Failure.changed }
        try validate(preview.input, work: work, context: context)
        try checkOwnership(preview, context: context)
        let worker = Task.detached(priority: .utility) { () throws -> String in
            let access = preview.source.startAccessingSecurityScopedResource()
            defer { if access { preview.source.stopAccessingSecurityScopedResource() } }
            let usage = try WorkMediaUsage.scan(root: preview.source), current = try identity(preview.source)
            guard current.0 == preview.device, current.1 == preview.node, usage.files == preview.files, usage.skippedLinks == 0 else { throw Failure.changed }
            for file in checked.files {
                try Task.checkCancellation()
                guard let source = usage.files.first(where: { $0.path == file.sourcePath }) else { throw Failure.changed }
                let fresh = try WorkRelinkFile.read(source, target: file.targetPath, root: preview.source)
                guard fresh.digest == file.digest else { throw Failure.changed }
            }
            try Task.checkCancellation()
            if preview.rematchingTrack {
                let boundRoot = try WorkFiles.canonicalDirectory(WorkFiles.scanURL(for: preview.input.directory))
                guard boundRoot == preview.canonical else { throw Failure.changed }
                return preview.input.directory
            }
            let ownRoot = WorkFiles.visibleLibraryLocation().resolvingSymlinksInPath().path
            guard preview.canonical.path != ownRoot else { throw Failure.ownership }
            if preview.canonical.path.hasPrefix(ownRoot + "/") { return String(preview.canonical.path.dropFirst(ownRoot.count + 1)) }
            let change = try ScanFolderStore.shared.choose(preview.source, selecting: false)
            return change.selection.binding("")
        }
        let binding = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        try validate(preview.input, work: work, context: context)
        try checkOwnership(preview, context: context)
        try beforeUpdating?()
        try validate(preview.input, work: work, context: context)
        var archive = WorkMetadataArchive.read(preview.input.archive) ?? WorkMetadataArchive(WorkOverview())
        archive.freezeArtworkChoices(owner: work.id)
        if preview.rematchingTrack {
            let ids = Set(preview.rows.map { $0.id.uuidString })
            archive.localInventorySkippedTrackIDs?.removeAll { ids.contains($0) }
            if preview.allowsExistingTracks {
                archive.manuallyMatchedTrackIDs = Set(archive.manuallyMatchedTrackIDs ?? []).union(ids).sorted()
            }
            archive.audioFilePaths = (archive.audioFilePaths ?? [:]).merging(checked.mappings) { _, new in new }
        } else {
            archive.audioFilePaths = checked.mappings.merging(checked.newBindings) { original, _ in original }
        }
        var tags = archive.trackTags ?? [:]
        for row in preview.rows where tags[row.path] == nil { tags[row.path] = [] }
        archive.trackTags = tags
        if !preview.rematchingTrack {
            archive.mediaFiles = Array(Set((archive.mediaFiles ?? []) + preview.files.map(\.path))).sorted()
        }
        let previous = (work.mediaDirectory, work.libraryScanPath, work.overviewArchive, work.fileCount, work.audioCount, work.trackRecordsVersion)
        var absorbsTrack = false
        var insertedTracks: [Track] = []
        do {
            if let file = checked.files.first, let candidate = preview.scannedCandidates[file.sourcePath] {
                guard let original = work.localTracks.first(where: { $0.relativePath == file.targetPath }),
                      let current = work.localTracks.first(where: { $0.id == candidate }),
                      original.id != current.id else { throw Failure.changed }
                if context.hasChanges { try context.save() }
                absorbsTrack = true
                let currentPath = current.relativePath
                archive.audioFilePaths?.removeValue(forKey: currentPath)
                archive.trackTags?.removeValue(forKey: currentPath)
                archive.subtitleOriginalPaths?.removeValue(forKey: currentPath)
                var excluded = WorkAudioManagementStore.excludedPaths(for: work, online: false)
                if excluded.remove(currentPath) != nil {
                    excluded.insert(original.relativePath)
                    work.excludedAudioPaths = try JSONEncoder().encode(excluded.sorted())
                }
                try InventoryTrackMerge.absorb(current, into: original, work: work, archive: &archive, context: context, preserveOriginalPosition: preview.allowsExistingTracks)
            }
            let encodedArchive = try archive.encoded()
            if !preview.rematchingTrack {
                work.mediaDirectory = binding
                work.libraryScanPath = binding
                work.fileCount = preview.files.count; work.audioCount = preview.audio.count; work.trackRecordsVersion = 1
            }
            work.overviewArchive = encodedArchive
            let firstNewOrder = (preview.input.records.map(\.defaultOrder).max() ?? -1) + 1
            for record in checked.newTracks {
                let track = Track(work: work, relativePath: record.relativePath, duration: record.duration, defaultOrder: firstNewOrder + record.defaultOrder)
                track.id = record.id
                context.insert(track)
                insertedTracks.append(track)
            }
            try context.save()
        }
        catch {
            if absorbsTrack { context.rollback() }
            else {
                for track in insertedTracks { context.delete(track) }
                (work.mediaDirectory, work.libraryScanPath, work.overviewArchive, work.fileCount, work.audioCount, work.trackRecordsVersion) = previous
            }
            throw error
        }
        MediaContentChanges.shared.publish(work, kinds: .all)
        // 单轨重新匹配后由原扫描页刷新。其他音轨的文件变化继续待核对。
        if preview.rematchingTrack { return nil }
        let id = work.id
        let writer = Task.detached(priority: .utility) {
            let url = try LibraryInventoryScan.indexURL(id)
            let paths = Set(preview.audio)
            let stamps = preview.files.filter { paths.contains($0.path) }.map { LibraryInventoryScan.Stamp(path: $0.path, bytes: $0.bytes, modified: $0.modified) }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LibraryInventoryScan.encodedBaseline(stamps).write(to: url, options: .atomic)
        }
        do { try await writer.value; return nil }
        catch { return "对应已保存，但文件检查基线未保存，请重新扫描后核对。" }
    }
}
