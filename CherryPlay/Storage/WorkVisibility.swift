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
    static func visibleTracks(in work: Work) -> [Track] {
        guard !work.isDeleted, !work.isHidden, work.trashedAt == nil else { return [] }
        return work.tracks.filter { track in
            guard !track.isDeleted, track.work != nil else { return false }
            if track.work?.id != work.id { return allows(track) }
            return allows(track)
        }
    }
    static func allows(_ track: Track) -> Bool {
        guard !track.isDeleted, let work = track.work, !work.isDeleted else { return false }
        let data = track.openListFile == nil ? work.audioFolderOverrides : work.openListFolderOverrides
        let folders = data.flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } ?? [:]
        return !work.isHidden && work.trashedAt == nil && (folders[(track.relativePath as NSString).deletingLastPathComponent] ?? true)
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
