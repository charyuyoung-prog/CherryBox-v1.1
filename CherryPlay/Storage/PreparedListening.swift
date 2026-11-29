import Foundation
import SwiftData

/// 列表共用收听摘要；只在作品／持久化音轨记录变化后读取，不随绘制或播放时钟重算。
@MainActor final class PreparedListening {
    struct Value: Equatable {
        let seconds: Double
        let lastListened: Date?
    }
    private let state = ObservedPreparation([UUID: Value]())
    var values: [UUID: Value] { state.value }
    func connect(_ works: [Work]) {
        state.connect {
            var values: [UUID: Value] = [:]
            for work in works where !work.isDeleted {
                let history = WorkListeningStore.history(work, includesDays: false)
                values[work.id] = Value(seconds: history.seconds, lastListened: history.lastListened)
            }
            return values
        }
    }
    func disconnect() { state.disconnect() }
}
