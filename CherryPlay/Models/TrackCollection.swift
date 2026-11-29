import Foundation
import SwiftData

/// 用户创建的音轨播放列表，与作品收藏夹分别保存。
@Model
final class TrackCollection {
    @Attribute(.unique) var id: UUID = UUID()
    var name: String = ""
    var detail: String = ""
    var coverWorkID: UUID?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var lastListenedAt: Date?
    var position: Int = 0
    @Relationship(deleteRule: .cascade, inverse: \TrackCollectionItem.collection)
    var items: [TrackCollectionItem] = []

    var orderedItems: [TrackCollectionItem] {
        guard !isDeleted else { return [] }
        return items.filter { !$0.isDeleted && $0.track?.isDeleted == false && $0.track?.work != nil }.sorted {
            if $0.position != $1.position { return $0.position < $1.position }
            if $0.addedAt != $1.addedAt { return $0.addedAt < $1.addedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    var visibleItems: [TrackCollectionItem] { orderedItems.filter { $0.track.map { WorkVisibility.allows($0) } ?? false } }

    var coverWork: Work? {
        if let coverWorkID, let work = visibleItems.compactMap({ $0.track?.work }).first(where: { $0.id == coverWorkID }) { return work }
        return visibleItems.first?.track?.work
    }

    init(name: String, position: Int) {
        self.name = name
        self.position = position
        let now = Date()
        createdAt = now
        updatedAt = now
    }
}
