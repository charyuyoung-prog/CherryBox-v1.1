import Foundation
import SwiftData

/// 队列只引用原音轨；排序取自 defaultOrder，不依赖 SwiftData 关系数组顺序。
@MainActor struct PlaybackQueueItem: Identifiable {
    let track: Track
    let mediaVersion: WorkMediaVersion
    let title: String
    let groupTitle: String
    let cover: URL?
    let subtitle: URL?
    let id: UUID

    init(track: Track, title: String, groupTitle: String, cover: URL?, subtitle: URL?, mediaVersion: WorkMediaVersion? = nil) {
        self.id = track.id; self.track = track; self.title = title; self.groupTitle = groupTitle; self.cover = cover; self.subtitle = subtitle
        self.mediaVersion = mediaVersion ?? track.work.map { MediaContentChanges.shared.version(for: $0.id) } ?? WorkMediaVersion()
    }

    static func items(for work: Work, presentation: WorkPresentation, includingRemoved: Bool = false,
                      selectedTracks: [Track]? = nil) -> [Self] {
        let displayed = Dictionary(presentation.groups.flatMap { group in
            group.tracks.map { ($0.id, ($0, group.title)) }
        }, uniquingKeysWith: { first, _ in first })
        let tracks = selectedTracks.map { WorkVisibility.visibleTracks($0.filter { $0.work?.id == work.id }) }
            ?? WorkVisibility.visibleTracks(work.sourceTracks)
        return tracks.sorted {
            if $0.defaultOrder != $1.defaultOrder { return $0.defaultOrder < $1.defaultOrder }
            if $0.relativePath != $1.relativePath { return $0.relativePath < $1.relativePath }
            return $0.id.uuidString < $1.id.uuidString
        }.filter { includingRemoved || !WorkAudioManagementStore.excludedPaths(for: work, online: $0.openListFile != nil).contains($0.relativePath) }.compactMap { track in
            guard let detail = displayed[track.id], detail.0.isAvailable else { return nil }
            return Self(track: track,
                title: detail.0.title,
                groupTitle: detail.1, cover: presentation.overview.cover, subtitle: detail.0.subtitle, mediaVersion: presentation.mediaVersion)
        }
    }

    static func items(for works: [Work], context: ModelContext) async throws -> [Self] {
        var result: [Self] = []
        var seen = Set<UUID>()
        for work in works {
            try Task.checkCancellation()
            guard !work.isDeleted, !work.isHidden, work.trashedAt == nil,
                  seen.insert(work.id).inserted else { continue }
            let tracks = WorkVisibility.visibleTracks(work.sourceTracks)
            guard !tracks.isEmpty else { continue }
            let presentation = try await TrackStore.loadPresentation(for: work, context: context, selectedTracks: tracks)
            try Task.checkCancellation()
            let available = Set(presentation.groups.flatMap(\.tracks).filter(\.isAvailable).map(\.id))
            result.append(contentsOf: items(for: work, presentation: presentation,
                                            selectedTracks: tracks.filter { available.contains($0.id) }))
        }
        return result
    }

    static func items(for tracks: [Track], context: ModelContext) async throws -> [Self] {
        var details: [UUID: Self] = [:]
        var works: [UUID: Work] = [:]
        for track in tracks { if let work = track.work { works[work.id] = work } }
        for work in works.values {
            let presentation = try await TrackStore.loadPresentation(for: work, context: context, includingRemoved: true, selectedTracks: tracks.filter { $0.work?.id == work.id })
            for item in items(for: work, presentation: presentation, includingRemoved: true, selectedTracks: tracks.filter { $0.work?.id == work.id }) { details[item.id] = item }
        }
        try Task.checkCancellation()
        return WorkVisibility.visibleTracks(tracks).compactMap { details[$0.id] }
    }
}
