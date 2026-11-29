import Foundation
import Observation

/// 共用计算边界：数据变化时准备纯值，绘制只读value；失效合并到下一次主线程任务。
@MainActor @Observable final class ObservedPreparation<Value: Equatable> {
    private(set) var value: Value
    @ObservationIgnored private var producer: (@MainActor @Sendable () -> Value)?
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private(set) var preparationCount = 0
    init(_ initial: Value) { value = initial }
    func connect(_ producer: @escaping @MainActor @Sendable () -> Value) {
        self.producer = producer
        refresh()
    }
    func disconnect() { generation &+= 1; producer = nil }
    private func refresh() {
        guard let producer else { return }
        generation &+= 1
        let expected = generation
        let next = withObservationTracking { producer() } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.producer != nil, self.generation == expected else { return }
                self.refresh()
            }
        }
        preparationCount += 1
        if value != next { value = next }
    }
}
