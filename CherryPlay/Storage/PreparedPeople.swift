import Foundation
import SwiftData

/// 人物派生结果共用相同的失效与观察边界，不在渲染期间验证缓存。
@MainActor final class PreparedPeople {
    private struct Value: Equatable {
        var entries: [PickEntry] = []
        var favorites: Set<UUID> = []
        var associatedWorkIDs: Set<UUID> = []
        var ready = false
    }
    private let state = ObservedPreparation(Value())
    private var cache = PickEntriesCache()
    var entries: [PickEntry] { state.value.entries }
    var associatedWorkIDs: Set<UUID> { state.value.associatedWorkIDs }
    var favoriteWorkIDs: Set<UUID> { state.value.favorites }
    var ready: Bool { state.value.ready }
    var preparationCount: Int { state.preparationCount }
    func connect(automatic: [PickEntry], sources: [PickSource], profiles: [PickProfile], cache: PickEntriesCache? = nil, workID: UUID? = nil) {
        if let cache { self.cache = cache }
        let cache = self.cache
        state.connect {
            let trace = PerformanceTrace.begin(.peoplePrepare, count: profiles.count)
            defer { trace.end() }
            let entries = cache.entries(automatic: automatic, sources: sources, profiles: profiles)
            if let workID {
                let related = entries.filter { $0.workIDs.contains(workID) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                return Value(entries: related, ready: true)
            }
            return Value(entries: entries, favorites: Set(entries.filter(\.isFavorite).flatMap(\.workIDs)),
                         associatedWorkIDs: Set(entries.flatMap(\.workIDs)), ready: true)
        }
    }
    func disconnect() { state.disconnect() }
}
