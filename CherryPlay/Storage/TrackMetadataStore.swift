import Foundation
import SwiftData

/// 用户整理与源标签分开；UUID 保持不变，不重命名或复制音频。
nonisolated struct TrackMetadataEdit: Codable, Sendable, Equatable {
    var title: String?
    /// nil 跟随源资料，空数组明确隐藏这一轨的内容要素。
    var tags: [String]?
}

@MainActor enum TrackMetadataStore {
    static func tags(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.components(separatedBy: CharacterSet(charactersIn: "\n\r／/、"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func save(title: String, tags: [String], restoresOriginal: Bool, track: Track,
                     expectedArchive: Data?, expectedPath: String, context: ModelContext) throws {
        guard !track.isDeleted, let work = track.work, !work.isDeleted, work.trashedAt == nil,
              track.relativePath == expectedPath, work.overviewArchive == expectedArchive else { throw EditError.changed }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.contains("\n"), !title.contains("\r") else { throw EditError.title }
        if expectedArchive != nil && WorkMetadataArchive.read(expectedArchive) == nil { throw EditError.changed }
        var overview = try WorkPresentation.overview(relativePath: work.mediaDirectory, archivedData: expectedArchive)
        if let root = overview.mediaRoot,
           overview.trackTags[root.appendingPathComponent(expectedPath).path.precomposedStringWithCanonicalMapping] == nil {
            overview.trackTags = WorkPresentation.originalTrackTags(root: root, indexedFiles: overview.mediaFiles)
                .merging(overview.trackTags) { _, archived in archived }
        }
        var archive = WorkMetadataArchive.read(expectedArchive) ?? WorkMetadataArchive(overview)
        // 补齐旧快照缺失的源标签索引，后续浏览和媒体清理仍可使用。
        archive.trackTags = (archive.trackTags ?? [:]).merging(WorkMetadataArchive(overview).trackTags ?? [:]) { archived, _ in archived }
        var edits = archive.trackEdits ?? [:]
        if restoresOriginal { edits.removeValue(forKey: track.id.uuidString) }
        else {
            let originalTitle = ((track.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension
            edits[track.id.uuidString] = TrackMetadataEdit(title: title == originalTitle ? nil : title, tags: tags)
        }
        archive.trackEdits = edits.isEmpty ? nil : edits
        work.overviewArchive = try archive.encoded()
        do { try context.save() }
        catch { work.overviewArchive = expectedArchive; throw error }
    }

    enum EditError: LocalizedError {
        case changed, title
        var errorDescription: String? {
            switch self {
            case .changed: "曲目或作品资料已变化，请重新打开编辑页。"
            case .title: "请填写一行曲目名称。"
            }
        }
    }
}

extension Track {
    var displayTitle: String {
        WorkMetadataArchive.read(work?.overviewArchive)?.trackEdits?[id.uuidString]?.title
            ?? ((relativePath as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
