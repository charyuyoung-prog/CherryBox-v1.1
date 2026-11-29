import Foundation
import SwiftData

/// 主线程只拍下元数据和保存模型；大文件校验与搬运交给后台任务。
enum BackupLibrary {
    static func snapshot(_ context: ModelContext, includePersonEntries: Bool = false) throws -> BackupManifest {
        try context.save()
        let works = try context.fetch(FetchDescriptor<Work>())
        let tracks = try context.fetch(FetchDescriptor<Track>())
        let lists = try context.fetch(FetchDescriptor<WorkList>())
        let collections = try context.fetch(FetchDescriptor<TrackCollection>())
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        let tagLibrary = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
        guard tracks.allSatisfy({ $0.work != nil }),
              try context.fetch(FetchDescriptor<WorkListItem>()).allSatisfy({ $0.list != nil }),
              try context.fetch(FetchDescriptor<TrackCollectionItem>()).allSatisfy({ $0.collection != nil }) else { throw BackupError.invalid }
        var snapshot = BackupManifest(works: works.map { work in
            BackupWork(restoredListening: work.restoredListening, playerArtworkPlacements: work.playerArtworkPlacements, salesPlatform: work.salesPlatform, id: work.id, officialTitle: work.officialTitle, customTitle: work.customTitle, customSynopsis: work.customSynopsis, customCharacters: work.customCharacters, excludedAudioPaths: work.excludedAudioPaths, documentOrganization: work.documentOrganization, customCV: work.customCV, customCVAliases: work.customCVAliases, customRoleCVs: work.customRoleCVs, openListSource: work.openListSource, usesOpenList: work.usesOpenList, openListExcludedPaths: work.openListExcludedPaths, openListFolderOverrides: work.openListFolderOverrides, overviewArchive: work.overviewArchive,
                       importedAt: work.importedAt, favorite: work.favorite, isHidden: work.isHidden, trashedAt: work.trashedAt,
                       isPinnedToHome: work.isPinnedToHome, audioFolderOverrides: work.audioFolderOverrides,
                       mediaDirectory: work.mediaDirectory, fileCount: work.fileCount, audioCount: work.audioCount,
                       trackRecordsVersion: work.trackRecordsVersion, tracks: work.tracks.map {
                BackupTrack(openListFile: $0.openListFile, openListAvailable: $0.openListAvailable, id: $0.id, relativePath: $0.relativePath, duration: $0.duration,
                            defaultOrder: $0.defaultOrder, listeningPosition: $0.listeningPosition, lastListenedAt: $0.lastListenedAt, playbackSeconds: $0.playbackSeconds, listeningDays: $0.listeningDays, laterPosition: $0.laterPosition)
            })
        }, workLists: lists.map { list in
            BackupList(id: list.id, name: list.name, detail: list.detail, coverWorkID: list.coverWorkID,
                       usesCustomOrder: list.usesCustomOrder, createdAt: list.createdAt, updatedAt: list.updatedAt,
                       lastListenedAt: list.lastListenedAt, position: list.position, items: list.items.map {
                BackupMember(id: $0.id, targetID: $0.work?.id, addedAt: $0.addedAt, position: $0.position, review: $0.review.isEmpty ? nil : $0.review)
            })
        }, trackCollections: collections.map { list in
            BackupList(id: list.id, name: list.name, detail: list.detail, coverWorkID: list.coverWorkID,
                       usesCustomOrder: true, createdAt: list.createdAt, updatedAt: list.updatedAt,
                       lastListenedAt: list.lastListenedAt, position: list.position, items: list.items.map {
                BackupMember(id: $0.id, targetID: $0.track?.id, addedAt: $0.addedAt, position: $0.position)
            })
        }, preferences: .capture(), pickProfiles: profiles.map {
            BackupPickProfile(mergedIntoCatalogID: $0.mergedIntoCatalogID, trashedAt: $0.trashedAt, permanentlyDeleted: $0.permanentlyDeleted, trashName: $0.trashName, excludedWorkIDs: $0.excludedWorkIDs, catalogID: $0.catalogID, isFavorite: $0.isFavorite, automaticIdentityName: $0.automaticIdentityName, sourceWorkID: $0.sourceWorkID,
                customName: $0.customName, customActor: $0.customActor, customFields: $0.customFields,
                customIntroduction: $0.customIntroduction, silhouette: $0.silhouette,
                linkedWorkIDs: $0.linkedWorks.map(\.id), customTags: $0.customTags, customPhoto: $0.customPhoto,
                archivedEntryData: includePersonEntries ? $0.archivedEntryData : nil, detailLayout: $0.detailLayout)
        }, tagLibrary: tagLibrary?.definitions, deletedTagLibraryIDs: tagLibrary?.deletedTagIDs, tagLibraryOrder: tagLibrary?.tagOrder, tagCategoryTexts: tagLibrary?.categoryTexts)
        if works.contains(where: { $0.openListSource != nil || $0.tracks.contains(where: { $0.openListFile != nil }) }) { snapshot.version = 3 }
        return snapshot

    }

    struct Plan: Sendable {
        let manifest: BackupManifest
        let destinations: [UUID: String]
        let newWorkIDs: Set<UUID>
        let newTrackIDs: Set<UUID>
        let newListIDs: Set<UUID>
        let newCollectionIDs: Set<UUID>
        let newProfileIDs: Set<String>
        var summary: String {
            "新增 \(newWorkIDs.count) 部作品、\(newTrackIDs.count) 条音轨、\(newListIDs.count) 个收藏夹、\(newCollectionIDs.count) 个播放列表、\(newProfileIDs.count) 份人物整理。已有资料保留现状，缺失文件会补回。"
        }
    }
    static func plan(_ manifest: BackupManifest, context: ModelContext) throws -> Plan {
        try manifest.validate()
        let works = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Work>()).map { ($0.id, $0) })
        let tracks = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Track>()).map { ($0.id, $0) })
        let lists = Set(try context.fetch(FetchDescriptor<WorkList>()).map(\.id))
        let collections = Set(try context.fetch(FetchDescriptor<TrackCollection>()).map(\.id))
        let existingProfiles = try context.fetch(FetchDescriptor<PickProfile>())
        let profiles = Set(existingProfiles.map(\.catalogID))
        for value in manifest.pickProfiles ?? [] where !profiles.contains(value.catalogID) {
            if let targetID = value.mergedIntoCatalogID,
               let target = existingProfiles.first(where: { $0.catalogID == targetID }) {
                guard target.mergedIntoCatalogID == nil, target.trashedAt == nil,
                      !target.permanentlyDeleted else { throw BackupError.conflict }
            }
        }
        let members = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<WorkListItem>()).map { ($0.id, $0.list?.id) })
        let trackMembers = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<TrackCollectionItem>()).map { ($0.id, $0.collection?.id) })
        var destinations: [UUID: String] = [:]
        var newTracks = Set<UUID>(), newWorks = Set<UUID>()
        for work in manifest.works {
            if let existing = works[work.id] {
                if let source = work.openListSource, source != existing.openListSource { throw BackupError.conflict }
                destinations[work.id] = existing.mediaDirectory
                if !work.mediaDirectory.isEmpty, !BackupManifest.mediaPath(existing.mediaDirectory) { throw BackupError.conflict }
                for track in work.tracks {
                    if let existingTrack = tracks[track.id] {
                        guard existingTrack.work?.id == work.id, existingTrack.relativePath == track.relativePath, existingTrack.openListFile == track.openListFile else { throw BackupError.conflict }
                    } else {
                        // 相同文件已有另一条稳定音轨时，不创建重复身份。
                        guard !existing.tracks.contains(where: { BackupManifest.canonical($0.relativePath) == BackupManifest.canonical(track.relativePath) && $0.openListFile == track.openListFile }) else { throw BackupError.conflict }
                        newTracks.insert(track.id)
                    }
                }
            } else {
                newWorks.insert(work.id)
                destinations[work.id] = work.mediaDirectory.isEmpty ? "" : "Media/" + UUID().uuidString
                for track in work.tracks {
                    guard tracks[track.id] == nil else { throw BackupError.conflict }
                    newTracks.insert(track.id)
                }
            }
        }
        for list in manifest.workLists where !lists.contains(list.id) {
            for item in list.items where members.keys.contains(item.id) { throw BackupError.conflict }
        }
        for list in manifest.trackCollections where !collections.contains(list.id) {
            for item in list.items where trackMembers.keys.contains(item.id) { throw BackupError.conflict }
        }
        return Plan(manifest: manifest, destinations: destinations, newWorkIDs: newWorks, newTrackIDs: newTracks,
                    newListIDs: Set(manifest.workLists.map(\.id)).subtracting(lists),
                    newCollectionIDs: Set(manifest.trackCollections.map(\.id)).subtracting(collections),
                    newProfileIDs: Set((manifest.pickProfiles ?? []).map(\.catalogID)).subtracting(profiles))
    }

    /// 文件先补入，模型保存失败时仅撤回本次新增模型，不回滚用户之前的修改。
    static func insert(_ plan: Plan, context: ModelContext) throws {
        try context.save()
        let autosave = context.autosaveEnabled; context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        var works = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Work>()).map { ($0.id, $0) })
        var tracks = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Track>()).map { ($0.id, $0) })
        let existingLists = try context.fetch(FetchDescriptor<WorkList>())
        let existingCollections = try context.fetch(FetchDescriptor<TrackCollection>())
        var newWorks: [Work] = [], newTracks: [Track] = [], newLists: [WorkList] = [], newCollections: [TrackCollection] = []
        var newProfiles: [PickProfile] = []
        var originalTracks: [(Work, [Track])] = []
        let tagRecord = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
        let previousTags = tagRecord?.definitions
        let previousDeletedTags = tagRecord?.deletedTagIDs
        let previousTagOrder = tagRecord?.tagOrder
        let previousCategoryTexts = tagRecord?.categoryTexts
        var newTagRecord: PickTagLibraryRecord?

        do {
            for value in plan.manifest.works {
                let work: Work
                if plan.newWorkIDs.contains(value.id) {
                    work = Work(customTitle: value.customTitle); work.id = value.id
                    work.customSynopsis = value.customSynopsis; work.customCharacters = value.customCharacters
                    work.excludedAudioPaths = value.excludedAudioPaths
                    work.documentOrganization = value.documentOrganization
                    work.customCV = value.customCV; work.customCVAliases = value.customCVAliases
                    work.customRoleCVs = value.customRoleCVs; work.playerArtworkPlacements = value.playerArtworkPlacements
                    work.openListSource = value.openListSource; work.usesOpenList = value.usesOpenList ?? false
                    work.openListExcludedPaths = value.openListExcludedPaths; work.openListFolderOverrides = value.openListFolderOverrides
                    work.restoredListening = value.restoredListening
                    work.overviewArchive = value.overviewArchive
                    work.salesPlatform = value.salesPlatform
                    if work.salesPlatform == nil {
                        work.salesPlatform = WorkSalesIdentityStore.identity(for: work)?.platform
                    }
                    work.officialTitle = value.officialTitle; work.importedAt = value.importedAt
                    work.trashedAt = value.trashedAt
                    work.favorite = value.favorite; work.isHidden = value.isHidden; work.isPinnedToHome = value.isPinnedToHome
                    work.audioFolderOverrides = value.audioFolderOverrides; work.mediaDirectory = plan.destinations[value.id]!
                    work.fileCount = value.fileCount; work.audioCount = value.audioCount; work.trackRecordsVersion = value.trackRecordsVersion
                    context.insert(work); newWorks.append(work); works[value.id] = work
                } else {
                    guard let existing = works[value.id] else { throw BackupError.conflict }; work = existing
                    originalTracks.append((work, work.tracks))
                }
                var nextOrder = (work.tracks.map(\.defaultOrder).max() ?? -1) + 1
                for item in value.tracks where plan.newTrackIDs.contains(item.id) {
                    let track = Track(work: work, relativePath: item.relativePath, duration: item.duration,
                                      defaultOrder: plan.newWorkIDs.contains(value.id) ? item.defaultOrder : nextOrder)
                    track.openListFile = item.openListFile; track.openListAvailable = item.openListAvailable ?? true
                    nextOrder += 1; track.id = item.id; track.listeningPosition = item.listeningPosition; track.lastListenedAt = item.lastListenedAt; track.playbackSeconds = item.playbackSeconds ?? 0; track.listeningDays = item.listeningDays; track.laterPosition = item.laterPosition
                    context.insert(track); newTracks.append(track); tracks[track.id] = track
                }
            }
            var nextList = (existingLists.map(\.position).max() ?? -1) + 1
            for value in plan.manifest.workLists.sorted(by: { $0.position < $1.position }) where plan.newListIDs.contains(value.id) {
                let list = WorkList(name: value.name, position: existingLists.isEmpty ? value.position : nextList); nextList += 1
                list.id = value.id; list.detail = value.detail; list.coverWorkID = value.coverWorkID; list.usesCustomOrder = value.usesCustomOrder
                list.createdAt = value.createdAt; list.updatedAt = value.updatedAt; list.lastListenedAt = value.lastListenedAt
                context.insert(list); newLists.append(list)
                for member in value.items {
                    let item = WorkListItem(list: list, work: member.targetID.flatMap { works[$0] }, position: member.position)
                    item.review = member.review ?? ""
                    item.id = member.id; item.addedAt = member.addedAt; context.insert(item)
                }
            }
            var nextCollection = (existingCollections.map(\.position).max() ?? -1) + 1
            for value in plan.manifest.trackCollections.sorted(by: { $0.position < $1.position }) where plan.newCollectionIDs.contains(value.id) {
                let list = TrackCollection(name: value.name, position: existingCollections.isEmpty ? value.position : nextCollection); nextCollection += 1
                list.id = value.id; list.detail = value.detail; list.coverWorkID = value.coverWorkID
                list.createdAt = value.createdAt; list.updatedAt = value.updatedAt; list.lastListenedAt = value.lastListenedAt
                context.insert(list); newCollections.append(list)
                for member in value.items {
                    let item = TrackCollectionItem(collection: list, track: member.targetID.flatMap { tracks[$0] }, position: member.position)
                    item.id = member.id; item.addedAt = member.addedAt; context.insert(item)
                }
            }
            for value in plan.manifest.pickProfiles ?? [] where plan.newProfileIDs.contains(value.catalogID) {
                let profile = PickProfile(catalogID: value.catalogID)
                profile.trashedAt = value.trashedAt; profile.permanentlyDeleted = value.permanentlyDeleted ?? false
                profile.trashName = value.trashName; profile.excludedWorkIDs = value.excludedWorkIDs
                profile.isFavorite = value.isFavorite ?? false
                profile.automaticIdentityName = value.automaticIdentityName
                profile.sourceWorkID = value.sourceWorkID; profile.customName = value.customName
                profile.customActor = value.customActor; profile.customFields = value.customFields
                profile.customIntroduction = value.customIntroduction; profile.silhouette = value.silhouette
                profile.detailLayout = value.detailLayout
                profile.customTags = value.customTags
                profile.customPhoto = value.customPhoto
                profile.mergedIntoCatalogID = value.mergedIntoCatalogID
                profile.linkedWorks = value.linkedWorkIDs.compactMap { works[$0] }
                context.insert(profile); newProfiles.append(profile)
            }
            if plan.manifest.tagLibrary != nil || plan.manifest.deletedTagLibraryIDs != nil || plan.manifest.tagLibraryOrder != nil || plan.manifest.tagCategoryTexts != nil {
                if let previousTags, !PickTags.valid(previousTags) { throw BackupError.invalid }
                if let previousDeletedTags, !PickTagLibraryStore.validDeletedIDs(previousDeletedTags) { throw BackupError.invalid }
                if let previousTagOrder, !PickTagLibraryStore.validOrder(previousTagOrder) { throw BackupError.invalid }
                if let previousCategoryTexts, !PickTagCategoryTexts.valid(previousCategoryTexts) { throw BackupError.invalid }
                let old = PickTags.read(previousTags)
                let deleted = PickTagLibraryStore.deletedIDs(previousDeletedTags)
                    .union(PickTagLibraryStore.deletedIDs(plan.manifest.deletedTagLibraryIDs)).subtracting(Set(old.map(\.id)))
                let tags = PickTags.unique(old + PickTags.read(plan.manifest.tagLibrary)).filter { !deleted.contains($0.id) }
                let record = tagRecord ?? PickTagLibraryRecord()
                if tagRecord == nil { context.insert(record); newTagRecord = record }
                record.definitions = try JSONEncoder().encode(tags)
                record.deletedTagIDs = deleted.isEmpty ? nil : try JSONEncoder().encode(deleted.sorted())
                let order = PickTagLibraryStore.mergedOrder(preferred: previousTagOrder, fallback: plan.manifest.tagLibraryOrder, deleted: deleted)
                record.tagOrder = order.isEmpty ? nil : try JSONEncoder().encode(order)
                let texts = PickTagCategoryTexts.read(previousCategoryTexts).values.merging(PickTagCategoryTexts.read(plan.manifest.tagCategoryTexts).values, uniquingKeysWith: { current, _ in current })
                record.categoryTexts = texts.isEmpty ? nil : try JSONEncoder().encode(texts)
            }
            try context.save()
            MediaContentChanges.shared.libraryWasRestored()
        } catch {
            tagRecord?.definitions = previousTags
            tagRecord?.deletedTagIDs = previousDeletedTags
            tagRecord?.tagOrder = previousTagOrder
            tagRecord?.categoryTexts = previousCategoryTexts
            if let newTagRecord { context.delete(newTagRecord) }
            for profile in newProfiles { context.delete(profile) }
            for list in newLists { context.delete(list) }
            for list in newCollections { context.delete(list) }
            for track in newTracks { context.delete(track) }
            for work in newWorks { context.delete(work) }
            for (work, tracks) in originalTracks { work.tracks = tracks }
            throw error
        }
    }
}

nonisolated struct BackupFileReceipt: Sendable {
    var files: [URL] = []
    var directories: [URL] = []
    var restoredFiles = 0
    var preservedFiles = 0
    func undo() {
        for file in files.reversed() { try? FileManager.default.removeItem(at: file) }
        // 只删除本次创建且仍为空的目录。
        for directory in directories.reversed() {
            if (try? FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty) == true {
                try? FileManager.default.removeItem(at: directory)
            }
        }
    }
}
nonisolated enum BackupRestoreFiles {
    static func install(_ plan: BackupLibrary.Plan, prepared: PreparedBackup, library: URL, progress: Progress,
                        update: @Sendable (String, Double) -> Void) throws -> BackupFileReceipt {
        let manager = FileManager.default
        var receipt = BackupFileReceipt()
        func directory(_ url: URL) throws {
            if manager.fileExists(atPath: url.path) {
                guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw BackupError.conflict }; return
            }
            try directory(url.deletingLastPathComponent())
            try manager.createDirectory(at: url, withIntermediateDirectories: false); receipt.directories.append(url)
        }
        do {
            for work in plan.manifest.works where !work.mediaDirectory.isEmpty {
                try BackupArchive.check(progress)
                guard let path = plan.destinations[work.id], !path.isEmpty else { throw BackupError.conflict }
                let root = try BackupArchive.safeURL(path, in: library)
                if plan.newWorkIDs.contains(work.id), manager.fileExists(atPath: root.path) { throw BackupError.conflict }
                try directory(root)
                for path in work.directories { try directory(try BackupArchive.safeURL(path, in: root)) }
            }
            for (index, file) in plan.manifest.files.enumerated() {
                try BackupArchive.check(progress)
                guard let path = plan.destinations[file.workID], !path.isEmpty else { throw BackupError.conflict }
                let root = try BackupArchive.safeURL(path, in: library)
                let target = try ArchiveAssets.imageExtensions.contains(URL(fileURLWithPath: file.path).pathExtension.lowercased())
                    ? ArchiveAssets.target(directory: path, path: file.path) : BackupArchive.safeURL(file.path, in: root)
                if manager.fileExists(atPath: target.path) {
                    guard try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw BackupError.conflict }
                    receipt.preservedFiles += 1
                } else {
                    try directory(target.deletingLastPathComponent())
                    let source = try BackupArchive.safeURL(file.archivePath, in: prepared.directory)
                    try manager.moveItem(at: source, to: target); receipt.files.append(target); receipt.restoredFiles += 1
                }
                update("正在补回文件", Double(index + 1) / Double(max(plan.manifest.files.count, 1)))
            }
            for image in plan.manifest.greetingImages ?? [] {
                try BackupArchive.check(progress)
                let target = try ArchiveAssets.greeting(image.filename)
                if manager.fileExists(atPath: target.path) {
                    guard try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw BackupError.conflict }
                    receipt.preservedFiles += 1
                } else {
                    try directory(target.deletingLastPathComponent())
                    let source = try BackupArchive.safeURL(image.archivePath, in: prepared.directory)
                    try manager.moveItem(at: source, to: target)
                    receipt.files.append(target); receipt.restoredFiles += 1
                }
            }
            for work in plan.manifest.works {
                guard let path = plan.destinations[work.id], !path.isEmpty else { continue }
                let index = try ArchiveAssets.indexFile(directory: path)
                // 完整备份只补文件；已有索引不改写，新索引失败时随本轮文件撤销。
                if !manager.fileExists(atPath: index.path) {
                    try ArchiveAssets.capture(directory: path, source: ArchiveAssets.root().appendingPathComponent(path))
                    if manager.fileExists(atPath: index.path) { receipt.files.append(index) }
                }
            }
            try BackupArchive.check(progress)
            return receipt
        } catch { receipt.undo(); throw error }
    }
}
