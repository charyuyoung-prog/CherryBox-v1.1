import Foundation
import SwiftData

enum PickTrashStore {
    static func blocks(_ entry: PickEntry, profile: PickProfile) -> Bool {
        guard profile.permanentlyDeleted || profile.trashedAt != nil else { return false }
        if entry.id == profile.catalogID || entry.legacyIDs.contains(profile.catalogID) { return true }
        return !profile.isManual && profile.automaticIdentityName == PickCatalog.normalized(entry.usingSource(nil).name)
            && profile.linkedWorks.contains { entry.workIDs.contains($0.id) }
    }

    static func move(_ entry: PickEntry, in context: ModelContext, now: Date = Date()) throws {
        let key = entry.id
        let existing = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == key })).first
        guard existing?.permanentlyDeleted != true else { throw PickProfileError.unavailable }
        guard existing?.trashedAt == nil else { return }
        guard existing != nil || !key.hasPrefix("manual:") else { throw PickProfileError.unavailable }
        let profile = existing ?? PickProfile(catalogID: key)
        let name = profile.automaticIdentityName, linked = profile.linkedWorks, previousName = profile.trashName
        if existing == nil { context.insert(profile) }
        if !profile.isManual {
            if profile.automaticIdentityName == nil { profile.automaticIdentityName = PickCatalog.normalized(entry.usingSource(nil).name) }
            let ids = Set(entry.workIDs), known = Set(linked.map(\.id))
            profile.linkedWorks += try context.fetch(FetchDescriptor<Work>()).filter { ids.contains($0.id) && !known.contains($0.id) }
        }
        profile.trashName = entry.name; profile.trashedAt = now
        do { try context.save() }
        catch {
            if existing == nil { context.delete(profile) }
            else { profile.trashedAt = nil; profile.trashName = previousName; profile.automaticIdentityName = name; profile.linkedWorks = linked }
            throw error
        }
    }
    static func restore(_ profile: PickProfile, in context: ModelContext, now: Date = Date()) throws {
        guard !profile.isDeleted, !profile.permanentlyDeleted, let date = profile.trashedAt else { throw PickProfileError.unavailable }
        guard !TrashRetention.expired(date, now: now) else { throw TrashError.expired }
        profile.trashedAt = nil
        do { try context.save() }
        catch { profile.trashedAt = date; throw error }
    }
    static func purge(_ profile: PickProfile, in context: ModelContext) throws {
        guard !profile.isDeleted, !profile.permanentlyDeleted, profile.trashedAt != nil else { throw PickProfileError.unavailable }
        try context.save()
        // 永久删除目标时一起清除其归并记录的私人整理，保留身份删除标记，作品和媒体不动。
        let children = try context.fetch(FetchDescriptor<PickProfile>()).filter { $0.mergedIntoCatalogID == profile.catalogID }
        let changes = ([profile] + children).map { item in
            (item, item.permanentlyDeleted, item.trashedAt, item.trashName, item.isFavorite, item.sourceWorkID,
             item.customName, item.customActor, item.customFields, item.customIntroduction, item.customTags,
             item.customPhoto, item.silhouette, item.mergedIntoCatalogID)
        }
        let archives = ([profile] + children).map { ($0, $0.archivedEntryData, $0.detailLayout) }
        for item in [profile] + children {
            item.permanentlyDeleted = true; item.trashedAt = nil; item.trashName = nil
            item.isFavorite = false; item.sourceWorkID = nil; item.customName = nil; item.customActor = nil
            item.customFields = nil; item.customIntroduction = nil; item.customTags = nil
            item.customPhoto = nil; item.silhouette = nil; item.mergedIntoCatalogID = nil
            item.archivedEntryData = nil; item.detailLayout = nil
        }
        do { try context.save() }
        catch {
            for (item, archive, layout) in archives { item.archivedEntryData = archive; item.detailLayout = layout }
            for change in changes {
                let item = change.0
                item.permanentlyDeleted = change.1; item.trashedAt = change.2; item.trashName = change.3
                item.isFavorite = change.4; item.sourceWorkID = change.5; item.customName = change.6
                item.customActor = change.7; item.customFields = change.8; item.customIntroduction = change.9
                item.customTags = change.10; item.customPhoto = change.11; item.silhouette = change.12
                item.mergedIntoCatalogID = change.13
            }
            throw error
        }
    }
}
