import SwiftUI
import SwiftData

/// 此隔离节点只比较来源纯值与成员ID，档案字段观察和合并由PreparedPeople在事件阶段处理。
private struct PreparePeople: ViewModifier {
    let state: PreparedPeople?
    let automatic: [PickEntry]
    let sources: [PickSource]
    let profiles: [PickProfile]
    let cache: PickEntriesCache?
    let workID: UUID?
    private struct Input: Equatable {
        let automatic: [PickEntry]
        let sources: [PickEntriesCache.SourceState]
        let profiles: [PersistentIdentifier]
        let workID: UUID?
    }
    @ViewBuilder func body(content: Content) -> some View {
        if let state {
            let input = Input(automatic: automatic, sources: sources.map { PickEntriesCache.SourceState($0) },
                              profiles: profiles.map(\.persistentModelID), workID: workID)
            content.task(id: input) {
                state.connect(automatic: automatic, sources: sources, profiles: profiles, cache: cache, workID: workID)
            }.onDisappear { state.disconnect() }
        } else {
            content
        }
    }
}
extension View {
    func preparePeople(_ state: PreparedPeople?, automatic: [PickEntry], sources: [PickSource],
                       profiles: [PickProfile], cache: PickEntriesCache? = nil, workID: UUID? = nil) -> some View {
        modifier(PreparePeople(state: state, automatic: automatic, sources: sources, profiles: profiles, cache: cache, workID: workID))
    }
}

private struct PrepareRelatedWorks: ViewModifier {
    let state: PreparedRelatedWorks
    let entry: PickEntry
    let works: [Work]
    let profiles: [PickProfile]
    private struct Input: Equatable {
        let personID: String
        let automatic: [UUID]
        let members: [PersistentIdentifier]
    }
    func body(content: Content) -> some View {
        let input = Input(personID: entry.id, automatic: entry.workIDs,
                          members: works.map(\.persistentModelID) + profiles.map(\.persistentModelID))
        content.task(id: input) { [state, entry, works, profiles] in
            state.connect(entry: entry, works: works, profiles: profiles)
        }.onDisappear { state.disconnect() }
    }
}

extension View {
    func prepareRelatedWorks(_ state: PreparedRelatedWorks, entry: PickEntry, works: [Work], profiles: [PickProfile]) -> some View {
        modifier(PrepareRelatedWorks(state: state, entry: entry, works: works, profiles: profiles))
    }
}

/// 其他派生索引复用同一观察边界；producer必须显式捕获输入，不能捕获整页self。
private struct PrepareObserved<Value: Equatable, Input: Equatable>: ViewModifier {
    let state: ObservedPreparation<Value>
    let input: Input
    let producer: @MainActor @Sendable () -> Value
    func body(content: Content) -> some View {
        let prepare: @MainActor @Sendable () -> Value = producer
        return content.task(id: input) { @MainActor [state, prepare] in state.connect(prepare) }
            .onDisappear { state.disconnect() }
    }
}
extension View {
    func prepareObserved<Value: Equatable, Input: Equatable>(_ state: ObservedPreparation<Value>, input: Input,
        producer: @escaping @MainActor @Sendable () -> Value) -> some View {
        modifier(PrepareObserved(state: state, input: input, producer: producer))
    }
}

private struct PrepareListening: ViewModifier {
    let state: PreparedListening
    let works: [Work]
    func body(content: Content) -> some View {
        content.task(id: works.map(\.id)) { state.connect(works) }.onDisappear { state.disconnect() }
    }
}
extension View {
    func prepareListening(_ state: PreparedListening, works: [Work]) -> some View {
        modifier(PrepareListening(state: state, works: works))
    }
}
