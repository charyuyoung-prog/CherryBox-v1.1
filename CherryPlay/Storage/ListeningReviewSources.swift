import Foundation
import Observation

/// 只在收听／显隐字段变化时重取对应作品的音轨，不在 View 重绘中展开关系。
@MainActor @Observable final class ListeningReviewSources {
    struct Request: Equatable {
        let ids: [UUID]
        let revision: Int
    }
    private(set) var revision = 0
    @ObservationIgnored private var cached: [UUID: ListeningReviewData.Source] = [:]
    @ObservationIgnored private(set) var preparedWorks = 0

    func snapshot(_ works: [Work]) async -> [ListeningReviewData.Source]? {
        let expected = revision
        let ids = Set(works.map(\.id))
        cached = cached.filter { ids.contains($0.key) }
        var seen = Set<UUID>()
        var result: [ListeningReviewData.Source] = []
        let clock = ContinuousClock()
        var lastPause = clock.now
        for work in works where seen.insert(work.id).inserted {
            guard !Task.isCancelled else { return nil }
            result.append(source(for: work))
            // 按实际耗时让出界面线程；缓存命中不再每部作品固定等待1ms。
            if lastPause.duration(to: clock.now) >= .milliseconds(4) {
                do { try await Task.sleep(for: .milliseconds(1)) }
                catch { return nil }
                guard revision == expected else { return nil }
                lastPause = clock.now
            }
        }
        guard !Task.isCancelled, revision == expected else { return nil }
        return result
    }

    private func source(for work: Work) -> ListeningReviewData.Source {
        let id = work.id
        if let value = cached[id] { return value }
        let result = withObservationTracking {
            ListeningReviewData.Source(id: id, tracks: WorkVisibility.visibleTracks(in: work).map {
                ListeningReviewData.TrackSource(cumulative: $0.playbackSeconds.isFinite ? max(0, $0.playbackSeconds) : 0,
                                               days: $0.listeningDays, id: $0.id)
            }, restoredListening: work.restoredListening)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.cached.removeValue(forKey: id) != nil else { return }
                self.revision += 1
            }
        }
        cached[id] = result
        preparedWorks += 1
        return result
    }
}
