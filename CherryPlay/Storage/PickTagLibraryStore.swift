import Foundation
import SwiftData

enum PickTagLibraryError: LocalizedError {
    case duplicate
    var errorDescription: String? { "这个分类中已有同名标签，请使用现有标签。" }
}

enum PickTagLibraryStore {
    nonisolated static func resolved(_ tag: PickTag, definitions: [String: PickTag]) -> PickTag {
        definitions[tag.id] ?? tag
    }
    nonisolated static func deletedIDs(_ data: Data?) -> Set<String> {
        guard let data, let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(ids)
    }
    nonisolated static func validDeletedIDs(_ data: Data) -> Bool {
        guard let ids = try? JSONDecoder().decode([String].self, from: data) else { return false }
        return Set(ids).count == ids.count && ids.allSatisfy { id in
            PickTagCategory.allCases.contains { id.hasPrefix($0.rawValue + ":") && id.count > $0.rawValue.count + 1 }
        }
    }
    nonisolated static func options(entries: [PickEntry], data: Data?, deletedData: Data? = nil, orderData: Data? = nil) -> [PickTag] {
        let deleted = deletedIDs(deletedData)
        let defaultOrder = Dictionary(grouping: PickTags.builtIn, by: { $0.category.rawValue }).mapValues { $0.map(\.id) }
        let order = readOrder(orderData).merging(defaultOrder, uniquingKeysWith: +)
        return ordered(PickTags.unique(PickTags.read(data) + entries.flatMap(\.tags) + PickTags.builtIn)
            .filter { !deleted.contains($0.id) }, order: order)
    }
    nonisolated static func readOrder(_ data: Data?) -> [String: [String]] {
        guard let data, let order = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return order
    }
    nonisolated static func validOrder(_ data: Data) -> Bool {
        guard let order = try? JSONDecoder().decode([String: [String]].self, from: data) else { return false }
        return order.allSatisfy { key, ids in
            PickTagCategory(rawValue: key) != nil && Set(ids).count == ids.count
                && ids.allSatisfy { $0.hasPrefix(key + ":") && $0.count > key.count + 1 }
        }
    }
    nonisolated static func ordered(_ tags: [PickTag], order: [String: [String]]) -> [PickTag] {
        PickTagCategory.allCases.flatMap { category in
            let indices = Dictionary((order[category.rawValue] ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
            return tags.filter { $0.category == category }.sorted {
                let left = indices[$0.id] ?? Int.max, right = indices[$1.id] ?? Int.max
                if left != right { return left < right }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }
    nonisolated static func mergedOrder(preferred: Data?, fallback: Data?, deleted: Set<String>) -> [String: [String]] {
        let first = readOrder(preferred), second = readOrder(fallback)
        return Dictionary(uniqueKeysWithValues: PickTagCategory.allCases.compactMap { category in
            let key = category.rawValue
            guard first[key] != nil || second[key] != nil else { return nil }
            var seen = Set<String>()
            let ids = ((first[key] ?? []) + (second[key] ?? [])).filter { !deleted.contains($0) && seen.insert($0).inserted }
            return (key, ids)
        })
    }
    /// 仅写分类内顺序；过期草稿包含已删除或已改名标签时拒绝保存。
    static func saveOrder(_ ids: [String], category: PickTagCategory, in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
        if let data = existing?.tagOrder, !validOrder(data) { throw PickProfileError.unavailable }
        if let data = existing?.definitions, !PickTags.valid(data) { throw PickProfileError.unavailable }
        if let data = existing?.deletedTagIDs, !validDeletedIDs(data) { throw PickProfileError.unavailable }
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        if profiles.contains(where: { $0.customTags.map { !PickTags.valid($0) } == true }) { throw PickProfileError.unavailable }
        let deleted = deletedIDs(existing?.deletedTagIDs)
        let known = Set(PickTags.unique(PickTags.read(existing?.definitions) + profiles.flatMap { PickTags.read($0.customTags) } + PickTags.builtIn)
            .filter { $0.category == category && !deleted.contains($0.id) }.map(\.id))
        guard Set(ids).count == ids.count, Set(ids).isSubset(of: known) else { throw PickProfileError.unavailable }
        var order = readOrder(existing?.tagOrder)
        // 未在当前页面展示的标签保留在末尾，搜索结果不作为排序范围。
        let remainder = (order[category.rawValue] ?? []).filter { known.contains($0) && !ids.contains($0) }
        order[category.rawValue] = ids + remainder
        let data = try JSONEncoder().encode(order)
        let record = existing ?? PickTagLibraryRecord()
        let previous = record.tagOrder
        if existing == nil { context.insert(record) }
        record.tagOrder = data
        do { try context.save() }
        catch {
            if existing == nil { context.delete(record) } else { record.tagOrder = previous }
            throw error
        }
    }
    static func saveCategory(_ category: PickTagCategory, title: String, description: String, in context: ModelContext) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw PickProfileError.emptyTag }
        let existing = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
        if let data = existing?.categoryTexts, !PickTagCategoryTexts.valid(data) { throw PickProfileError.unavailable }
        var texts = PickTagCategoryTexts.read(existing?.categoryTexts)
        texts.values[category.rawValue] = PickTagCategoryText(title: title, description: description.trimmingCharacters(in: .whitespacesAndNewlines))
        let data = try JSONEncoder().encode(texts.values)
        let record = existing ?? PickTagLibraryRecord()
        let previous = record.categoryTexts
        if existing == nil { context.insert(record) }
        record.categoryTexts = data
        do { try context.save() }
        catch {
            if existing == nil { context.delete(record) } else { record.categoryTexts = previous }
            throw error
        }
    }
    static func saveTag(_ tag: PickTag, replacing original: PickTag?, in context: ModelContext) throws {
        try change(tag, replacing: original, deleting: false, in: context)
    }
    static func deleteTag(_ tag: PickTag, in context: ModelContext) throws {
        try change(tag, replacing: tag, deleting: true, in: context)
    }

    /// 标签身份与人物关联在同一次保存中更新；失败仅还原本次涉及字段。
    private static func change(_ proposed: PickTag, replacing original: PickTag?, deleting: Bool, in context: ModelContext) throws {
        var tag = proposed
        tag.name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.name.isEmpty else { throw PickProfileError.emptyTag }
        let existing = try context.fetch(FetchDescriptor<PickTagLibraryRecord>()).first
        if let data = existing?.definitions, !PickTags.valid(data) { throw PickProfileError.unavailable }
        if let data = existing?.deletedTagIDs, !validDeletedIDs(data) { throw PickProfileError.unavailable }
        if let data = existing?.tagOrder, !validOrder(data) { throw PickProfileError.unavailable }
        let profiles = try context.fetch(FetchDescriptor<PickProfile>())
        let needsRelations = deleting || original.map { $0.id != tag.id || $0.name != tag.name || $0.category != tag.category } == true
        if needsRelations && profiles.contains(where: { $0.customTags.map { !PickTags.valid($0) } == true }) {
            throw PickProfileError.unavailable
        }
        var tags = PickTags.read(existing?.definitions)
        var deleted = deletedIDs(existing?.deletedTagIDs)
        let known = PickTags.unique(tags + profiles.flatMap { PickTags.read($0.customTags) } + PickTags.builtIn)
            .filter { !deleted.contains($0.id) }
        if let original, deleted.contains(original.id) { throw PickProfileError.unavailable }
        if !deleting && original?.id != tag.id && known.contains(where: { $0.id == tag.id }) {
            throw PickTagLibraryError.duplicate
        }
        if let original {
            tags.removeAll { $0.id == original.id }
            if deleting || original.id != tag.id { deleted.insert(original.id) }
        }
        if !deleting { tags.append(tag); deleted.remove(tag.id) }
        var order = readOrder(existing?.tagOrder)
        if let original {
            for group in PickTagCategory.allCases {
                if let index = order[group.rawValue]?.firstIndex(of: original.id) {
                    order[group.rawValue]?.remove(at: index)
                    if !deleting && original.category == tag.category { order[group.rawValue]?.insert(tag.id, at: index) }
                    else if !deleting { order[tag.category.rawValue, default: []].append(tag.id) }
                }
            }
        }
        let orderData = order.isEmpty ? nil : try JSONEncoder().encode(order)
        let definitions = try JSONEncoder().encode(PickTags.unique(tags))
        let deletedData = deleted.isEmpty ? nil : try JSONEncoder().encode(deleted.sorted())
        // 先准备全部编码，验证失败时不留下部分改动。
        var changes: [(PickProfile, Data?, Data?)] = []
        if needsRelations, let original {
            for profile in profiles {
                let previous = PickTags.read(profile.customTags)
                guard previous.contains(where: { $0.id == original.id }) else { continue }
                let updated = deleting ? previous.filter { $0.id != original.id }
                    : previous.map { $0.id == original.id ? tag : $0 }
                let clean = PickTags.unique(updated)
                let data = clean.isEmpty ? nil : try JSONEncoder().encode(clean)
                changes.append((profile, profile.customTags, data))
            }
        }
        let record = existing ?? PickTagLibraryRecord()
        let previous = (record.definitions, record.deletedTagIDs, record.tagOrder)
        if existing == nil { context.insert(record) }
        record.definitions = definitions; record.deletedTagIDs = deletedData; record.tagOrder = orderData
        for (profile, _, data) in changes { profile.customTags = data }
        do { try context.save() }
        catch {
            for (profile, previous, _) in changes { profile.customTags = previous }
            if existing == nil { context.delete(record) }
            else { (record.definitions, record.deletedTagIDs, record.tagOrder) = previous }
            throw error
        }
    }
}

/// 根页面复用标签环境，颜色、顺序或删除记录变化时立即重读。
@MainActor final class PickTagLibraryCache {
    struct Value {
        let definitions: [String: PickTag]
        let order: [String: [String]]
        let deleted: Set<String>
        let categoryTexts: PickTagCategoryTexts
    }
    private var categoryData: Data?
    private var definitionsData: Data?
    private var orderData: Data?
    private var deletedData: Data?
    private var value: Value?
    private(set) var rebuildCount = 0
    func read(definitions: Data?, order: Data?, deleted: Data?, categories: Data? = nil) -> Value {
        if let value, definitionsData == definitions, orderData == order, deletedData == deleted, categoryData == categories { return value }
        let result = Value(definitions: Dictionary(uniqueKeysWithValues: PickTags.read(definitions).map { ($0.id, $0) }),
                           order: PickTagLibraryStore.readOrder(order), deleted: PickTagLibraryStore.deletedIDs(deleted), categoryTexts: PickTagCategoryTexts.read(categories))
        definitionsData = definitions; orderData = order; deletedData = deleted; categoryData = categories
        value = result; rebuildCount += 1
        return result
    }
}
