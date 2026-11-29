import Foundation
import SwiftData

/// 回收站保留原模型和媒体，避免恢复时重建身份、关系或重复统计。
enum WorkTrashStore {
    static func move(_ work: Work, overview: WorkOverview, in context: ModelContext, now: Date = Date()) throws {
        guard !work.isDeleted else { throw WorkTitleError.unavailable }
        guard work.trashedAt == nil else { return }
        let archive = work.overviewArchive
        if archive == nil {
            let snapshot = WorkMetadataArchive(overview)
            if snapshot.hasContent { work.overviewArchive = try snapshot.encoded() }
        }
        work.trashedAt = now
        do { try context.save() }
        catch { work.trashedAt = nil; work.overviewArchive = archive; throw error }
    }

    static func restore(_ work: Work, in context: ModelContext, now: Date = Date()) throws {
        guard !work.isDeleted else { throw WorkTitleError.unavailable }
        guard let previous = work.trashedAt else { return }
        guard !TrashRetention.expired(previous, now: now) else { throw TrashError.expired }
        do {
            try WorkFolderAssociation.checkOwnership(paths: [work.mediaDirectory, work.libraryScanPath ?? ""],
                                                     excluding: work.id, context: context)
        } catch WorkFolderAssociation.Failure.ownership {
            throw TrashError.sourceUsedByNewWork
        }
        work.trashedAt = nil
        do { try context.save() }
        catch { work.trashedAt = previous; throw error }
    }

    private static var purging = Set<UUID>()
    static var hasActivePurge: Bool { !purging.isEmpty }
    static func isPurging(_ id: UUID) -> Bool { purging.contains(id) }
    static func purge(_ work: Work, in context: ModelContext) async throws {
        guard !work.isDeleted, work.trashedAt != nil else { throw WorkTitleError.unavailable }
        let id = work.id
        guard purging.insert(id).inserted else { return }
        defer { purging.remove(id) }
        // 先保存所有现有整理；以下同步事务开始后没有其他尚未保存的用户修改。
        try context.save()
        let works = try context.fetch(FetchDescriptor<Work>()).filter { !$0.isDeleted }.sorted { $0.id.uuidString < $1.id.uuidString }
        let profiles = try context.fetch(FetchDescriptor<PickProfile>()).sorted { $0.catalogID < $1.catalogID }
        let expectedWorks = works.map(PickEntriesCache.WorkState.init)
        let expectedPeople = profiles.map(PickEntriesCache.ProfileState.init)
        let stories = works.map { PickStoryFoundation.Story(id: $0.id, archive: $0.overviewArchive) }
        let people = profiles.map { profile in
            PickStoryFoundation.Person(id: profile.catalogID, mergedInto: profile.mergedIntoCatalogID,
                links: Set(profile.linkedWorks.filter { !$0.isDeleted }.map(\.id)), selected: profile.sourceWorkID,
                excluded: PickProfileStore.excludedIDs(profile), archive: profile.archivedEntryData, photo: profile.customPhoto)
        }
        let worker = Task.detached(priority: .utility) { try PickStoryFoundation.deletionPlan(deleting: id, stories: stories, people: people) }
        let plan = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        let currentWorks = try context.fetch(FetchDescriptor<Work>()).filter { !$0.isDeleted }.sorted { $0.id.uuidString < $1.id.uuidString }
        let currentPeople = try context.fetch(FetchDescriptor<PickProfile>()).sorted { $0.catalogID < $1.catalogID }
        guard !work.isDeleted, work.trashedAt != nil,
              currentWorks.map(PickEntriesCache.WorkState.init) == expectedWorks,
              currentPeople.map(PickEntriesCache.ProfileState.init) == expectedPeople else { throw WorkTitleError.unavailable }
        // await期间的其他整理不能被删除失败的rollback撤回；先固定新基线，此后不再await。
        try context.save()
        do {
            let trackIDs = Set(work.tracks.map(\.id))
            for item in try context.fetch(FetchDescriptor<WorkListItem>()) where item.work?.id == id { context.delete(item) }
            for item in try context.fetch(FetchDescriptor<TrackCollectionItem>()) where item.track.map({ trackIDs.contains($0.id) }) == true { context.delete(item) }
            for list in try context.fetch(FetchDescriptor<WorkList>()) where list.coverWorkID == id { list.coverWorkID = nil }
            for list in try context.fetch(FetchDescriptor<TrackCollection>()) where list.coverWorkID == id { list.coverWorkID = nil }
            let byWork = Dictionary(currentWorks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for profile in currentPeople {
                if plan.remove.contains(profile.catalogID) { context.delete(profile); continue }
                guard let remaining = plan.keep[profile.catalogID] else { continue }
                profile.linkedWorks.removeAll { $0.id == id }
                let existingIDs = Set(profile.linkedWorks.map(\.id))
                profile.linkedWorks += remaining.subtracting(existingIDs).compactMap { byWork[$0] }
                if profile.sourceWorkID == id { profile.sourceWorkID = nil }
                let excluded = PickProfileStore.excludedIDs(profile).subtracting([id])
                profile.excludedWorkIDs = excluded.isEmpty ? nil : try JSONEncoder().encode(excluded.sorted { $0.uuidString < $1.uuidString })
            }
            context.delete(work)
            try context.save()
        } catch {
            // 基线已保存且没有 await，只撤回本次删除事务。
            context.rollback()
            throw error
        }

    }
}
