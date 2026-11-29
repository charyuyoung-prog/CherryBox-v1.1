import Foundation
import Observation
import SwiftData

nonisolated struct MediaChangeKind: OptionSet, Sendable {
    let rawValue: Int
    static let artwork = Self(rawValue: 1)
    static let subtitles = Self(rawValue: 2)
    static let audio = Self(rawValue: 4)
    static let documents = Self(rawValue: 8)
    static let all: Self = [.artwork, .subtitles, .audio, .documents]
    static func files(_ paths: [String]) -> Self {
        paths.reduce(into: Self()) { result, path in
            let ext = (path as NSString).pathExtension.lowercased()
            if ["png", "jpg", "jpeg", "heic", "webp"].contains(ext) { result.insert(.artwork) }
            else if ["srt", "vtt", "lrc"].contains(ext) { result.insert(.subtitles) }
            else if WorkFiles.playableExtensions.contains(ext) { result.insert(.audio) }
            else { result.insert(.documents) }
        }
    }
}
nonisolated struct ArtworkContentVersion: Hashable, Sendable {
    var cleared: UInt64 = 0
    var files: UInt64 = 0
}
nonisolated struct WorkMediaVersion: Equatable, Sendable {
    var summary: UInt64 = 0
    var presentation: UInt64 = 0
    var subtitles: UInt64 = 0
    var artwork: UInt64 = 0
}

/// 只记录本次运行的变化序号，不保存媒体或派生档案；修改成功后由存储入口统一发布。
@MainActor @Observable final class MediaContentChanges {
    static let shared = MediaContentChanges()
    private var works: [UUID: WorkMediaVersion] = [:]
    private var directories: [String: UInt64] = [:]
    private var artworkCleared: UInt64 = 0
    private var restoredRevision: UInt64 = 0
    @ObservationIgnored private var sequence: UInt64 = 0

    func version(for id: UUID) -> WorkMediaVersion {
        let value = works[id] ?? WorkMediaVersion()
        return WorkMediaVersion(summary: max(value.summary, restoredRevision), presentation: max(value.presentation, restoredRevision),
            subtitles: max(value.subtitles, restoredRevision), artwork: max(value.artwork, restoredRevision))
    }
    /// 整库恢复是明确的全库变化：一次序号使所有旧摘要和图片失效，不逐部发通知。
    func libraryWasRestored() {
        sequence &+= 1; restoredRevision = sequence
        works.removeAll(); directories.removeAll()
        ArtworkThumbnailCache.removeAll()
    }
    func artworkVersion(for url: URL) -> ArtworkContentVersion {
        var path = url.standardizedFileURL.path
        while path != "/" && !path.isEmpty {
            if let version = directories[path] { return ArtworkContentVersion(cleared: artworkCleared, files: version) }
            path = (path as NSString).deletingLastPathComponent
        }
        return ArtworkContentVersion(cleared: artworkCleared)
    }
    func publish(_ work: Work, kinds: MediaChangeKind) {
        guard !work.isDeleted, !kinds.isEmpty else { return }
        sequence &+= 1
        var value = version(for: work.id)
        value.presentation = sequence
        if kinds.contains(.subtitles) { value.subtitles = sequence }
        if kinds.contains(.artwork) {
            value.summary = sequence; value.artwork = sequence
            if !work.mediaDirectory.isEmpty, let root = try? WorkFiles.url(for: work.mediaDirectory) {
                let canonical = root.resolvingSymlinksInPath().standardizedFileURL
                directories[canonical.path] = sequence
                ArtworkThumbnailCache.remove(in: canonical)
            }
        }
        works[work.id] = value
    }
    func didClearArtwork() { artworkCleared &+= 1 }
}

/// 同一路径的字幕也可能被替换；仅在进入／刷新时比较轻量属性，不逐帧检查。
nonisolated struct MediaFileVersion: Equatable, Sendable {
    let modified: Date
    let created: Date
    let bytes: UInt64
    let number: UInt64
    init?(_ url: URL) {
        guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular,
              let modified = info[.modificationDate] as? Date,
              let created = info[.creationDate] as? Date,
              let bytes = info[.size] as? NSNumber, let number = info[.systemFileNumber] as? NSNumber else { return nil }
        self.modified = modified; self.created = created
        self.bytes = bytes.uint64Value; self.number = number.uint64Value
    }
}
