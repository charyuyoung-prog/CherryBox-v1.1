import Foundation
import SwiftData

@MainActor enum LightBackupRestore {
    nonisolated enum Mode: String, CaseIterable, Identifiable, Sendable { case replace = "A 完整覆盖", update = "B 更新现有档案"; var id: String { rawValue } }
    nonisolated struct Plan: Sendable {
        let manifest: BackupManifest
        let current: Data
        let destinations: [UUID: String]
        let imageDirectories: [UUID: String]
        let conflicts: [String]
        let summary: String
        let mode: Mode
        let fileStates: [String: String]
        var scoped = false
        var sourcePaths: [String: String] = [:]
    }
    static func fingerprint(_ context: ModelContext) throws -> Data {
        var value = try BackupLibrary.snapshot(context, includePersonEntries: true)
        value.createdAt = Date(timeIntervalSince1970: 0)
        value.works.sort { $0.id.uuidString < $1.id.uuidString }
        for i in value.works.indices { value.works[i].tracks.sort { $0.id.uuidString < $1.id.uuidString } }
        value.workLists.sort { $0.id.uuidString < $1.id.uuidString }; value.trackCollections.sort { $0.id.uuidString < $1.id.uuidString }
        for i in value.workLists.indices { value.workLists[i].items.sort { $0.id.uuidString < $1.id.uuidString } }
        for i in value.trackCollections.indices { value.trackCollections[i].items.sort { $0.id.uuidString < $1.id.uuidString } }
        value.pickProfiles?.sort { $0.catalogID < $1.catalogID }
        if let count = value.pickProfiles?.count { for i in 0..<count { value.pickProfiles?[i].linkedWorkIDs.sort { $0.uuidString < $1.uuidString } } }
        return try BackupManifest.encoder().encode(value)
    }
    static func plan(_ manifest: BackupManifest, mode: Mode, context: ModelContext) throws -> Plan {
        guard manifest.isLightweight else { throw BackupError.invalid }
        try manifest.validate()
        let current = try BackupLibrary.snapshot(context)
        if manifest.singleWorkExport != nil,
           !current.works.isEmpty || !current.workLists.isEmpty || !current.trackCollections.isEmpty || current.pickProfiles?.isEmpty == false {
            throw BackupError.singleWorkNeedsEmptyLibrary
        }
        let existing = Dictionary(uniqueKeysWithValues: current.works.map { ($0.id, $0) })
        var destinations: [UUID: String] = [:], conflicts = Set<String>()
        var imageDirectories: [UUID: String] = [:]
        let legacyWorkIDs = Set(manifest.files.map(\.workID))
        for work in manifest.works {
            if mode == .update, let old = existing[work.id], !old.mediaDirectory.isEmpty {
                destinations[work.id] = old.mediaDirectory
            } else { destinations[work.id] = work.mediaDirectory.isEmpty ? "" : "Media/" + UUID().uuidString }
            if legacyWorkIDs.contains(work.id), let path = destinations[work.id] {
                imageDirectories[work.id] = BackupManifest.mediaPath(path) ? path : "Media/" + UUID().uuidString
            }
            if existing[work.id] != nil || current.works.contains(where: { $0.customTitle == work.customTitle && !$0.customTitle.isEmpty || $0.officialTitle == work.officialTitle && !$0.officialTitle.isEmpty }) {
                conflicts.insert("作品：" + (work.customTitle.isEmpty ? work.officialTitle : work.customTitle))
            }
        }
        for list in manifest.workLists where current.workLists.contains(where: { $0.id == list.id || $0.name == list.name }) { conflicts.insert("收藏夹：" + list.name) }
        for list in manifest.trackCollections where current.trackCollections.contains(where: { $0.id == list.id || $0.name == list.name }) { conflicts.insert("播放列表：" + list.name) }
        for profile in manifest.pickProfiles ?? [] where (current.pickProfiles ?? []).contains(where: { $0.catalogID == profile.catalogID || ($0.customName != nil && $0.customName == profile.customName) }) {
            conflicts.insert("人物：" + (profile.customName ?? profile.catalogID))
        }
        let fileStates = try imageStates(manifest, directories: imageDirectories)
        for (path, state) in fileStates where state != "missing" {
            conflicts.insert("图片：" + URL(fileURLWithPath: path).lastPathComponent)
        }
        let incomingIDs = Set(manifest.works.map(\.id)), oldIDs = Set(current.works.map(\.id))
        let removedLists = Set(current.workLists.map(\.id)).subtracting(Set(manifest.workLists.map(\.id))).count
        let removedCollections = Set(current.trackCollections.map(\.id)).subtracting(Set(manifest.trackCollections.map(\.id))).count
        let removedProfiles = Set((current.pickProfiles ?? []).map(\.catalogID)).subtracting(Set((manifest.pickProfiles ?? []).map(\.catalogID))).count
        let summary = "新增 \(incomingIDs.subtracting(oldIDs).count) 部 · 更新 \(incomingIDs.intersection(oldIDs).count) 部 · 删除 \(oldIDs.subtracting(incomingIDs).count) 部档案；恢复 \(manifest.works.flatMap(\.tracks).count) 条音轨记录；删除 \(removedLists) 个收藏夹、\(removedCollections) 个播放列表、\(removedProfiles) 份人物整理。音视频文件不删除。"
        return Plan(manifest: manifest, current: try fingerprint(context), destinations: destinations, imageDirectories: imageDirectories,
                    conflicts: conflicts.sorted(), summary: summary, mode: mode, fileStates: fileStates)
    }
    nonisolated static func imageTargets(_ manifest: BackupManifest, directories: [UUID: String]) throws -> [(String, URL)] {
        let assets = ArchiveAssets.root()
        var targets = try manifest.files.map { file -> (String, URL) in
            guard let path = directories[file.workID], BackupManifest.mediaPath(path) else { throw BackupError.invalid }
            return (file.archivePath, try BackupArchive.safeURL(path + "/" + file.path, in: assets))
        }
        targets += try (manifest.greetingImages ?? []).map {
            ($0.archivePath, try BackupArchive.safeURL("GreetingImages/" + $0.filename, in: assets))
        }
        targets += try (manifest.archiveImages ?? []).map {
            ($0.archivePath, try BackupArchive.safeURL($0.path, in: assets))
        }
        return targets
    }
    nonisolated static func imageStates(_ manifest: BackupManifest, directories: [UUID: String]) throws -> [String: String] {
        let targets = try imageTargets(manifest, directories: directories).map(\.1)
        guard Set(targets.map { BackupManifest.canonical($0.path) }).count == targets.count else { throw BackupError.conflict }
        var states: [String: String] = [:]
        for target in targets {
            if FileManager.default.fileExists(atPath: target.path) {
                let value = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
                guard value.isRegularFile == true, value.isSymbolicLink != true else { throw BackupError.unsafePath }
                states[target.path] = "\(value.fileSize ?? -1):\(value.contentModificationDate?.timeIntervalSince1970.bitPattern ?? 0)"
            } else { states[target.path] = "missing" }
        }
        return states
    }
    /// 此方法不挂起；先保存原编辑，失败只回滚本次恢复的模型修改。
    static func apply(_ plan: Plan, context: ModelContext, workCounts: [UUID: (Int, Int)] = [:],
                      workMediaFiles: [UUID: [String]] = [:]) throws {
        guard try fingerprint(context) == plan.current else { throw BackupError.conflict }
        let autosave = context.autosaveEnabled; context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        var works = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Work>()).map { ($0.id, $0) })
        var tracks = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Track>()).map { ($0.id, $0) })
        var lists = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<WorkList>()).map { ($0.id, $0) })
        var collections = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<TrackCollection>()).map { ($0.id, $0) })
        var profiles = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<PickProfile>()).map { ($0.catalogID, $0) })
        var members = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<WorkListItem>()).map { ($0.id, $0) })
        var trackMembers = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<TrackCollectionItem>()).map { ($0.id, $0) })
        do {
            for value in plan.manifest.works {
                let w: Work
                if let old = works[value.id] { w = old }
                else { w = Work(customTitle: value.customTitle); w.id = value.id; context.insert(w); works[value.id] = w }
                let localMappings = WorkMetadataArchive.read(w.overviewArchive)?.audioFilePaths
                w.officialTitle = value.officialTitle; w.customTitle = value.customTitle; w.salesPlatform = value.salesPlatform
                w.customSynopsis = value.customSynopsis; w.customCharacters = value.customCharacters
                w.excludedAudioPaths = value.excludedAudioPaths; w.documentOrganization = value.documentOrganization
                w.customCV = value.customCV; w.customCVAliases = value.customCVAliases; w.customRoleCVs = value.customRoleCVs
                w.openListSource = value.openListSource; w.usesOpenList = value.usesOpenList ?? false
                w.openListExcludedPaths = value.openListExcludedPaths; w.openListFolderOverrides = value.openListFolderOverrides
                w.restoredListening = value.restoredListening
                w.overviewArchive = value.overviewArchive; w.playerArtworkPlacements = value.playerArtworkPlacements
                w.importedAt = value.importedAt; w.favorite = value.favorite; w.isHidden = value.isHidden; w.trashedAt = value.trashedAt
                w.isPinnedToHome = value.isPinnedToHome; w.audioFolderOverrides = value.audioFolderOverrides
                let destination = plan.destinations[value.id] ?? ""
                let keepsLocalSource = plan.mode == .update && !destination.isEmpty && w.mediaDirectory == destination
                let localPaths = Dictionary(uniqueKeysWithValues: w.localTracks.map { ($0.id, $0.relativePath) })
                // 对应表属于目标设备已经核对的来源，不用旧备份的文件名覆盖当前关联。
                if !plan.scoped && !keepsLocalSource { w.libraryScanPath = nil }
                w.mediaDirectory = destination; w.trackRecordsVersion = value.trackRecordsVersion
                let imageDirectory = plan.imageDirectories[value.id]
                if !plan.scoped && (w.overviewArchive != nil || imageDirectory != nil) {
                    var archive = WorkMetadataArchive.read(w.overviewArchive) ?? WorkMetadataArchive(WorkOverview())
                    archive.legacyImageDirectory = imageDirectory
                    // 旧设备的路径只保留为音轨记录；展示索引用目标设备实际文件重建。
                    archive.mediaFiles = workMediaFiles[value.id] ?? []
                    if keepsLocalSource, plan.manifest.version == 4 || !BackupManifest.mediaPath(destination) {
                        archive.audioFilePaths = Dictionary(uniqueKeysWithValues: value.tracks.compactMap { track in
                            guard track.openListFile == nil else { return nil }
                            let path = track.relativePath
                            if localPaths[track.id] != path { return (path, "") }
                            guard let file = localMappings?[path] else { return nil }
                            return (path, file)
                        })
                    }
                    w.overviewArchive = try archive.encoded()
                }
                // 文件安装提供实际数量，轻量包不假装携带了音频。
                if plan.scoped { w.fileCount = value.fileCount; w.audioCount = value.audioCount }
                else if let counts = workCounts[value.id] { w.fileCount = counts.0; w.audioCount = counts.1 }
                else { w.fileCount = 0; w.audioCount = 0 }
                for item in value.tracks {
                    let t: Track
                    if let old = tracks[item.id] { t = old; t.work = w }
                    else { t = Track(work: w, relativePath: item.relativePath, duration: item.duration, defaultOrder: item.defaultOrder); t.id = item.id; context.insert(t); tracks[item.id] = t }
                    t.openListFile = item.openListFile; t.openListAvailable = item.openListAvailable ?? true
                    t.relativePath = item.relativePath; t.duration = item.duration; t.defaultOrder = item.defaultOrder
                    t.listeningPosition = item.listeningPosition; t.playbackSeconds = item.playbackSeconds ?? 0
                    t.listeningDays = item.listeningDays; t.lastListenedAt = item.lastListenedAt; t.laterPosition = item.laterPosition
                }
            }
            for value in plan.manifest.workLists {
                let list: WorkList
                if let old = lists[value.id] { list = old }
                else { list = WorkList(name: value.name, position: value.position); list.id = value.id; context.insert(list); lists[value.id] = list }
                list.name = value.name; list.detail = value.detail; list.coverWorkID = value.coverWorkID; list.usesCustomOrder = value.usesCustomOrder
                list.createdAt = value.createdAt; list.updatedAt = value.updatedAt; list.lastListenedAt = value.lastListenedAt; list.position = value.position
                for member in value.items {
                    let item: WorkListItem
                    if let old = members[member.id] { item = old; item.list = list; item.work = member.targetID.flatMap { works[$0] } }
                    else { item = WorkListItem(list: list, work: member.targetID.flatMap { works[$0] }, position: member.position); item.id = member.id; context.insert(item); members[member.id] = item }
                    item.review = member.review ?? ""
                    item.position = member.position; item.addedAt = member.addedAt
                }
            }
            for value in plan.manifest.trackCollections {
                let list: TrackCollection
                if let old = collections[value.id] { list = old }
                else { list = TrackCollection(name: value.name, position: value.position); list.id = value.id; context.insert(list); collections[value.id] = list }
                list.name = value.name; list.detail = value.detail; list.coverWorkID = value.coverWorkID
                list.createdAt = value.createdAt; list.updatedAt = value.updatedAt; list.lastListenedAt = value.lastListenedAt; list.position = value.position
                for member in value.items {
                    let item: TrackCollectionItem
                    if let old = trackMembers[member.id] { item = old; item.collection = list; item.track = member.targetID.flatMap { tracks[$0] } }
                    else { item = TrackCollectionItem(collection: list, track: member.targetID.flatMap { tracks[$0] }, position: member.position); item.id = member.id; context.insert(item); trackMembers[member.id] = item }
                    item.position = member.position; item.addedAt = member.addedAt
                }
            }
            for value in plan.manifest.pickProfiles ?? [] {
                let profile: PickProfile
                if let old = profiles[value.catalogID] { profile = old }
                else { profile = PickProfile(catalogID: value.catalogID); context.insert(profile); profiles[value.catalogID] = profile }
                profile.trashedAt = value.trashedAt; profile.permanentlyDeleted = value.permanentlyDeleted ?? false
                profile.mergedIntoCatalogID = value.mergedIntoCatalogID; profile.trashName = value.trashName; profile.excludedWorkIDs = value.excludedWorkIDs
                profile.isFavorite = value.isFavorite ?? false; profile.automaticIdentityName = value.automaticIdentityName
                profile.sourceWorkID = value.sourceWorkID; profile.customName = value.customName; profile.customActor = value.customActor
                profile.customFields = value.customFields; profile.customIntroduction = value.customIntroduction; profile.silhouette = value.silhouette
                profile.detailLayout = value.detailLayout
                profile.customTags = value.customTags; profile.customPhoto = value.customPhoto; profile.linkedWorks = value.linkedWorkIDs.compactMap { works[$0] }
                if plan.mode == .replace || plan.manifest.archivesPersonEntries == true {
                    profile.archivedEntryData = value.archivedEntryData
                } else if profile.permanentlyDeleted {
                    profile.archivedEntryData = nil
                }
            }
            let workIDs = Set(plan.manifest.works.map(\.id)), trackIDs = Set(plan.manifest.works.flatMap(\.tracks).map(\.id))
            let listIDs = Set(plan.manifest.workLists.map(\.id)), collectionIDs = Set(plan.manifest.trackCollections.map(\.id))
            let profileIDs = Set((plan.manifest.pickProfiles ?? []).map(\.catalogID))
            let memberIDs = Set(plan.manifest.workLists.flatMap(\.items).map(\.id)), trackMemberIDs = Set(plan.manifest.trackCollections.flatMap(\.items).map(\.id))
            if plan.scoped {
                for (id, item) in members where item.list.map({ listIDs.contains($0.id) }) == true && !memberIDs.contains(id) {
                    context.delete(item)
                }
                for (id, item) in trackMembers where item.collection.map({ collectionIDs.contains($0.id) }) == true && !trackMemberIDs.contains(id) {
                    context.delete(item)
                }
            } else {
                for (id, item) in members where !memberIDs.contains(id) { context.delete(item) }
                for (id, item) in trackMembers where !trackMemberIDs.contains(id) { context.delete(item) }
                for (id, item) in profiles where !profileIDs.contains(id) { context.delete(item) }
                for (id, item) in lists where !listIDs.contains(id) { context.delete(item) }
                for (id, item) in collections where !collectionIDs.contains(id) { context.delete(item) }
                for (id, item) in tracks where !trackIDs.contains(id) { context.delete(item) }
                for (id, item) in works where !workIDs.contains(id) { context.delete(item) }
            }
            let tagRecord = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
            if plan.mode == .replace || plan.manifest.tagLibrary != nil || plan.manifest.deletedTagLibraryIDs != nil || plan.manifest.tagLibraryOrder != nil || plan.manifest.tagCategoryTexts != nil {
                if let old = tagRecord?.definitions, !PickTags.valid(old) { throw BackupError.invalid }
                if let old = tagRecord?.deletedTagIDs, !PickTagLibraryStore.validDeletedIDs(old) { throw BackupError.invalid }
                if let old = tagRecord?.tagOrder, !PickTagLibraryStore.validOrder(old) { throw BackupError.invalid }
                if let old = tagRecord?.categoryTexts, !PickTagCategoryTexts.valid(old) { throw BackupError.invalid }
                let incoming = PickTags.read(plan.manifest.tagLibrary)
                let incomingDeleted = PickTagLibraryStore.deletedIDs(plan.manifest.deletedTagLibraryIDs)
                let deleted = plan.mode == .replace ? incomingDeleted
                    : incomingDeleted.union(PickTagLibraryStore.deletedIDs(tagRecord?.deletedTagIDs)).subtracting(Set(incoming.map(\.id)))
                let tags = (plan.mode == .replace ? incoming : PickTags.unique(incoming + PickTags.read(tagRecord?.definitions)))
                    .filter { !deleted.contains($0.id) }
                let order = PickTagLibraryStore.mergedOrder(preferred: plan.manifest.tagLibraryOrder,
                    fallback: plan.mode == .replace ? nil : tagRecord?.tagOrder, deleted: deleted)
                let texts = PickTagCategoryTexts.read(plan.manifest.tagCategoryTexts).values.merging(
                    PickTagCategoryTexts.read(plan.mode == .replace ? nil : tagRecord?.categoryTexts).values, uniquingKeysWith: { incoming, _ in incoming })
                if !tags.isEmpty || !deleted.isEmpty || !order.isEmpty || !texts.isEmpty || tagRecord != nil {
                    let record = tagRecord ?? PickTagLibraryRecord()
                    if tagRecord == nil { context.insert(record) }
                    record.definitions = tags.isEmpty ? nil : try JSONEncoder().encode(tags)
                    record.deletedTagIDs = deleted.isEmpty ? nil : try JSONEncoder().encode(deleted.sorted())
                    record.tagOrder = order.isEmpty ? nil : try JSONEncoder().encode(order)
                    record.categoryTexts = texts.isEmpty ? nil : try JSONEncoder().encode(texts)
                }
            }
            try context.save()
            MediaContentChanges.shared.libraryWasRestored()
        } catch { context.rollback(); throw error }
    }
}

extension LightBackupRestore {
    static func scopedPlan(_ incoming: BackupManifest, targets: [UUID: UUID], eligible: Set<UUID>,
                           categories: Set<ArchiveRestoreCategory>, handling: ArchiveRestoreHandling,
                           context: ModelContext) throws -> Plan {
        let current = try BackupLibrary.snapshot(context, includePersonEntries: true)
        let currentWorks = Dictionary(uniqueKeysWithValues: current.works.map { ($0.id, $0) })
        let existingTrackOwners = Dictionary(uniqueKeysWithValues: current.works.flatMap { work in work.tracks.map { ($0.id, work.id) } })
        var workIDs = targets
        var trackIDs: [UUID: UUID] = [:]
        var selected = Set<UUID>()
        var destinations: [UUID: String] = [:], imageDirectories: [UUID: String] = [:]
        var sourcePaths: [String: String] = [:]
        var output = incoming
        output.works = []; output.workLists = []; output.trackCollections = []; output.pickProfiles = []
        output.files = []; output.archiveImages = []; output.greetingImages = categories.contains(.images) && categories.contains(.settings) ? incoming.greetingImages : nil
        output.archivesPersonEntries = true
        output.tagLibrary = categories.contains(.tags) ? incoming.tagLibrary : nil
        output.deletedTagLibraryIDs = categories.contains(.tags) ? incoming.deletedTagLibraryIDs : nil
        output.tagLibraryOrder = categories.contains(.tags) ? incoming.tagLibraryOrder : nil
        output.tagCategoryTexts = categories.contains(.tags) ? incoming.tagCategoryTexts : nil
        for source in incoming.works where eligible.contains(source.id) {
            let id = targets[source.id] ?? source.id
            let old = currentWorks[id]
            if old == nil {
                guard handling != .existing else { continue }
                workIDs[source.id] = id
            }
            let writable = old == nil || handling != .newOnly
            var work = old ?? BackupWork(id: id, officialTitle: source.officialTitle, customTitle: source.customTitle,
                                          importedAt: source.importedAt, favorite: false, isHidden: false, isPinnedToHome: false,
                                          mediaDirectory: "", fileCount: 0, audioCount: 0, trackRecordsVersion: 1, tracks: [])
            let saved = WorkMetadataArchive.read(source.overviewArchive) ?? WorkMetadataArchive(WorkOverview())
            var archive = WorkMetadataArchive.read(work.overviewArchive) ?? WorkMetadataArchive(WorkOverview())
            let restoreMetadata = writable && categories.contains(.metadata)
            let purchaseKeys = ["购入时间", "购入日期", "购入价"]
            if restoreMetadata {
                work.officialTitle = source.officialTitle; work.customTitle = source.customTitle
                work.customSynopsis = source.customSynopsis; work.customCharacters = source.customCharacters
                work.customCV = source.customCV; work.customCVAliases = source.customCVAliases
                work.customRoleCVs = source.customRoleCVs
                let previousFields = archive.fields, previousUserFields = archive.userFields
                archive.fields = saved.fields; archive.userFields = saved.userFields
                for key in purchaseKeys {
                    archive.fields[key] = previousFields[key]
                    if archive.userFields == nil { archive.userFields = [:] }
                    archive.userFields?[key] = previousUserFields?[key]
                }
                archive.importFallbackTitle = saved.importFallbackTitle
                archive.synopsis = saved.synopsis; archive.characters = saved.characters; archive.appreciation = saved.appreciation
                archive.characterIntroductionOrigins = saved.characterIntroductionOrigins
                archive.roleAliases = saved.roleAliases; archive.sourceNameAliases = saved.sourceNameAliases
                archive.dlsiteDescription = saved.dlsiteDescription
                archive.isUserUpdate = true
            }
            if old == nil || restoreMetadata {
                work.salesPlatform = source.salesPlatform
                if let code = saved.fields["车牌"] { archive.fields["车牌"] = code }
                archive.codeFromFilename = saved.codeFromFilename
            }
            if writable && categories.contains(.purchases) {
                for key in purchaseKeys {
                    archive.fields[key] = saved.fields[key]
                    if archive.userFields == nil { archive.userFields = [:] }
                    archive.userFields?[key] = saved.userFields?[key]
                }
            }
            let restoreTracks = writable && categories.contains(.tracks)
            if old == nil && (restoreTracks || categories.contains(.listening)) {
                work.openListSource = source.openListSource
                work.usesOpenList = source.usesOpenList
            }
            let restoreListening = writable && categories.contains(.listening)
            if restoreTracks {
                work.audioFolderOverrides = source.audioFolderOverrides
                work.openListFolderOverrides = source.openListFolderOverrides
                work.excludedAudioPaths = source.excludedAudioPaths
                work.openListExcludedPaths = source.openListExcludedPaths
            }
            let byID = Dictionary(uniqueKeysWithValues: work.tracks.enumerated().map { ($0.element.id, $0.offset) })
            let byPath = Dictionary(grouping: work.tracks.indices) { work.tracks[$0].relativePath }
            var usedTracks = Set<UUID>()
            for item in source.tracks {
                let pathMatches = (byPath[item.relativePath] ?? []).filter { (work.tracks[$0].openListFile == nil) == (item.openListFile == nil) }
                let index = byID[item.id] ?? (pathMatches.count == 1 ? pathMatches.first : nil)
                if let index {
                    let target = work.tracks[index].id
                    if usedTracks.insert(target).inserted { trackIDs[item.id] = target }
                    else { throw BackupError.conflict }
                    if restoreTracks {
                        work.tracks[index].defaultOrder = item.defaultOrder
                        if archive.trackEdits == nil { archive.trackEdits = [:] }
                        archive.trackEdits?[target.uuidString] = saved.trackEdits?[item.id.uuidString]
                        if archive.trackTags == nil { archive.trackTags = [:] }
                        archive.trackTags?[work.tracks[index].relativePath] = saved.trackTags?[item.relativePath]
                    }
                    if restoreListening {
                        work.tracks[index].listeningPosition = item.listeningPosition
                        work.tracks[index].lastListenedAt = item.lastListenedAt
                        work.tracks[index].playbackSeconds = item.playbackSeconds
                        work.tracks[index].listeningDays = item.listeningDays
                    }
                    if restoreTracks || restoreListening { work.tracks[index].laterPosition = item.laterPosition }
                } else if restoreTracks || (old == nil && restoreListening) {
                    guard existingTrackOwners[item.id] == nil else { throw BackupError.conflict }
                    var track = item
                    if !restoreListening {
                        track.listeningPosition = 0; track.lastListenedAt = nil; track.playbackSeconds = 0; track.listeningDays = nil
                    }
                    if item.openListFile != nil { track.openListAvailable = false }
                    if item.openListFile == nil {
                        if archive.audioFilePaths == nil { archive.audioFilePaths = [:] }
                        archive.audioFilePaths?[item.relativePath] = ""
                    }
                    work.tracks.append(track); trackIDs[item.id] = item.id
                    if restoreTracks {
                        if archive.trackEdits == nil { archive.trackEdits = [:] }
                        if archive.trackTags == nil { archive.trackTags = [:] }
                        archive.trackEdits?[item.id.uuidString] = saved.trackEdits?[item.id.uuidString]
                        archive.trackTags?[item.relativePath] = saved.trackTags?[item.relativePath]
                    }
                }
            }
            if restoreListening {
                let counters = Dictionary(uniqueKeysWithValues: work.tracks.map {
                    ($0.id.uuidString, WorkListeningHistory.track(seconds: $0.playbackSeconds ?? 0, days: $0.listeningDays, last: $0.lastListenedAt))
                })
                let history = WorkListeningRecord.history(source)
                guard history.valid else { throw BackupError.invalid }
                work.restoredListening = try BackupManifest.encoder().encode(WorkListeningRecord(history: history, counters: counters))
            }
            if writable && categories.contains(.lists) {
                work.favorite = source.favorite; work.isPinnedToHome = source.isPinnedToHome
            }
            if writable && categories.contains(.tags) { work.isHidden = source.isHidden }
            if writable && categories.contains(.images) {
                func relocated(_ image: ArchivedWorkImage) -> ArchivedWorkImage {
                    ArchivedWorkImage(owner: id, filename: image.filename)
                }
                archive.coverImage = saved.coverImage.map(relocated)
                archive.roleImages = saved.roleImages?.mapValues(relocated)
                archive.documentImages = saved.documentImages?.mapValues(relocated)
                archive.coverFollowingRoleIDs = saved.coverFollowingRoleIDs
                archive.coverSelectionFrozen = saved.coverSelectionFrozen
                work.playerArtworkPlacements = source.playerArtworkPlacements
                work.documentOrganization = source.documentOrganization
                archive.imagePaths = nil
                archive.defaultCoverPath = nil
                archive.legacyImageDirectory = nil
                let legacy = incoming.files.filter { $0.workID == source.id && ArchiveAssets.imageExtensions.contains(($0.path as NSString).pathExtension.lowercased()) }
                if !legacy.isEmpty {
                    let directory = "Media/" + UUID().uuidString
                    imageDirectories[id] = directory; archive.legacyImageDirectory = directory
                    archive.defaultCoverPath = saved.defaultCoverPath
                    archive.imagePaths = saved.imagePaths
                    for item in legacy {
                        var mapped = item; mapped.workID = id
                        sourcePaths[mapped.archivePath] = item.archivePath
                        output.files.append(mapped)
                    }
                }
                let prefix = "Works/" + source.id.uuidString + "/Images/"
                for item in incoming.archiveImages ?? [] where item.path.hasPrefix(prefix) {
                    var mapped = item; mapped.path = "Works/" + id.uuidString + "/Images/" + item.path.dropFirst(prefix.count)
                    sourcePaths[mapped.archivePath] = item.archivePath
                    output.archiveImages?.append(mapped)
                }
            }
            if writable {
                work.overviewArchive = try archive.encoded()
                output.works.append(work)
                selected.insert(source.id)
                destinations[id] = work.mediaDirectory
            }
        }
        if categories.contains(.lists) {
            func lists(_ input: [BackupList], existing: [BackupList], mapping: [UUID: UUID]) throws -> [BackupList] {
                let prior = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
                let owners = Dictionary(uniqueKeysWithValues: existing.flatMap { list in list.items.map { ($0.id, list.id) } })
                return try input.compactMap { value in
                    if handling == .newOnly && prior[value.id] != nil { return nil }
                    var list = value
                    list.coverWorkID = list.coverWorkID.flatMap { workIDs[$0] }
                    list.items = try list.items.compactMap { value in
                        guard let target = value.targetID.flatMap({ mapping[$0] }) else { return nil }
                        guard owners[value.id] == nil || owners[value.id] == list.id else { throw BackupError.conflict }
                        var member = value; member.targetID = target
                        return member
                    }
                    if list.items.isEmpty && !value.items.isEmpty { return nil }
                    if list.items.count < value.items.count, let old = prior[list.id] {
                        let keptIDs = Set(list.items.map(\.id))
                        let keptTargets = Set(list.items.compactMap(\.targetID))
                        list.items += old.items.filter { member in
                            !keptIDs.contains(member.id) && member.targetID.map { !keptTargets.contains($0) } == true
                        }
                    }
                    return list
                }
            }
            output.workLists = try lists(incoming.workLists, existing: current.workLists, mapping: workIDs)
            output.trackCollections = try lists(incoming.trackCollections, existing: current.trackCollections, mapping: trackIDs)
        }
        let existingProfiles = Dictionary(uniqueKeysWithValues: (current.pickProfiles ?? []).map { ($0.catalogID, $0) })
        for source in incoming.pickProfiles ?? [] {
            let old = existingProfiles[source.catalogID]
            let related = Set(source.linkedWorkIDs + [source.sourceWorkID].compactMap { $0 })
            guard !related.isDisjoint(with: selected),
                  !categories.isDisjoint(with: [.metadata, .tags, .images]),
                  old != nil || categories.contains(.metadata),
                  source.permanentlyDeleted != true, source.trashedAt == nil, source.mergedIntoCatalogID == nil,
                  old?.permanentlyDeleted != true, old?.trashedAt == nil, old?.mergedIntoCatalogID == nil,
                  handling != .newOnly || old == nil else { continue }
            var profile = old ?? source
            profile.isFavorite = categories.contains(.lists) ? source.isFavorite : old?.isFavorite
            if categories.contains(.metadata) {
                profile.customName = source.customName; profile.customActor = source.customActor
                profile.automaticIdentityName = source.automaticIdentityName
                profile.customFields = source.customFields; profile.customIntroduction = source.customIntroduction
                profile.detailLayout = source.detailLayout
                profile.linkedWorkIDs = Set((old?.linkedWorkIDs ?? []) + source.linkedWorkIDs.compactMap { workIDs[$0] })
                    .sorted { $0.uuidString < $1.uuidString }
                profile.sourceWorkID = source.sourceWorkID.flatMap { workIDs[$0] } ?? old?.sourceWorkID
                if var entry = DetachedPickArchive.read(source.archivedEntryData) {
                    if !categories.contains(.images) { entry.coverAsset = DetachedPickArchive.read(old?.archivedEntryData)?.coverAsset }
                    profile.archivedEntryData = try BackupManifest.encoder().encode(entry)
                } else { profile.archivedEntryData = old?.archivedEntryData }
                profile.excludedWorkIDs = old?.excludedWorkIDs
            }
            profile.customTags = categories.contains(.tags) ? source.customTags : old?.customTags
            if categories.contains(.images) {
                if let photo = PickPhoto.read(source.customPhoto), photo.assetFilename == nil {
                    profile.customPhoto = old?.customPhoto; profile.silhouette = old?.silhouette
                } else {
                    profile.customPhoto = source.customPhoto; profile.silhouette = source.silhouette
                }
            } else {
                profile.customPhoto = old?.customPhoto; profile.silhouette = old?.silhouette
            }
            output.pickProfiles?.append(profile)
        }
        if categories.contains(.images) {
            let portraitPaths = try output.adoptedImagePaths().filter { $0.hasPrefix("ProfileImages/") }
            output.archiveImages?.append(contentsOf: (incoming.archiveImages ?? []).filter { portraitPaths.contains($0.path) })
        }
        if categories.contains(.settings) && !categories.contains(.images) {
            for key in [HomeGreetingPreferences.key, HomeGreetingPreferences.landscapeKey] {
                output.preferences.strings.removeValue(forKey: key)
            }
        }
        let states = try imageStates(output, directories: imageDirectories)
        let newCount = output.works.filter { currentWorks[$0.id] == nil }.count
        return Plan(manifest: output, current: try fingerprint(context), destinations: destinations, imageDirectories: imageDirectories,
                    conflicts: [], summary: "更新 \(output.works.count - newCount) 部档案，新增 \(newCount) 部档案。",
                    mode: .update, fileStates: states, scoped: true, sourcePaths: sourcePaths)
    }
}
