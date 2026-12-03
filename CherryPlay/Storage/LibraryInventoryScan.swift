import Foundation
import SwiftData
import AVFoundation

nonisolated enum InventoryScanMode: String, CaseIterable, Identifiable, Sendable {
    case all = "全局", added = "新增", removed = "删减"
    var id: String { rawValue }
    var addsTracks: Bool { self != .removed }
}

nonisolated struct InventoryWorkResult: Identifiable, Sendable {
    let id: UUID
    let title: String
    var added: [String] = []
    var addedFiles: [String] = []
    var pendingAudio: [String] = []
    var unreadableAudio: [String] = []
    var missing: [LibraryInventoryScan.MissingFile] = []
    var missingFileCount = 0
    var changed: [String] = []
    var changedStamps: [LibraryInventoryScan.Stamp] = []
    var message: String?
    var needsAssociation = false
    var canConfirmMissing = false
    var onlineSource: OpenListSource?
    var onlineMatchCandidates: [String] = []
    var onlineMatchedOwners: [String: UUID] = [:]
    var onlineAvailablePaths: [String] = []
    var scanFailed = false

    var hasChanges: Bool {
        !added.isEmpty || !pendingAudio.isEmpty || !unreadableAudio.isEmpty
            || missingFileCount > 0 || !changed.isEmpty || needsAssociation || scanFailed
    }
}

/// 日常更新只枚举文件属性，新增音轨才读取时长，不刷新作品文字或删除旧音轨。
@MainActor enum LibraryInventoryScan {
    #if DEBUG
    nonisolated struct Counts: Equatable, Sendable { var reads = 0; var durations = 0 }
    nonisolated private final class Meter: @unchecked Sendable {
        let lock = NSLock()
        var value = Counts()
        func add(duration: Bool = false) { lock.withLock { if duration { value.durations += 1 } else { value.reads += 1 } } }
        func snapshot() -> Counts { lock.withLock { value } }
    }
    nonisolated private static let meter = Meter()
    nonisolated static var debugCounts: Counts { meter.snapshot() }
    #endif
    nonisolated struct Stamp: Codable, Equatable, Sendable {
        let path: String
        let bytes: Int64
        let modified: Date?
    }
    nonisolated struct MissingFile: Identifiable, Equatable, Sendable {
        let id: UUID
        let path: String
        var isUnbound: Bool { path.isEmpty }
    }
    nonisolated struct Read: Sendable {
        let root: URL
        let stamps: [Stamp]
        let baseline: [Stamp]
        let supplementalArchive: Data?
        let mediaFiles: [String]
        let fileCount: Int
        let missingDirectory: Bool
        let newTracks: [StoredTrack]
        let newBindings: [String: String]
        let addedFiles: [String]
        let pendingAudio: [String]
        let unreadableAudio: [String]
        let missing: [MissingFile]
        let hasPathCollision: Bool
        let resolvedPaths: [UUID: String]
        let changed: [String]
    }
    nonisolated static func indexURL(_ id: UUID) throws -> URL {
        WorkFiles.privateLibraryLocation().appendingPathComponent("InventorySnapshots/" + id.uuidString + ".json")
    }
    nonisolated static func encodedBaseline(_ stamps: [Stamp]) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return try encoder.encode(stamps)
    }
    /// 已有音轨的首次属性基线持续保留；扫描不能代替用户确认内容变化。
    /// 缺失文件仍保留基线，避免补回到同一路径的新内容被当作首次出现。
    nonisolated static func baseline(previous: [String: Stamp], current: [Stamp], recordedPaths: Set<String>) -> [Stamp] {
        var result = previous.filter { recordedPaths.contains($0.key) }
        for stamp in current where result[stamp.path] == nil {
            result[stamp.path] = stamp
        }
        return result.values.sorted { $0.path < $1.path }
    }
    nonisolated static func read(id: UUID, directory: String, records: [StoredTrack], mode: InventoryScanMode, archivedData: Data? = nil,
                                 confirmingMissing: MissingFile? = nil, separatesRecords: Bool = false,
                                 comparesFileChanges: Bool = false, updatesMediaInventory: Bool = true) async throws -> Read {
        #if DEBUG
        meter.add()
        #endif
        guard BackupManifest.safePath(directory) else { throw WorkRelinkError.destination }
        let root: URL
        do { root = try WorkFiles.scanURL(for: directory) }
        catch ScanFolderStore.FolderError.unavailable { root = try WorkFiles.url(for: directory) }
        let usage = try WorkMediaUsage.scan(root: root)
        guard usage.skippedLinks == 0 else { throw WorkRelinkReviewError.folder }
        let visibleFiles = usage.files.filter { file in
            !file.path.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "__MACOSX" || $0 == "_CherryPlayImages" }
        }
        let audio = visibleFiles.filter(\.isPlayableTrack)
        guard audio.allSatisfy({ BackupManifest.safePath($0.path) }), usage.files.count <= 100_000 else { throw WorkRelinkError.changed }
        guard Set(audio.map { $0.path.precomposedStringWithCanonicalMapping }).count == audio.count else { throw TrackOrderError.tracksChanged }
        let stamps = audio.map { Stamp(path: $0.path, bytes: $0.bytes, modified: $0.modified) }
        let currentIndex = try indexURL(id)
        let legacyIndex = try WorkFiles.libraryURL().appendingPathComponent("InventorySnapshots/" + id.uuidString + ".json")
        let oldURL = FileManager.default.fileExists(atPath: currentIndex.path) ? currentIndex : legacyIndex
        var previous: [String: Stamp] = [:]
        if FileManager.default.fileExists(atPath: oldURL.path) {
            let info = try oldURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
            let size = info.fileSize ?? 0
            guard size <= 20 * 1024 * 1024, let data = try? Data(contentsOf: oldURL),
                  let old = try? JSONDecoder().decode([Stamp].self, from: data),
                  Set(old.map(\.path)).count == old.count, old.allSatisfy({ BackupManifest.safePath($0.path) && $0.bytes >= 0 }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            previous = Dictionary(uniqueKeysWithValues: old.map { ($0.path, $0) })
        }
        guard Set(records.map(\.relativePath)).count == records.count else { throw TrackOrderError.tracksChanged }
        let previousArchive = WorkMetadataArchive.read(archivedData)
        guard archivedData == nil || previousArchive != nil else { throw WorkRelinkError.changed }
        let mappings = previousArchive?.audioFilePaths ?? [:]
        let fileRoot = usage.directoryMissing ? root : try WorkFiles.canonicalDirectory(root)
        let resolvedPaths = try Dictionary(uniqueKeysWithValues: records.compactMap { record -> (UUID, String)? in
            if mappings[record.relativePath] == "" { return nil }
            let file = try WorkFiles.audioFileURL(path: record.relativePath, id: record.id, mappings: mappings, in: fileRoot)
            let path = file.path.hasPrefix(fileRoot.path + "/") ? String(file.path.dropFirst(fileRoot.path.count + 1)) : record.relativePath
            return (record.id, path)
        })
        // 旧别名路径已有稳定记录，不能把它对应的同一文件再次作为新增音轨。
        let paths = Set(resolvedPaths.values)
        let available = Set(stamps.map(\.path))
        let previousSkipped = Set(previousArchive?.localInventorySkippedTrackIDs ?? [])
        var missing = records.compactMap { record -> MissingFile? in
            guard !previousSkipped.contains(record.id.uuidString) else { return nil }
            if mappings[record.relativePath] == "" { return MissingFile(id: record.id, path: "") }
            guard let path = resolvedPaths[record.id], !available.contains(path) else { return nil }
            return MissingFile(id: record.id, path: path)
        }
        var skipped = previousSkipped
        if separatesRecords, mode.addsTracks {
            skipped.subtract(records.compactMap { record in
                guard let path = resolvedPaths[record.id], available.contains(path) else { return nil }
                return record.id.uuidString
            })
        }
        var unlinkingTrackPath: String?
        if let confirmingMissing {
            guard !usage.directoryMissing, let index = missing.firstIndex(of: confirmingMissing),
                  let track = records.first(where: { $0.id == confirmingMissing.id }) else {
                throw WorkRelinkError.changed
            }
            if separatesRecords { skipped.insert(track.id.uuidString) }
            else { unlinkingTrackPath = track.relativePath }
            missing.remove(at: index)
        }
        var added: [StoredTrack] = []
        var newBindings: [String: String] = [:]
        var pendingAudio: [String] = []
        var unreadableAudio: [String] = []
        let logicalPaths = Set(records.map(\.relativePath))
        var hasPathCollision = false
        if mode.addsTracks {
            for file in audio where !paths.contains(file.path) {
                try Task.checkCancellation()
                if !separatesRecords && logicalPaths.contains(file.path) {
                    hasPathCollision = true
                    pendingAudio.append(file.path)
                    continue
                }
                if !separatesRecords && missing.contains(where: { !$0.isUnbound }) {
                    pendingAudio.append(file.path)
                    continue
                }
                #if DEBUG
                meter.add(duration: true)
                #endif
                let asset = AVURLAsset(url: fileRoot.appendingPathComponent(file.path))
                let time = try? await asset.load(.duration)
                try Task.checkCancellation()
                let seconds = time.map(CMTimeGetSeconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                guard let seconds else {
                    unreadableAudio.append(file.path)
                    continue
                }
                // 不把无法解码的文件作为可播放的新音轨入库。
                let id = UUID()
                var path = file.path
                if logicalPaths.contains(path) {
                    let folder = (path as NSString).deletingLastPathComponent
                    let name = id.uuidString + "." + (path as NSString).pathExtension
                    path = folder.isEmpty ? name : folder + "/" + name
                    newBindings[path] = file.path
                }
                added.append(StoredTrack(id: id, relativePath: path, duration: seconds, defaultOrder: added.count))
            }
        }
        try Task.checkCancellation()
        let changed = mode == .all || comparesFileChanges ? stamps.filter { stamp in
            paths.contains(stamp.path) && previous[stamp.path].map { $0 != stamp } == true
        }.map(\.path) : []
        var supplementalArchive: Data?
        if !usage.directoryMissing, mode.addsTracks || confirmingMissing != nil {
            var archive = previousArchive
            if mode.addsTracks && (archive == nil || archive?.mediaFiles == nil || !added.isEmpty) {
                let overview = try WorkPresentation.liveOverview(relativePath: directory, archivedData: archivedData)
                let scanned = WorkMetadataArchive(overview)
                if archive == nil { archive = WorkMetadataArchive(WorkOverview()) }
                var tags = archive?.trackTags ?? [:]
                let newPaths = Set(added.map(\.relativePath))
                for (path, values) in scanned.trackTags ?? [:] where tags[path] == nil && (previousArchive?.mediaFiles == nil || newPaths.contains(path)) {
                    tags[path] = values
                }
                archive?.trackTags = tags.isEmpty ? nil : tags
            }
            if var archive = archive ?? (confirmingMissing == nil ? nil : WorkMetadataArchive(WorkOverview())) {
                if separatesRecords {
                    archive.localInventorySkippedTrackIDs = skipped.isEmpty ? nil : skipped.sorted()
                    var candidates = Set(archive.inventoryCandidateTrackIDs ?? [])
                    if missing.isEmpty { candidates.subtract(records.map { $0.id.uuidString }) }
                    else { candidates.formUnion(added.map { $0.id.uuidString }) }
                    archive.inventoryCandidateTrackIDs = candidates.isEmpty ? nil : candidates.sorted()
                    if !newBindings.isEmpty {
                        archive.audioFilePaths = (archive.audioFilePaths ?? [:]).merging(newBindings) { _, new in new }
                    }
                }
                if let unlinkingTrackPath {
                    var updatedMappings = archive.audioFilePaths ?? [:]
                    updatedMappings[unlinkingTrackPath] = ""
                    archive.audioFilePaths = updatedMappings
                }
                archive.freezeArtworkChoices(owner: id)
                // 历史路径保留，新图片作为可选文件加入图库，不自动成为档案选图。
                if mode.addsTracks {
                    let discovered = usage.files.map(\.path).filter(BackupManifest.safePath)
                    let originalImages = try ArchiveAssets.paths(directory: directory)
                    archive.mediaFiles = Array(Set((archive.mediaFiles ?? []) + discovered + originalImages))
                        .sorted {
                            let order = $0.localizedStandardCompare($1)
                            return order == .orderedSame ? $0 < $1 : order == .orderedAscending
                        }
                }
                supplementalArchive = try archive.encoded()
            }
        }
        if updatesMediaInventory, !usage.directoryMissing {
            var actual: [String: Double] = [:]
            let newDurations = Dictionary(uniqueKeysWithValues: added.compactMap { record -> (String, Double)? in
                guard let duration = record.duration else { return nil }
                return (newBindings[record.relativePath] ?? record.relativePath, duration)
            })
            let stampByPath = Dictionary(uniqueKeysWithValues: stamps.map { ($0.path, $0) })
            for file in audio {
                try Task.checkCancellation()
                if let duration = newDurations[file.path] { actual[file.path] = duration; continue }
                if let duration = previousArchive?.mediaAudioDurations?[file.path], duration.isFinite, duration > 0,
                   previous[file.path] == stampByPath[file.path] {
                    actual[file.path] = duration
                    continue
                }
                #if DEBUG
                meter.add(duration: true)
                #endif
                let time = try? await AVURLAsset(url: fileRoot.appendingPathComponent(file.path)).load(.duration)
                if let time {
                    let duration = CMTimeGetSeconds(time)
                    if duration.isFinite, duration > 0 { actual[file.path] = duration; continue }
                }
                if !unreadableAudio.contains(file.path) { unreadableAudio.append(file.path) }
            }
            var archive = WorkMetadataArchive.read(supplementalArchive ?? archivedData) ?? WorkMetadataArchive(WorkOverview())
            archive.mediaAudioDurations = actual
            archive.mediaFiles = usage.files.map(\.path).filter(BackupManifest.safePath).sorted()
            supplementalArchive = try archive.encoded()
        }
        let previousFiles = Set(previousArchive?.mediaFiles ?? [])
        let addedFiles = mode.addsTracks ? visibleFiles.filter {
            !$0.isPlayableTrack && BackupManifest.safePath($0.path) && !previousFiles.contains($0.path)
        }.map(\.path) : []
        return Read(root: root, stamps: stamps, baseline: baseline(previous: previous, current: stamps, recordedPaths: paths),
                    supplementalArchive: supplementalArchive, mediaFiles: usage.files.map(\.path), fileCount: usage.files.count, missingDirectory: usage.directoryMissing,
                    newTracks: added, newBindings: newBindings, addedFiles: addedFiles, pendingAudio: pendingAudio, unreadableAudio: unreadableAudio,
                    missing: missing, hasPathCollision: hasPathCollision,
                    resolvedPaths: resolvedPaths, changed: changed)
    }

    static func update(_ work: Work, mode: InventoryScanMode, context: ModelContext,
                       confirmingMissing: MissingFile? = nil, requiringLocalSelection: Bool = false,
                       separatesRecords: Bool = false, recordsOnly: Bool = false,
                       refreshesSourceMetadata: Bool = false) async throws -> InventoryWorkResult {
        guard work.modelContext === context, !work.isDeleted, work.trashedAt == nil,
              !requiringLocalSelection || !work.usesOpenList else { throw WorkRelinkError.changed }
        var result = InventoryWorkResult(id: work.id, title: work.displayTitle)
        if work.mediaDirectory.isEmpty {
            guard confirmingMissing == nil else { throw WorkRelinkError.changed }
            result.message = "尚未关联本地文件夹"
            return result
        }
        let directory = work.mediaDirectory, id = work.id
        let baselineArchive = work.overviewArchive
        let records = work.localTracks.filter { !$0.isDeleted }.map { StoredTrack(id: $0.id, relativePath: $0.relativePath, duration: $0.duration, defaultOrder: $0.defaultOrder) }
        let worker = Task.detached(priority: .utility) {
            let scanned = try await read(id: id, directory: directory, records: records, mode: recordsOnly ? .removed : mode, archivedData: baselineArchive,
                           confirmingMissing: confirmingMissing, separatesRecords: separatesRecords,
                           comparesFileChanges: recordsOnly && mode == .all, updatesMediaInventory: !recordsOnly)
            let source: WorkSourceRefresh.Prepared?
            if refreshesSourceMetadata, !recordsOnly, mode.addsTracks, !scanned.missingDirectory {
                let overview = try WorkRelinkReview.sourceOverview(scanned.root)
                source = try WorkSourceRefresh.prepare(owner: id, directory: directory,
                    archive: WorkMetadataArchive.read(scanned.supplementalArchive ?? baselineArchive) ?? WorkMetadataArchive(WorkOverview()),
                    source: overview, files: scanned.mediaFiles)
            } else { source = nil }
            return (scanned, source)
        }
        let prepared = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        let scanned = prepared.0
        var sourceSaved = false
        defer { if !sourceSaved { prepared.1?.discard() } }
        try Task.checkCancellation()
        let live = work.localTracks.filter { !$0.isDeleted }
        guard work.modelContext === context, !work.isDeleted, work.trashedAt == nil, work.mediaDirectory == directory, work.overviewArchive == baselineArchive,
              !requiringLocalSelection || !work.usesOpenList,
              try WorkFiles.url(for: directory).resolvingSymlinksInPath().standardizedFileURL == scanned.root.standardizedFileURL,
              Set(live.map(\.id)) == Set(records.map(\.id)),
              records.allSatisfy({ old in live.contains { $0.id == old.id && $0.relativePath == old.relativePath && $0.duration == old.duration } }) else { throw WorkRelinkError.changed }
        if separatesRecords || mode != .added || !scanned.pendingAudio.isEmpty || confirmingMissing != nil {
            result.missing = scanned.missing
        }
        result.addedFiles = scanned.addedFiles
        result.pendingAudio = scanned.pendingAudio
        result.unreadableAudio = scanned.unreadableAudio
        result.changed = scanned.changed
        let changedPaths = Set(scanned.changed)
        result.changedStamps = scanned.stamps.filter { changedPaths.contains($0.path) }
        result.needsAssociation = scanned.missingDirectory || scanned.hasPathCollision
            || result.missing.contains(where: { !$0.isUnbound }) || !result.pendingAudio.isEmpty
        result.canConfirmMissing = !scanned.missingDirectory
        if !recordsOnly && result.canConfirmMissing { result.missingFileCount = result.missing.filter { !$0.isUnbound }.count }
        if scanned.missingDirectory { result.message = "找不到关联文件夹" }
        else if scanned.hasPathCollision { result.message = "有文件与旧档案路径重名，请核对对应关系。" }
        let oldArchive = work.overviewArchive
        let oldOfficialTitle = work.officialTitle
        if let source = prepared.1 {
            work.overviewArchive = try source.archive.encoded()
            if let title = source.archive.fields["标题"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { work.officialTitle = title }
        } else if !scanned.missingDirectory, let archive = scanned.supplementalArchive { work.overviewArchive = archive }
        let oldFileCount = work.fileCount, oldAudioCount = work.audioCount, oldVersion = work.trackRecordsVersion
        let oldDurations = live.map { ($0, $0.duration) }
        if !recordsOnly, let inventory = WorkMetadataArchive.read(work.overviewArchive)?.mediaAudioDurations {
            for track in live {
                if let source = scanned.resolvedPaths[track.id], let duration = inventory[source] { track.duration = duration }
            }
        }
        let durationsChanged = oldDurations.contains { $0.0.duration != $0.1 }
        var inserted: [Track] = []
        var position = (live.map(\.defaultOrder).max() ?? -1) + 1
        for item in scanned.newTracks {
            let track = Track(work: work, relativePath: item.relativePath, duration: item.duration, defaultOrder: position)
            track.id = item.id
            context.insert(track); inserted.append(track); position += 1
        }
        if !recordsOnly && !scanned.missingDirectory { work.fileCount = scanned.fileCount; work.audioCount = scanned.stamps.count }
        if !recordsOnly && mode.addsTracks && !scanned.missingDirectory { work.trackRecordsVersion = 1 }
        do {
            if work.overviewArchive != oldArchive || work.officialTitle != oldOfficialTitle || durationsChanged || !inserted.isEmpty || work.fileCount != oldFileCount || work.audioCount != oldAudioCount || work.trackRecordsVersion != oldVersion {
                try context.save()
            }
            sourceSaved = true
        } catch {
            work.overviewArchive = oldArchive
            work.officialTitle = oldOfficialTitle
            for (track, duration) in oldDurations { track.duration = duration }
            work.fileCount = oldFileCount; work.audioCount = oldAudioCount; work.trackRecordsVersion = oldVersion
            for track in inserted { context.delete(track) }
            throw error
        }
        if !recordsOnly || confirmingMissing != nil { MediaContentChanges.shared.publish(work, kinds: .all) }
        result.added = scanned.newTracks.map { scanned.newBindings[$0.relativePath] ?? $0.relativePath }
        // 索引是可重建的检查缓存，不属于备份档案；写失败不回滚已保存音轨。
        guard !scanned.missingDirectory, !recordsOnly else { return result }
        let writer = Task.detached(priority: .utility) {
            let url = try indexURL(id)
            let data = try encodedBaseline(scanned.baseline)
            if (try? Data(contentsOf: url)) == data { return }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
        do { try await writer.value }
        catch { result.message = "库存已同步，但检查索引未保存：" + error.localizedDescription }
        return result
    }

    /// 删除的是收听记录；当前媒体若仍在清单中，为它建立零记录身份，媒体数量／时长不变。
    static func removeRecord(_ id: UUID, from work: Work, context: ModelContext,
                             beforeRemoving: () throws -> Void) throws {
        guard work.modelContext === context, !work.isDeleted, work.trashedAt == nil,
              let track = work.tracks.first(where: { !$0.isDeleted && $0.id == id }) else { throw WorkRelinkError.changed }
        var archive = WorkMetadataArchive.read(work.overviewArchive) ?? WorkMetadataArchive(WorkOverview())
        let path = track.relativePath
        let physical = archive.audioFilePaths?[path] ?? path
        let online = OpenListFile.read(track.openListFile)
        let alreadyRepresented = work.tracks.contains { other in
            guard !other.isDeleted, other.id != id else { return false }
            if let online { return OpenListFile.read(other.openListFile) == online }
            return other.openListFile == nil && (archive.audioFilePaths?[other.relativePath] ?? other.relativePath) == physical
        }
        let retainsMedia = !alreadyRepresented && (online != nil ? track.openListAvailable : !physical.isEmpty && !work.mediaDirectory.isEmpty
            && (archive.mediaAudioDurations?[physical] != nil || archive.mediaAudioDurations == nil))
        let replacementID: UUID? = retainsMedia ? UUID() : nil
        let currentEdit = archive.trackEdits?[id.uuidString]
        let sourceDuration = archive.mediaAudioDurations?[physical] ?? track.duration
        let sourceFile = track.openListFile, available = track.openListAvailable, position = track.defaultOrder
        archive.lastAudioPaths?.removeValue(forKey: id.uuidString)
        archive.trackEdits?.removeValue(forKey: id.uuidString)
        if let replacementID, let currentEdit { archive.trackEdits?[replacementID.uuidString] = currentEdit }
        archive.inventoryCandidateTrackIDs?.removeAll { $0 == id.uuidString }
        archive.localInventorySkippedTrackIDs?.removeAll { $0 == id.uuidString }
        archive.manuallyMatchedTrackIDs?.removeAll { $0 == id.uuidString }
        if !retainsMedia && !alreadyRepresented {
            archive.audioFilePaths?.removeValue(forKey: path)
            archive.subtitleOriginalPaths?.removeValue(forKey: path)
            archive.trackTags?.removeValue(forKey: path)
        }
        let data = try archive.encoded()
        try beforeRemoving()
        if context.hasChanges { try context.save() }
        work.overviewArchive = data
        if let replacementID {
            let replacement = Track(work: work, relativePath: path, duration: sourceDuration, defaultOrder: position)
            replacement.id = replacementID
            replacement.openListFile = sourceFile; replacement.openListAvailable = available
            context.insert(replacement)
            // 删除收听记录不删除当前媒体的用户整理和播放列表位置。
            for member in track.collectionItems { member.track = replacement }
            track.collectionItems = []
        }
        context.delete(track)
        do { try context.save() }
        catch { context.rollback(); throw error }
        MediaContentChanges.shared.publish(work, kinds: .all)
    }

    static func removeMissing(_ missing: MissingFile, from work: Work, context: ModelContext,
                              beforeRemoving: () throws -> Void) async throws {
        let input = try WorkFolderAssociation.input(work, context: context)
        guard !input.directory.isEmpty else { throw WorkRelinkError.changed }
        let worker = Task.detached(priority: .utility) {
            try await read(id: input.id, directory: input.directory, records: input.records,
                           mode: .removed, archivedData: input.archive, updatesMediaInventory: false)
        }
        let scanned = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        let current = try WorkFolderAssociation.input(work, context: context)
        let oldRecords = Dictionary(uniqueKeysWithValues: input.records.map { ($0.id, $0) })
        let unbound = missing.isUnbound && input.records.contains { record in
            record.id == missing.id && WorkMetadataArchive.read(input.archive)?.audioFilePaths?[record.relativePath] == ""
        }
        guard !scanned.missingDirectory, (scanned.missing.contains(missing) || unbound),
              current.directory == input.directory, current.archive == input.archive,
              try WorkFiles.url(for: input.directory).resolvingSymlinksInPath().standardizedFileURL == scanned.root.standardizedFileURL,
              current.records.count == oldRecords.count, current.records.allSatisfy({ oldRecords[$0.id] == $0 }),
              let track = work.localTracks.first(where: { $0.id == missing.id }) else { throw WorkRelinkError.changed }
        let path = track.relativePath
        var archive = WorkMetadataArchive.read(input.archive)
        archive?.audioFilePaths?.removeValue(forKey: path)
        archive?.trackEdits?.removeValue(forKey: missing.id.uuidString)
        archive?.lastAudioPaths?.removeValue(forKey: missing.id.uuidString)
        archive?.inventoryCandidateTrackIDs?.removeAll { $0 == missing.id.uuidString }
        archive?.localInventorySkippedTrackIDs?.removeAll { $0 == missing.id.uuidString }
        archive?.trackTags?.removeValue(forKey: path)
        archive?.subtitleOriginalPaths?.removeValue(forKey: path)
        let updatedArchive = try archive?.encoded()
        let updatedExclusions = try work.excludedAudioPaths.map { data in
            let paths = try JSONDecoder().decode([String].self, from: data)
            return try JSONEncoder().encode(paths.filter { $0 != path })
        }
        try beforeRemoving()
        // 先提交已存在的编辑，保存失败只回滚本次移除。合集成员由音轨的级联关系清理。
        if context.hasChanges { try context.save() }
        work.overviewArchive = updatedArchive
        work.excludedAudioPaths = updatedExclusions
        context.delete(track)
        do { try context.save() }
        catch { context.rollback(); throw error }
        MediaContentChanges.shared.publish(work, kinds: .all)
    }
}
