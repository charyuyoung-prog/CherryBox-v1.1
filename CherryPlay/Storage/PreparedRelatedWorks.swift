import Foundation
import SwiftData

/// SwiftData保存可能发出宽泛通知；只在关联输入真正变化时重建候选，绘制不检查输入。
@MainActor final class PreparedRelatedWorks {
    private let state = ObservedPreparation([Work]())
    private let cache = Cache()
    var works: [Work] { state.value }
    var selectionBuildCount: Int { cache.buildCount }

    func connect(entry: PickEntry, works: [Work], profiles: [PickProfile]) {
        let cache = cache
        state.connect { cache.select(entry: entry, works: works, profiles: profiles) }
    }
    func disconnect() { state.disconnect() }

    private final class Cache {
        private struct WorkInput: Equatable {
            let object: ObjectIdentifier
            let id: UUID
            let hidden: Bool
            let trash: Date?
            let deleted: Bool
            init(_ work: Work) {
                object = ObjectIdentifier(work); id = work.id
                hidden = work.isHidden; trash = work.trashedAt; deleted = work.isDeleted
            }
        }
        private struct ProfileInput: Equatable {
            let id: String
            let merged: String?
            let linked: [UUID]
            let excluded: Data?
            init(_ profile: PickProfile) {
                id = profile.catalogID; merged = profile.mergedIntoCatalogID
                linked = profile.linkedWorks.map(\.id).sorted { $0.uuidString < $1.uuidString }
                excluded = profile.excludedWorkIDs
            }
        }
        private struct Input: Equatable {
            let personID: String
            let automatic: [UUID]
            let works: [WorkInput]
            let profiles: [ProfileInput]
        }
        private var previous: Input?
        private var result: [Work] = []
        private(set) var buildCount = 0
        func select(entry: PickEntry, works: [Work], profiles: [PickProfile]) -> [Work] {
            let input = Input(personID: entry.id, automatic: entry.workIDs, works: works.map(WorkInput.init),
                              profiles: profiles.map(ProfileInput.init).sorted { $0.id < $1.id })
            guard previous != input else { return result }
            let profile = profiles.first { $0.catalogID == entry.id }
            let merged = profiles.filter { $0.mergedIntoCatalogID == entry.id }.flatMap { $0.linkedWorks.map(\.id) }
            let automatic: [UUID] = profile?.isManual == true ? [] : entry.workIDs
            let linked = profile?.linkedWorks.map(\.id) ?? []
            let excluded = profile.map { PickProfileStore.excludedIDs($0) } ?? []
            let ids = Set(automatic + linked + merged).subtracting(excluded)
            result = works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil && ids.contains($0.id) }
            previous = input; buildCount += 1
            return result
        }
    }
}
