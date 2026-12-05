import Foundation
import SwiftData

/// 显隐只是整理规则，始终保留源文件、音轨记录和引用。
enum WorkVisibility {
    static func folderOverrides(for work: Work) -> [String: Bool] {
        guard let data = work.usesOpenList ? work.openListFolderOverrides : work.audioFolderOverrides else { return [:] }
        return (try? JSONDecoder().decode([String: Bool].self, from: data)) ?? [:]
    }
    struct AudioRules {
        let folders: [String: Bool]
        init(_ work: Work) { folders = WorkVisibility.folderOverrides(for: work) }
        func allows(path: String) -> Bool {
            folders[(path as NSString).deletingLastPathComponent] ?? true
        }
    }
    static func allowsAudio(path: String, in work: Work) -> Bool {
        AudioRules(work).allows(path: path)
    }
    nonisolated static func visibleTracks(in work: Work) -> [Track] {
        guard !work.isDeleted, !work.isHidden, work.trashedAt == nil else { return [] }
        let local = decodeFolders(work.audioFolderOverrides)
        let remote = decodeFolders(work.openListFolderOverrides)
        return work.tracks.filter { track in
            guard !track.isDeleted, let owner = track.work else { return false }
            guard owner.id == work.id, !owner.isDeleted else { return allows(track) }
            let folders = track.openListFile == nil ? local : remote
            return folders[(track.relativePath as NSString).deletingLastPathComponent] ?? true
        }
    }

    nonisolated static func allows(_ track: Track) -> Bool {
        guard !track.isDeleted, let work = track.work, !work.isDeleted,
              !work.isHidden, work.trashedAt == nil else { return false }
        let data = track.openListFile == nil ? work.audioFolderOverrides : work.openListFolderOverrides
        return decodeFolders(data)[(track.relativePath as NSString).deletingLastPathComponent] ?? true
    }

    private nonisolated static func decodeFolders(_ data: Data?) -> [String: Bool] {
        data.flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } ?? [:]
    }
    static func visibleTracks(_ tracks: [Track]) -> [Track] {
        return tracks.filter { track in
            guard !track.isDeleted, let work = track.work, !work.isDeleted,
                  !work.isHidden, work.trashedAt == nil else { return false }
            return allows(track)
        }
    }
    static func presentation(_ content: WorkPresentation, for work: Work, availableOnly: Bool = false) -> WorkPresentation {
        var result = content
        let rules = AudioRules(work)
        result.groups = content.groups.compactMap { group in
            var copy = group
            copy.tracks = group.tracks.filter { (!availableOnly || $0.isAvailable) && rules.allows(path: $0.relativePath) }
            return copy.tracks.isEmpty ? nil : copy
        }
        return result
    }
}
