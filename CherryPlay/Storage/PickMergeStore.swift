import Foundation
import SwiftData

enum PickMergeError: LocalizedError {
    case unavailable, overlappingWorks, invalidTags
    var errorDescription: String? {
        switch self {
        case .unavailable: "人物或关联已变化，请重新打开归并页面。"
        case .overlappingWorks: "两张名片包含相同作品，请先核对角色对应。本阶段只归并不同作品的人物。"
        case .invalidTags: "人物标签记录无法读取，本次未归并。"
        }
    }
}

/// 显式归并，一层目标；保留原档案，不删除名片或媒体。
enum PickMergeStore {
    static func merge(_ source: PickEntry, into target: PickEntry, in context: ModelContext) throws {
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        guard source.id != target.id,
              !profiles.contains(where: { $0.mergedIntoCatalogID == source.id }) else { throw PickMergeError.unavailable }
        let existingSource = profiles.first { $0.catalogID == source.id }
        let existingTarget = profiles.first { $0.catalogID == target.id }
        for (entry, profile) in [(source, existingSource), (target, existingTarget)] {
            guard !entry.workIDs.isEmpty, profile != nil || !entry.id.hasPrefix("manual:"),
                  profile?.mergedIntoCatalogID == nil, profile?.trashedAt == nil,
                  profile?.permanentlyDeleted != true else { throw PickMergeError.unavailable }
            if let data = profile?.customTags, !PickTags.valid(data) { throw PickMergeError.invalidTags }
        }
        let works = try context.fetch(FetchDescriptor<Work>())
        let sourceIDs = Set(source.workIDs).union(existingSource?.linkedWorks.map(\.id) ?? [])
        let targetIDs = Set(target.workIDs).union(existingTarget?.linkedWorks.map(\.id) ?? [])
        guard sourceIDs.isDisjoint(with: targetIDs) else { throw PickMergeError.overlappingWorks }
        guard sourceIDs.union(targetIDs).isSubset(of: Set(works.filter { !$0.isDeleted }.map(\.id))) else {
            throw PickMergeError.unavailable
        }
        let from = existingSource ?? PickProfile(catalogID: source.id)
        let to = existingTarget ?? PickProfile(catalogID: target.id)
        let sourcePrevious = (from.mergedIntoCatalogID, from.automaticIdentityName, from.linkedWorks)
        let targetPrevious = (to.isFavorite, to.customTags, to.automaticIdentityName, to.linkedWorks)
        let tags = PickTags.unique(PickTags.read(to.customTags) + PickTags.read(from.customTags))
        let encoded = tags.isEmpty ? nil : try JSONEncoder().encode(tags)
        do {
            if existingSource == nil { context.insert(from) }
            if existingTarget == nil { context.insert(to) }
            from.linkedWorks = works.filter { sourceIDs.contains($0.id) }
            to.linkedWorks = works.filter { sourceIDs.union(targetIDs).contains($0.id) }
            if !from.isManual && from.automaticIdentityName == nil { from.automaticIdentityName = PickCatalog.normalized(source.usingSource(nil).name) }
            if !to.isManual && to.automaticIdentityName == nil { to.automaticIdentityName = PickCatalog.normalized(target.usingSource(nil).name) }
            to.isFavorite = to.isFavorite || from.isFavorite
            to.customTags = encoded
            from.mergedIntoCatalogID = to.catalogID
            try context.save()
        } catch {
            if existingSource == nil { context.delete(from) }
            else { (from.mergedIntoCatalogID, from.automaticIdentityName, from.linkedWorks) = sourcePrevious }
            if existingTarget == nil { context.delete(to) }
            else { (to.isFavorite, to.customTags, to.automaticIdentityName, to.linkedWorks) = targetPrevious }
            throw error
        }
    }

    static func applying(to entries: [PickEntry], profiles: [PickProfile], sources: [PickSource], forManagement: Bool) -> [PickEntry] {
        let merged = profiles.filter { $0.mergedIntoCatalogID != nil }
        let mergedIDs = Set(merged.map(\.catalogID))
        let childrenByTarget = Dictionary(grouping: merged, by: { $0.mergedIntoCatalogID! })
        let entriesByID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let profilesByID = Dictionary(profiles.map { ($0.catalogID, $0) }, uniquingKeysWith: { first, _ in first })
        return entries.filter { !mergedIDs.contains($0.id) }.map { original in
            let children = childrenByTarget[original.id] ?? []
            guard !children.isEmpty, let profile = profilesByID[original.id] else { return original }
            let excluded = forManagement ? Set<UUID>() : PickProfileStore.excludedIDs(profile)
            var result = original
            var details = Dictionary(original.sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for child in children {
                // 子名片的真实出演资料优先于目标为关联作品生成的回退摘录。
                if let entry = entriesByID[child.catalogID] {
                    for detail in entry.sources where !excluded.contains(detail.id) { details[detail.id] = detail }
                }
            }
            let ids = Set(original.workIDs).union(details.keys).subtracting(excluded)
            result.workIDs = PickCatalog.orderedSources(sources.filter { ids.contains($0.id) }).map(\.id)
            result.sources = result.workIDs.compactMap { details[$0] }
            return result.applying(profile)
        }
    }
}
