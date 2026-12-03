import Foundation
import SwiftData

nonisolated struct OpenListSource: Codable, Hashable, Sendable {
    let address: String
    let username: String
    let rootPath: String
    let folder: [String]
    init(connection: OpenListConnection, folder: [String]) throws {
        address = try connection.endpoint().absoluteString; username = connection.username
        rootPath = connection.rootPath; self.folder = folder
        guard folder.allSatisfy(OpenListConnection.validName) else { throw OpenListError.invalidAddress }
    }
    var valid: Bool {
        (try? OpenListConnection(address: address, username: username, rootPath: rootPath).endpoint()) != nil
            && folder.allSatisfy(OpenListConnection.validName)
    }
    static func read(_ data: Data?) -> Self? {
        guard let data, data.count < 65536, let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else { return nil }
        return value
    }
    func connection() throws -> OpenListConnection {
        guard let saved = try OpenListConnectionStore.load(), try saved.endpoint().absoluteString == address,
              saved.username == username, saved.rootPath == rootPath else { throw OpenListError.credentials }
        return saved
    }
}
nonisolated struct OpenListFile: Codable, Equatable, Sendable {
    let source: OpenListSource
    let entry: OpenListEntry
    var subtitle: OpenListEntry?
    init(source: OpenListSource, entry: OpenListEntry, subtitle: OpenListEntry? = nil) {
        self.source = source; self.entry = entry; self.subtitle = subtitle
    }
    var valid: Bool {
        source.valid && !entry.isDirectory && entry.size >= 0 && entry.path.count > source.folder.count
            && entry.path.starts(with: source.folder) && entry.path.allSatisfy(OpenListConnection.validName)
            && entry.path.last == entry.name
            && (subtitle.map { OpenListSubtitleIndex.valid($0, for: entry) } ?? true)
    }
    static func read(_ data: Data?) -> Self? {
        guard let data, data.count < 131072, let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else { return nil }
        return value
    }
    var relativePath: String { entry.path.dropFirst(source.folder.count).joined(separator: "/") }
}

extension Work {
    var localTracks: [Track] { tracks.filter { $0.openListFile == nil && !$0.isDeleted } }
    var sourceTracks: [Track] {
        guard usesOpenList else { return localTracks }
        guard let source = OpenListSource.read(openListSource) else { return [] }
        let records = tracks.filter {
            !$0.isDeleted && $0.openListAvailable && OpenListFile.read($0.openListFile)?.source == source
        }
        return OpenListAssociation.uniqueTracks(records)
    }
}

nonisolated enum OpenListAssociation {
    /// 只列目录和文件信息，不取音频内容；完整读取成功后才能应用关联。
    static func contents(client: OpenListClient, folder: [String], refresh: Bool = false,
                         rootEntries: [OpenListEntry]? = nil) async throws -> [OpenListEntry] {
        var files: [OpenListEntry] = []; var count = 0
        var pending: [(path: [String], depth: Int)] = [(folder, 0)]
        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            let end = min(cursor + 4, pending.count)
            let batch = Array(pending[cursor..<end]); cursor = end
            let results = try await withThrowingTaskGroup(of: ([OpenListEntry], Int).self) { group in
                for item in batch {
                    group.addTask {
                        if item.path == folder, let rootEntries, !refresh { return (rootEntries, item.depth) }
                        return (try await client.list(path: item.path, refresh: refresh), item.depth)
                    }
                }
                var results: [([OpenListEntry], Int)] = []
                for try await result in group { results.append(result) }
                return results
            }
            for (entries, depth) in results {
                for entry in entries {
                    try Task.checkCancellation(); count += 1
                    guard count <= 20000 else { throw OpenListError.responseTooLarge }
                    if entry.name.hasPrefix(".") || entry.name == "__MACOSX" { continue }
                    if entry.isDirectory {
                        guard depth < 16 else { throw OpenListError.responseTooLarge }
                        pending.append((entry.path, depth + 1))
                    } else { files.append(entry) }
                }
            }
        }
        return files.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    @MainActor private static var runningWorks = Set<UUID>()
    @MainActor private static var creatingSources = Set<OpenListSource>()
    @MainActor private static var creatingIdentities = Set<WorkSalesIdentity>()

    @MainActor @discardableResult static func apply(
        source: OpenListSource, files: [OpenListEntry], to work: Work, context: ModelContext,
        inventory: InventoryScanMode? = nil, repair: OpenListInventoryRepair? = nil, replacingSource: Bool = false,
        separatesRecords: Bool = false, recordsOnly: Bool = false,
        beforeCommit: (@Sendable () throws -> Void)? = nil
    ) async throws -> InventoryWorkResult? {
        let id = work.id
        guard runningWorks.insert(id).inserted else { throw OpenListSyncError.alreadyRunning }
        defer { runningWorks.remove(id) }
        try Task.checkCancellation()
        // 先保存本来就存在的编辑；大量清理只使用后台自己的context，不把模型跨线程传递。
        if context.hasChanges { try context.save() }
        let container = context.container
        let job = Task.detached(priority: .userInitiated) {
            let writer = OpenListAssociationWriter(modelContainer: container)
            return try await writer.apply(source: source, files: files, workID: id, inventory: inventory,
                                          repair: repair, replacingSource: replacingSource, separatesRecords: separatesRecords,
                                          recordsOnly: recordsOnly, beforeCommit: beforeCommit)
        }
        let affected = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
        guard affected.didWrite else { return affected.inventory }
        // 后台提交后，先保存期间产生的其他编辑，再使界面context重新读取已提交关系。
        if context.hasChanges { try context.save() }
        let manager = context.undoManager
        context.undoManager = nil
        context.rollback()
        context.undoManager = manager
        _ = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id }))
        _ = try context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.work?.id == id }))
        // SwiftData不会自动刷新已注册的合集对象；显式重读受影响的合集与存活成员。
        let collectionIDs = affected.collectionIDs
        let memberIDs = affected.memberIDs
        if !collectionIDs.isEmpty {
            _ = try context.fetch(FetchDescriptor<TrackCollection>(predicate: #Predicate { collectionIDs.contains($0.id) }))
        }
        if !memberIDs.isEmpty {
            _ = try context.fetch(FetchDescriptor<TrackCollectionItem>(predicate: #Predicate { memberIDs.contains($0.id) }))
        }
        context.processPendingChanges()
        MediaContentChanges.shared.publish(work, kinds: .audio)
        return affected.inventory
    }

    @MainActor static func scanInventory(_ work: Work, mode: InventoryScanMode, context: ModelContext,
                                        repair: OpenListInventoryRepair? = nil, expectedSource: OpenListSource? = nil,
                                        recordsOnly: Bool = false) async throws -> InventoryWorkResult {
        guard work.usesOpenList, let source = OpenListSource.read(work.openListSource),
              expectedSource == nil || expectedSource == source else { throw WorkRelinkError.changed }
        let files = try await contents(client: OpenListClient(connection: source.connection()), folder: source.folder, refresh: true)
        try Task.checkCancellation()
        guard let result = try await apply(source: source, files: files, to: work, context: context,
                                           inventory: mode, repair: repair, separatesRecords: true, recordsOnly: recordsOnly) else { throw WorkRelinkError.changed }
        return result
    }

    @MainActor static func create(source: OpenListSource, files: [OpenListEntry], context: ModelContext,
                                  metadata: OpenListImportMetadata? = nil, beforeCommit: (@Sendable () throws -> Void)? = nil) async throws -> Work {
        guard creatingSources.insert(source).inserted else { throw OpenListSyncError.alreadyRunning }
        defer { creatingSources.remove(source) }
        if let identity = metadata?.identity {
            guard creatingIdentities.insert(identity).inserted else { throw OpenListSyncError.alreadyRunning }
        }
        defer { if let identity = metadata?.identity { creatingIdentities.remove(identity) } }
        try Task.checkCancellation()
        if context.hasChanges { try context.save() }
        let container = context.container
        let job = Task.detached(priority: .userInitiated) {
            let writer = OpenListAssociationWriter(modelContainer: container)
            return try await writer.create(source: source, files: files, metadata: metadata, beforeCommit: beforeCommit)
        }
        let id = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
        guard let work = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })).first else { throw WorkRelinkError.changed }
        MediaContentChanges.shared.publish(work, kinds: .audio)
        return work
    }

    /// 在线目录是当前可播放清单。缺失的档案音轨留在作品内，直到用户明确处理。
    static func writeInventory(source: OpenListSource, files: [OpenListEntry], to work: Work, mode: InventoryScanMode,
                               repair: OpenListInventoryRepair?, replacingSource: Bool, separatesRecords: Bool,
                               recordsOnly reviewOnly: Bool = false, context: ModelContext,
                               beforeCommit: (@Sendable () throws -> Void)? = nil) throws -> OpenListSyncChanges {
        guard !work.isDeleted, work.trashedAt == nil, source.valid,
              replacingSource || (work.usesOpenList && OpenListSource.read(work.openListSource) == source) else {
            throw WorkRelinkError.changed
        }
        let values = try audioFiles(source: source, files: files)
        guard !values.isEmpty || OpenListSource.read(work.openListSource) == source else { throw PendingImportError.noAudio }
        let incoming = Dictionary(uniqueKeysWithValues: values.map { ($0.relativePath, $0) })
        let recorded = try work.tracks.filter { !$0.isDeleted && $0.openListFile != nil }.map { track in
            guard let file = OpenListFile.read(track.openListFile) else { throw OpenListError.invalidResponse }
            return (track, file)
        }
        var archive = WorkMetadataArchive.read(work.overviewArchive)
        guard work.overviewArchive == nil || archive != nil else { throw WorkRelinkError.changed }
        let manuallyMatched = Set(archive?.manuallyMatchedTrackIDs ?? [])
        let previousSkipped = Set(archive?.openListSkippedTrackIDs ?? [])
        var skipped = previousSkipped
        let previousCandidates = Set(archive?.inventoryCandidateTrackIDs ?? [])
        var candidates = previousCandidates
        let recordsOnly = reviewOnly || (separatesRecords && repair != nil)
        let changesDirectory = replacingSource && OpenListSource.read(work.openListSource) != source
        var exclusions = changesDirectory ? Set<String>() : Set(
            (work.openListExcludedPaths.flatMap { try? JSONDecoder().decode([String].self, from: $0) }) ?? [])
        let previousExclusions = exclusions
        var occupied = Set(recorded.compactMap { _, file in file.source == source ? file.relativePath : nil })
        var result = InventoryWorkResult(id: work.id, title: work.displayTitle, canConfirmMissing: true, onlineSource: source)
        var affectedCollections: [UUID] = [], affectedMembers: [UUID] = []
        var absorbedID: UUID?
        var archiveEdited = false
        if let repair {
            let manual: Bool
            if case .match(_, _, let selectedManually, _) = repair { manual = selectedManually }
            else { manual = false }
            guard let (track, old) = recorded.first(where: { $0.0.id == repair.file.id }),
                  old.relativePath == repair.file.path,
                  manual || ((old.source != source || incoming[old.relativePath] == nil) && !skipped.contains(track.id.uuidString)) else { throw WorkRelinkError.changed }
            switch repair {
            case .match(_, let path, _, let recordMode):
                guard let replacement = incoming[path] else { throw WorkRelinkError.changed }
                let sameFile = old.source == source && old.relativePath == path
                guard manual || !sameFile else { throw WorkRelinkError.changed }
                if manual, recorded.contains(where: { candidate, file in
                    candidate.id != track.id && file.source == source && file.relativePath == path
                        && manuallyMatched.contains(candidate.id.uuidString)
                }) { throw WorkRelinkError.changed }
                if separatesRecords, let current = recorded.first(where: { candidate, file in
                    candidate.id != track.id && file.source == source && file.relativePath == path
                        && (manual || (candidates.contains(candidate.id.uuidString) && candidate.openListAvailable))
                })?.0 {
                    absorbedID = current.id
                    candidates.remove(current.id.uuidString)
                    skipped.remove(current.id.uuidString)
                    for member in current.collectionItems {
                        if let collection = member.collection { affectedCollections.append(collection.id) }
                        affectedMembers.append(member.id)
                    }
                    var snapshot = archive ?? WorkMetadataArchive(WorkOverview())
                    try InventoryTrackMerge.absorb(current, into: track, work: work, archive: &snapshot,
                                                   context: context, preserveOriginalPosition: manual, recordMode: recordMode)
                    archive = snapshot
                    archiveEdited = true
                } else {
                    guard (manual || !separatesRecords), sameFile || occupied.insert(path).inserted else { throw WorkRelinkError.changed }
                }
                if manual {
                    if archive == nil { archive = WorkMetadataArchive(WorkOverview()) }
                    archive?.manuallyMatchedTrackIDs = manuallyMatched.union([track.id.uuidString]).sorted()
                    archiveEdited = true
                }
                skipped.remove(track.id.uuidString)
                if old.source == source, exclusions.remove(track.relativePath) != nil { exclusions.insert(path) }
                track.relativePath = path
                track.openListFile = try JSONEncoder().encode(replacement)
                if !track.openListAvailable { track.openListAvailable = true }
            case .skip:
                skipped.insert(track.id.uuidString)
            case .remove:
                candidates.remove(track.id.uuidString)
                for member in track.collectionItems {
                    if let collection = member.collection { affectedCollections.append(collection.id) }
                    affectedMembers.append(member.id)
                }
                archive?.trackEdits?.removeValue(forKey: track.id.uuidString)
                archiveEdited = true
                if old.source == source { exclusions.remove(track.relativePath) }
                context.delete(track)
            }
        }
        for (track, old) in recorded {
            try Task.checkCancellation()
            if track.id == absorbedID { continue }
            if let repair, repair.file.id == track.id {
                if case .skip = repair, track.openListAvailable { track.openListAvailable = false }
                continue
            }
            if old.source == source, let current = incoming[old.relativePath] {
                if !recordsOnly && old != current {
                    track.openListFile = try JSONEncoder().encode(current)
                    if mode == .all && old.entry != current.entry { result.changed.append(old.relativePath) }
                }
                if !recordsOnly {
                    if !track.openListAvailable { track.openListAvailable = true }
                    skipped.remove(track.id.uuidString)
                }
            } else {
                if !recordsOnly && track.openListAvailable { track.openListAvailable = false }
                if !skipped.contains(track.id.uuidString) {
                    result.missing.append(.init(id: track.id, path: old.relativePath))
                }
            }
        }
        result.missing.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        if !recordsOnly { result.missingFileCount = result.missing.count }
        result.changed = Array(Set(result.changed)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let available = values.filter { !occupied.contains($0.relativePath) }
        if reviewOnly {
            for (track, file) in recorded where file.source == source && manuallyMatched.contains(track.id.uuidString) {
                result.onlineMatchedOwners[file.relativePath] = track.id
            }
            result.onlineAvailablePaths = incoming.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        if separatesRecords {
            if !result.missing.isEmpty {
                result.onlineMatchCandidates = recorded.compactMap { track, file in
                    guard track.id != absorbedID, file.source == source, incoming[file.relativePath] != nil,
                          candidates.contains(track.id.uuidString), track.openListAvailable else { return nil }
                    return file.relativePath
                }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            } else if !reviewOnly {
                candidates.subtract(recorded.compactMap { track, file in
                    track.id != absorbedID && file.source == source ? track.id.uuidString : nil
                })
            }
        }
        if !separatesRecords && !result.missing.isEmpty {
            result.onlineMatchCandidates = available.map(\.relativePath)
            if mode.addsTracks { result.pendingAudio = result.onlineMatchCandidates }
        } else if !recordsOnly && mode.addsTracks {
            var order = (recorded.map { $0.0.defaultOrder }.max() ?? -1) + 1
            for file in available {
                try Task.checkCancellation()
                let track = Track(work: work, relativePath: file.relativePath, duration: nil, defaultOrder: order)
                track.openListFile = try JSONEncoder().encode(file)
                context.insert(track)
                result.added.append(file.relativePath)
                if separatesRecords && !result.missing.isEmpty {
                    candidates.insert(track.id.uuidString)
                    result.onlineMatchCandidates.append(file.relativePath)
                }
                order += 1
            }
        }
        if skipped != previousSkipped {
            if archive == nil { archive = WorkMetadataArchive(WorkOverview()) }
            archive?.openListSkippedTrackIDs = skipped.isEmpty ? nil : skipped.sorted()
            archiveEdited = true
        }
        if candidates != previousCandidates {
            if archive == nil { archive = WorkMetadataArchive(WorkOverview()) }
            archive?.inventoryCandidateTrackIDs = candidates.isEmpty ? nil : candidates.sorted()
            archiveEdited = true
        }
        if archiveEdited { work.overviewArchive = try archive?.encoded() }
        if exclusions != previousExclusions || changesDirectory {
            work.openListExcludedPaths = exclusions.isEmpty ? nil : try JSONEncoder().encode(exclusions.sorted())
        }
        if changesDirectory {
            work.openListSource = try JSONEncoder().encode(source)
            work.openListFolderOverrides = nil
        }
        if replacingSource && !work.usesOpenList { work.usesOpenList = true }
        try beforeCommit?()
        try Task.checkCancellation()
        let didWrite = context.hasChanges
        if didWrite { try context.save() }
        return OpenListSyncChanges(collectionIDs: affectedCollections, memberIDs: affectedMembers, inventory: result, didWrite: didWrite)
    }

    private static func audioFiles(source: OpenListSource, files: [OpenListEntry]) throws -> [OpenListFile] {
        let audio = files.filter { WorkFiles.playableExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }
        let subtitles = OpenListSubtitleIndex(files: files)
        let values = audio.map { OpenListFile(source: source, entry: $0, subtitle: subtitles.match($0)) }
        guard values.allSatisfy(\.valid), Set(values.map(\.relativePath)).count == values.count else { throw OpenListError.invalidResponse }
        return values
    }

    /// 只由后台ModelActor调用。回滚只影响它自己的未提交事务，不使用UI的UndoManager。
    static func write(source: OpenListSource, files: [OpenListEntry], to work: Work, context: ModelContext,
                      beforeCommit: (@Sendable () throws -> Void)? = nil) throws -> OpenListSyncChanges {
        guard !work.isDeleted, work.trashedAt == nil, source.valid else { throw WorkRelinkError.changed }
        let values = try audioFiles(source: source, files: files)
        guard !values.isEmpty || OpenListSource.read(work.openListSource) == source else { throw PendingImportError.noAudio }
        let incoming = try Dictionary(uniqueKeysWithValues: values.map { ($0.relativePath, try JSONEncoder().encode($0)) })
        let encodedSource = try JSONEncoder().encode(source)
        let workID = work.id
        var request = FetchDescriptor<Track>(predicate: #Predicate { $0.work?.id == workID })
        request.relationshipKeyPathsForPrefetching = [\Track.collectionItems]
        let records = try context.fetch(request)
        let remote = records.filter { $0.openListFile != nil }
        // 避免部分系统不能翻译的track?.work?.id多级可选谓词；从已按作品筛选的音轨关系获取。
        let members = remote.flatMap(\.collectionItems).filter { !$0.isDeleted }
        let affected = OpenListSyncChanges(collectionIDs: Array(Set(members.compactMap { $0.collection?.id })), memberIDs: members.map(\.id))
        var grouped: [OpenListSource: [String: [Track]]] = [:]
        for (index, track) in remote.enumerated() {
            guard let file = OpenListFile.read(track.openListFile) else { throw OpenListError.invalidResponse }
            grouped[file.source, default: [:]][file.relativePath, default: []].append(track)
            if index % 32 == 0 { try Task.checkCancellation() }
        }
        var plans: [MergePlan] = []
        for (storedSource, paths) in grouped {
            for (path, group) in paths {
                plans.append(try MergePlan(group: group, currentFile: storedSource == source ? incoming[path] : nil))
                if plans.count % 32 == 0 { try Task.checkCancellation() }
            }
        }
        let currentPaths = Set(plans.filter { $0.currentFile != nil }.map { $0.track.relativePath })
        var next = (remote.map(\.defaultOrder).max() ?? -1) + 1
        try Task.checkCancellation()
        do {
            var deleted: [Track] = []
            var targets: [UUID: Track] = [:]
            for plan in plans {
                try Task.checkCancellation()
                let track = plan.track
                track.playbackSeconds = plan.seconds; track.listeningDays = plan.days
                track.duration = plan.duration
                track.defaultOrder = plan.group.map(\.defaultOrder).min() ?? track.defaultOrder
                if let data = plan.currentFile {
                    track.openListFile = data; track.openListAvailable = true
                    track.laterPosition = plan.group.compactMap(\.laterPosition).min()
                    for original in plan.group { targets[original.id] = track }
                } else {
                    // 只留统计及其所属路径；不再保留续播、待听、合集或旧文件版本。
                    track.openListAvailable = false; track.listeningPosition = 0; track.laterPosition = nil
                    track.defaultOrder = 0
                }
                deleted += plan.group.filter { $0.id != track.id }
                if plan.currentFile == nil && !plan.hasStatistics { deleted.append(track) }
            }
            // 先迁移有效引用，再拆开要删除的关系，避免级联误删已迁移的合集成员。
            var removedMembers: [TrackCollectionItem] = []
            for item in members {
                try Task.checkCancellation()
                if let id = item.track?.id, let target = targets[id] { item.track = target }
                else { removedMembers.append(item) }
            }
            let removedIDs = Set(removedMembers.map(\.id))
            let keptMembers = members.filter { !removedIDs.contains($0.id) }
            for group in Dictionary(grouping: keptMembers, by: { $0.collection?.id }).values {
                var seen = Set<UUID>()
                for item in group.sorted(by: memberOrder) {
                    if let id = item.track?.id, !seen.insert(id).inserted { removedMembers.append(item) }
                }
            }
            for item in removedMembers {
                try Task.checkCancellation()
                item.track = nil; item.collection = nil; context.delete(item)
            }
            for track in deleted {
                try Task.checkCancellation()
                track.collectionItems = []; track.work = nil; context.delete(track)
            }
            for value in values where !currentPaths.contains(value.relativePath) {
                try Task.checkCancellation()
                let track = Track(work: work, relativePath: value.relativePath, duration: nil, defaultOrder: next)
                next += 1; track.openListFile = incoming[value.relativePath]; context.insert(track)
            }
            if OpenListSource.read(work.openListSource) != source {
                work.openListExcludedPaths = nil; work.openListFolderOverrides = nil
            }
            work.openListSource = encodedSource; work.usesOpenList = true
            try beforeCommit?()
            try Task.checkCancellation()
            try context.save()
            return affected
        } catch {
            context.rollback()
            throw error
        }
    }

    private struct MergePlan {
        let group: [Track]
        let track: Track
        let currentFile: Data?
        let seconds: Double
        let days: Data?
        let duration: Double?
        var hasStatistics: Bool { seconds > 0 || days != nil || duration != nil || track.lastListenedAt != nil }
        init(group: [Track], currentFile: Data?) throws {
            self.group = group; self.currentFile = currentFile
            track = group.min(by: OpenListAssociation.preferredTrack)!
            guard group.allSatisfy({ $0.playbackSeconds.isFinite && $0.playbackSeconds >= 0 && ($0.listeningDays.map(ListeningHistory.valid) ?? true) }) else { throw OpenListError.invalidResponse }
            seconds = group.reduce(0) { $0 + $1.playbackSeconds }
            var totals: [String: Double] = [:]
            for item in group {
                for day in ListeningHistory.decode(item.listeningDays) { totals[day.day, default: 0] += day.seconds }
            }
            guard seconds.isFinite, totals.values.allSatisfy(\.isFinite) else { throw OpenListError.invalidResponse }
            days = totals.isEmpty ? nil : try JSONEncoder().encode(totals.keys.sorted().map { ListeningDay(day: $0, seconds: totals[$0]!) })
            duration = ([track] + group.sorted { $0.defaultOrder < $1.defaultOrder }).compactMap(\.duration).first { $0.isFinite && $0 >= 0 }
        }
    }
    private static func memberOrder(_ left: TrackCollectionItem, _ right: TrackCollectionItem) -> Bool {
        if left.position != right.position { return left.position < right.position }
        if left.addedAt != right.addedAt { return left.addedAt < right.addedAt }
        return left.id.uuidString < right.id.uuidString
    }
    /// 同步前的旧库展示也按路径去重；同步时将重复统计归并并删除冗余记录。
    nonisolated static func uniqueTracks(_ tracks: [Track]) -> [Track] {
        let groups = Dictionary(grouping: tracks) { track in
            OpenListFile.read(track.openListFile)?.relativePath ?? track.relativePath
        }
        return groups.values.compactMap { group in
            group.min(by: preferredTrack)
        }.sorted {
            if $0.defaultOrder != $1.defaultOrder { return $0.defaultOrder < $1.defaultOrder }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private nonisolated static func preferredTrack(_ left: Track, _ right: Track) -> Bool {
                let leftDate = left.lastListenedAt ?? .distantPast
                let rightDate = right.lastListenedAt ?? .distantPast
                if leftDate != rightDate { return leftDate > rightDate }
                let leftHasProgress = left.listeningPosition > 0 || left.playbackSeconds > 0 || left.listeningDays != nil
                let rightHasProgress = right.listeningPosition > 0 || right.playbackSeconds > 0 || right.listeningDays != nil
                if leftHasProgress != rightHasProgress { return leftHasProgress }
                if left.defaultOrder != right.defaultOrder { return left.defaultOrder < right.defaultOrder }
                return left.id.uuidString < right.id.uuidString
    }

    @MainActor static func select(openList: Bool, for work: Work, context: ModelContext) throws {
        guard !runningWorks.contains(work.id) else { throw OpenListSyncError.alreadyRunning }
        guard !openList || OpenListSource.read(work.openListSource) != nil else { throw OpenListError.missing }
        let previous = work.usesOpenList; work.usesOpenList = openList
        do { try context.save() } catch { work.usesOpenList = previous; throw error }
    }
}
