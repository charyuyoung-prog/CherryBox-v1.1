import Foundation
import SwiftData

/// 播放列表只保存音轨引用和顺序，不复制媒体，也不级联删除源音轨。
@Model
final class TrackCollectionItem {
    @Attribute(.unique) var id: UUID = UUID()
    var collection: TrackCollection?
    @Relationship(deleteRule: .nullify) var track: Track?
    var addedAt: Date = Date()
    var position: Int = 0

    init(collection: TrackCollection, track: Track?, position: Int) {
        self.collection = collection
        self.track = track
        self.position = position
    }
}
