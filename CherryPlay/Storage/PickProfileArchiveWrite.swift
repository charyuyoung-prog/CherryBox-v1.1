import Foundation
import SwiftData

/// 图片在后台准备，模型只留在主context；完成后再次核对当前这份人物和相关作品。
@MainActor enum PickProfileArchiveWrite {
    struct Pending {
        let source: PickEntry
        let prepared: DetachedPickArchiveStore.Prepared
        let expected: PickEntriesCache.ProfileState?
        let works: [Work]
        let states: [PickEntriesCache.WorkState]
        func validate(id: String, in context: ModelContext) throws {
            try Task.checkCancellation()
            let current = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == id })).first
            guard current.map(PickEntriesCache.ProfileState.init) == expected,
                  works.map(PickEntriesCache.WorkState.init) == states,
                  works.allSatisfy({ !$0.isDeleted && $0.trashedAt == nil }),
                  current?.permanentlyDeleted != true, current?.trashedAt == nil,
                  current?.mergedIntoCatalogID == nil else { throw PickProfileError.unavailable }
        }
    }
    static func prepare(id: String, manualName: String?, anchor: String?, workIDs: Set<UUID>,
                        selected: UUID?, existing: PickProfile?, in context: ModelContext) async throws -> Pending {
        try Task.checkCancellation()
        guard existing?.permanentlyDeleted != true, existing?.trashedAt == nil,
              existing?.mergedIntoCatalogID == nil else { throw PickProfileError.unavailable }
        let expected = existing.map(PickEntriesCache.ProfileState.init)
        let lookup = Array(workIDs)
        let works = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { lookup.contains($0.id) }))
            .sorted { $0.id.uuidString < $1.id.uuidString }
        guard works.count == workIDs.count, works.allSatisfy({ !$0.isDeleted && $0.trashedAt == nil }) else { throw PickProfileError.unavailable }
        let states = works.map(PickEntriesCache.WorkState.init)
        let inputs = HomeGreetingCatalog.Snapshot.unique(works)
        let previous = existing?.archivedEntryData
        let sources: [PickSource]
        if works.isEmpty { sources = [] }
        else { sources = await HomeGreetingCatalog.shared.load(inputs).sources }
        try Task.checkCancellation()
        // 下列匹配、文字解码与图片准备只捕获纯值，不捕获profile、works或context。
        let worker = Task.detached(priority: .utility) { () throws -> (PickEntry, DetachedPickArchiveStore.Prepared) in
            let archived = DetachedPickArchive.read(previous)
            if previous != nil, archived == nil { throw PickProfileError.unavailable }
            if sources.isEmpty, let archived { return (archived.entry(id: id), .init(data: previous!, created: nil)) }
            guard let raw = DetachedPickArchiveStore.sourceEntry(id: id, manualName: archived?.name ?? manualName, anchor: anchor, sources: sources) else {
                if selected == nil, let archived { return (archived.entry(id: id), .init(data: previous!, created: nil)) }
                throw PickProfileError.unavailable
            }
            guard selected == nil || raw.sources.contains(where: { $0.id == selected }) else { throw PickProfileError.unavailable }
            let source = raw.usingSource(selected)
            return (source, try DetachedPickArchiveStore.prepare(entry: source, previous: previous))
        }
        let (source, prepared) = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        let pending = Pending(source: source, prepared: prepared, expected: expected, works: works, states: states)
        do { try pending.validate(id: id, in: context); return pending }
        catch { prepared.discard(); throw error }
    }
}
