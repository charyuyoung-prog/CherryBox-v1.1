import Foundation
import SwiftData

/// 人物的存在依托故事档案；这里只处理模型关系，不操作任何源文件或档案图片。
enum PickStoryFoundation {
    static func visibleIDs(automatic: [PickEntry], sources: [PickSource], profiles: [PickProfile]) -> Set<String> {
        var references: [String: Set<UUID>] = [:]
        for entry in automatic {
            for key in [entry.id] + entry.legacyIDs { references[key, default: []].formUnion(entry.workIDs) }
        }
        for profile in profiles {
            let excluded = PickProfileStore.excludedIDs(profile)
            var current = (references[profile.catalogID] ?? []).subtracting(excluded)
            let links = profile.linkedWorks.filter { !$0.isDeleted }.map(\.id)
            current.formUnion(Set(links).subtracting(excluded))
            // 有当前关联时，历史排除记录不能让回收站故事的人物继续留在正常列表。
            if links.isEmpty {
                if let selected = profile.sourceWorkID, !excluded.contains(selected) { current.insert(selected) }
                if current.isEmpty { current.formUnion(excluded) }
            }
            references[profile.catalogID] = current
        }
        let lookup = Array(Set(sources.map(\.id)).union(references.values.flatMap { $0 }))
        var active = Set(sources.map(\.id))
        if let context = profiles.compactMap(\.modelContext).first {
            // 包括旧排除锚点，但只查询已知身份；不扫描文件或按同名匹配故事。
            let records = (try? context.fetch(FetchDescriptor<Work>(predicate: #Predicate { lookup.contains($0.id) }))) ?? []
            active = Set(records.filter { !$0.isDeleted && $0.trashedAt == nil }.map(\.id))
        }
        var result = Set(references.filter { !$0.value.isDisjoint(with: active) }.map(\.key))
        // 明确归并的人物按同一人物判断基础；不因删除其中一部故事丢掉其他故事的人物。
        for profile in profiles {
            if let target = profile.mergedIntoCatalogID,
               result.contains(profile.catalogID) || result.contains(target) {
                result.insert(profile.catalogID); result.insert(target)
            }
        }
        return result
    }

    nonisolated struct Story: Sendable {
        let id: UUID
        let archive: Data?
    }
    nonisolated struct Person: Sendable {
        let id: String
        let mergedInto: String?
        let links: Set<UUID>
        let selected: UUID?
        let excluded: Set<UUID>
        let archive: Data?
        let photo: Data?
    }
    nonisolated struct Plan: Sendable {
        var remove = Set<String>()
        var keep: [String: Set<UUID>] = [:]
    }
    /// 整部故事删除是全局引用核对事件；纯值在后台一次解析，不进入页面绘制。
    nonisolated static func deletionPlan(deleting id: UUID, stories: [Story], people: [Person]) throws -> Plan {
        try Task.checkCancellation()
        let known = Set(stories.map(\.id)).subtracting([id])
        var automatic: [String: Set<UUID>] = [:]
        var unreadableRemaining = false
        for story in stories {
            try Task.checkCancellation()
            guard let summary = WorkSummaryArchive.read(story.archive) else {
                if story.id != id && story.archive != nil { unreadableRemaining = true }
                continue
            }
            for entry in PickCatalog.build([PickSource(id: story.id, overview: summary.overview)]) {
                for key in [entry.id] + entry.legacyIDs { automatic[key, default: []].insert(story.id) }
            }
        }
        let byID = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func root(_ person: Person) throws -> String {
            var current = person, seen = Set<String>()
            while let parent = current.mergedInto, let next = byID[parent] {
                guard seen.insert(current.id).inserted else { throw PickProfileError.unavailable }
                current = next
            }
            return current.id
        }
        var groups: [String: [Person]] = [:]
        for person in people { groups[try root(person), default: []].append(person) }
        var plan = Plan()
        for (rootID, group) in groups {
            var origins = Set<UUID>(), remaining = Set<UUID>()
            for person in group {
                var personOrigins = person.links.union(person.excluded).union(automatic[person.id] ?? [])
                if let selected = person.selected { personOrigins.insert(selected) }
                if let hint = DetachedPickArchive.read(person.archive)?.sourceImagePath {
                    let parts = hint.split(separator: "/")
                    if parts.count == 4, parts[0] == "Works", let owner = UUID(uuidString: String(parts[1])) { personOrigins.insert(owner) }
                }
                if let photo = PickPhoto.read(person.photo) { personOrigins.insert(photo.workID) }
                origins.formUnion(personOrigins)
                var associated = person.links.union(automatic[person.id] ?? []).subtracting(person.excluded)
                if let selected = person.selected, !person.excluded.contains(selected) { associated.insert(selected) }
                remaining.formUnion(associated.intersection(known))
            }
            guard origins.contains(id) else {
                // 兼容旧版已经丢失最后一部故事引用的记录。
                if !unreadableRemaining, remaining.isEmpty, origins.isDisjoint(with: known) {
                    plan.remove.formUnion(group.map(\.id))
                }
                continue
            }
            if remaining.isEmpty {
                // 无法读懂其他故事时，不冒险清掉可能仍有自动关联的人物。
                if unreadableRemaining && group.contains(where: { !$0.id.hasPrefix("manual:") }) { throw PickProfileError.unavailable }
                plan.remove.formUnion(group.map(\.id))
            } else {
                plan.keep[rootID] = remaining
                for person in group where person.id != rootID { plan.keep[person.id] = person.links.intersection(known).subtracting(person.excluded) }
            }
        }
        return plan
    }
}
