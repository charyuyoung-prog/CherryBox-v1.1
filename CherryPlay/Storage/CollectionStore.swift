import Foundation
import SwiftData

nonisolated enum CollectionKind: String, CaseIterable, Identifiable {
    case works, tracks
    var id: Self { self }
    var title: String { self == .works ? "收藏夹" : "播放列表" }
    var symbol: String { self == .works ? "folder" : "music.note.list" }
}

nonisolated enum CollectionSort: String, CaseIterable, Identifiable {
    case updated, created, listened, name, frequent, custom, random
    var id: Self { self }
    var title: String {
        switch self {
        case .updated: "最近更新"
        case .created: "最近建立"
        case .listened: "最近收听"
        case .name: "名称"
        case .frequent: "常听"
        case .custom: "自定义排序"
        case .random: "随机"
        }
    }
}

nonisolated enum CollectionSaveError: LocalizedError {
    case foldersChanged
    var errorDescription: String? { "文件夹列表已变化，请重新打开排序页面。" }
}

/// 文件夹创建与排序集中保存，不修改作品、音轨或媒体文件。
@MainActor enum CollectionStore {
    static func create(name: String, kind: CollectionKind, context: ModelContext) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        switch kind {
        case .works:
            let existing = try context.fetch(FetchDescriptor<WorkList>())
            let folder = WorkList(name: name, position: (existing.map(\.position).max() ?? -1) + 1)
            context.insert(folder)
            do { try context.save() }
            catch { context.delete(folder); throw error }
        case .tracks:
            let existing = try context.fetch(FetchDescriptor<TrackCollection>())
            let folder = TrackCollection(name: name, position: (existing.map(\.position).max() ?? -1) + 1)
            context.insert(folder)
            do { try context.save() }
            catch { context.delete(folder); throw error }
        }
    }

    static func editReview(_ item: WorkListItem, text: String, context: ModelContext) throws {
        guard !item.isDeleted, let list = item.list, !list.isDeleted, item.work != nil else { throw CollectionSaveError.foldersChanged }
        let previous = item.review; let previousDate = list.updatedAt
        item.review = text.trimmingCharacters(in: .whitespacesAndNewlines)
        list.updatedAt = Date()
        do { try context.save() }
        catch { item.review = previous; list.updatedAt = previousDate; throw error }
    }

    static func editWorkList(_ list: WorkList, name: String, detail: String, coverWorkID: UUID?, context: ModelContext) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard !list.isDeleted, coverWorkID == nil || list.items.contains(where: { $0.work?.id == coverWorkID }) else { throw CollectionSaveError.foldersChanged }
        let previous = (list.name, list.detail, list.coverWorkID, list.updatedAt)
        list.name = name
        list.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        list.coverWorkID = coverWorkID
        list.updatedAt = Date()
        do { try context.save() }
        catch { (list.name, list.detail, list.coverWorkID, list.updatedAt) = previous; throw error }
    }

    /// 同一收藏夹中每部作品只添加一次；可以同时属于不同收藏夹。
    static func addWorks(_ works: [Work], to list: WorkList, context: ModelContext) throws {
        var existing = Set(list.items.compactMap { $0.work?.id })
        var position = (list.items.map(\.position).max() ?? -1) + 1
        var inserted: [WorkListItem] = []
        let previousUpdate = list.updatedAt
        for work in works where existing.insert(work.id).inserted {
            let item = WorkListItem(list: list, work: work, position: position)
            context.insert(item)
            inserted.append(item)
            position += 1
        }
        guard !inserted.isEmpty else { return }
        list.updatedAt = Date()
        do { try context.save() }
        catch {
            for item in inserted {
                list.items.removeAll { $0.id == item.id }
                context.delete(item)
            }
            list.updatedAt = previousUpdate
            throw error
        }
    }


    static func editTrackCollection(_ list: TrackCollection, name: String, detail: String, coverWorkID: UUID?, context: ModelContext) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard !list.isDeleted, coverWorkID == nil || list.orderedItems.contains(where: { $0.track?.work?.id == coverWorkID }) else { throw CollectionSaveError.foldersChanged }
        let previous = (list.name, list.detail, list.coverWorkID, list.updatedAt)
        list.name = name
        list.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        list.coverWorkID = coverWorkID
        list.updatedAt = Date()
        do { try context.save() }
        catch { (list.name, list.detail, list.coverWorkID, list.updatedAt) = previous; throw error }
    }

    /// 每个列表去重；不同列表可以引用同一音轨。输入顺序就是本次追加顺序。
    static func addTracks(_ tracks: [Track], to list: TrackCollection, context: ModelContext) throws {
        var existing = Set(list.items.compactMap { $0.track?.id })
        var position = (list.items.map(\.position).max() ?? -1) + 1
        var inserted: [TrackCollectionItem] = []
        let previousUpdate = list.updatedAt
        for track in tracks where track.work != nil && existing.insert(track.id).inserted {
            let item = TrackCollectionItem(collection: list, track: track, position: position)
            context.insert(item)
            inserted.append(item)
            position += 1
        }
        guard !inserted.isEmpty else { return }
        list.updatedAt = Date()
        do { try context.save() }
        catch {
            for item in inserted {
                list.items.removeAll { $0.id == item.id }
                context.delete(item)
            }
            list.updatedAt = previousUpdate
            throw error
        }
    }

    /// 一次保存拖动后的顺序和移除选择；删除的只是成员条目。
    static func editMembers(_ list: WorkList, ids: [UUID], customOrder: Bool, context: ModelContext) throws {
        let original = list.items
        let indexed = Dictionary(uniqueKeysWithValues: original.map { ($0.id, $0) })
        guard Set(ids).count == ids.count, ids.allSatisfy({ indexed[$0] != nil }) else { throw CollectionSaveError.foldersChanged }
        let keep = Set(ids)
        let removed = original.filter { !keep.contains($0.id) }
        try saveReferenceChanges(context: context) {
            list.items = ids.compactMap { indexed[$0] }
            for (position, item) in list.items.enumerated() { item.position = position }
            list.usesCustomOrder = customOrder
            if let cover = list.coverWorkID, !list.items.contains(where: { $0.work?.id == cover }) { list.coverWorkID = nil }
            list.updatedAt = Date()
            for item in removed { context.delete(item) }
        }
    }

    static func deleteWorkList(_ list: WorkList, context: ModelContext) throws {
        // 先拆开成员关系，避免级联删除与撤销同时处理同一条目。
        let members = list.items
        try saveReferenceChanges(context: context) {
            list.items = []
            for item in members {
                item.list = nil
                context.delete(item)
            }
            context.delete(list)
        }
    }


    static func editTrackMembers(_ list: TrackCollection, ids: [UUID], context: ModelContext) throws {
        let indexed = Dictionary(uniqueKeysWithValues: list.items.map { ($0.id, $0) })
        guard Set(ids).count == ids.count, ids.allSatisfy({ indexed[$0] != nil }) else { throw CollectionSaveError.foldersChanged }
        let keep = Set(ids)
        let removed = list.items.filter { !keep.contains($0.id) }
        try saveReferenceChanges(context: context) {
            list.items = ids.compactMap { indexed[$0] }
            for (position, item) in list.items.enumerated() { item.position = position }
            if let cover = list.coverWorkID, !list.items.contains(where: { $0.track?.work?.id == cover }) { list.coverWorkID = nil }
            list.updatedAt = Date()
            for item in removed { item.collection = nil; context.delete(item) }
        }
    }

    static func deleteTrackCollection(_ list: TrackCollection, context: ModelContext) throws {
        let members = list.items
        try saveReferenceChanges(context: context) {
            list.items = []
            for item in members { item.collection = nil; context.delete(item) }
            context.delete(list)
        }
    }

    /// 删除保存失败时撤销本组关系操作；不能回滚其他未保存的用户整理数据。
    private static func saveReferenceChanges(context: ModelContext, changes: () -> Void) throws {
        context.processPendingChanges()
        let previousManager = context.undoManager
        let undo = UndoManager()
        undo.groupsByEvent = false
        context.undoManager = undo
        defer { context.undoManager = previousManager }
        undo.beginUndoGrouping()
        changes()
        context.processPendingChanges()
        if undo.groupingLevel > 0 { undo.endUndoGrouping() }
        do {
            try context.save()
        } catch {
            undo.undo()
            context.processPendingChanges()
            throw error
        }
    }

    /// 总览管理一次保存顺序与文件夹删除，删除的只是成员引用。
    static func manageFolders(ids: [UUID], removing: Set<UUID>, kind: CollectionKind, context: ModelContext) throws {
        if removing.isEmpty { try reorder(ids: ids, kind: kind, context: context); return }
        switch kind {
        case .works:
            let folders = try context.fetch(FetchDescriptor<WorkList>())
            guard ids.count == folders.count, Set(ids) == Set(folders.map(\.id)), removing.isSubset(of: Set(ids)) else { throw CollectionSaveError.foldersChanged }
            try saveReferenceChanges(context: context) {
                for (position, id) in ids.filter({ !removing.contains($0) }).enumerated() { folders.first { $0.id == id }?.position = position }
                for folder in folders where removing.contains(folder.id) {
                    let members = folder.items; folder.items = []
                    for item in members { item.list = nil; context.delete(item) }
                    context.delete(folder)
                }
            }
        case .tracks:
            let folders = try context.fetch(FetchDescriptor<TrackCollection>())
            guard ids.count == folders.count, Set(ids) == Set(folders.map(\.id)), removing.isSubset(of: Set(ids)) else { throw CollectionSaveError.foldersChanged }
            try saveReferenceChanges(context: context) {
                for (position, id) in ids.filter({ !removing.contains($0) }).enumerated() { folders.first { $0.id == id }?.position = position }
                for folder in folders where removing.contains(folder.id) {
                    let members = folder.items; folder.items = []
                    for item in members { item.collection = nil; context.delete(item) }
                    context.delete(folder)
                }
            }
        }
    }

    /// 顺序用 position 保存；拖动不改变最近更新日期或其他分类的顺序。
    static func reorder(ids: [UUID], kind: CollectionKind, context: ModelContext) throws {
        switch kind {
        case .works:
            let folders = try context.fetch(FetchDescriptor<WorkList>())
            guard ids.count == folders.count, Set(ids) == Set(folders.map(\.id)) else { throw CollectionSaveError.foldersChanged }
            let previous = folders.map { ($0, $0.position) }
            let positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
            for folder in folders { folder.position = positions[folder.id]! }
            do { try context.save() }
            catch { for (folder, position) in previous { folder.position = position }; throw error }
        case .tracks:
            let folders = try context.fetch(FetchDescriptor<TrackCollection>())
            guard ids.count == folders.count, Set(ids) == Set(folders.map(\.id)) else { throw CollectionSaveError.foldersChanged }
            let previous = folders.map { ($0, $0.position) }
            let positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
            for folder in folders { folder.position = positions[folder.id]! }
            do { try context.save() }
            catch { for (folder, position) in previous { folder.position = position }; throw error }
        }
    }
}
