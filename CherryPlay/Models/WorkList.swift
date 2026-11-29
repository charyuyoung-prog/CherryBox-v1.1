import Foundation
import SwiftData

/// 收藏夹引用整部作品，成员顺序通过条目的 position 保存。
@Model
final class WorkList {
    @Attribute(.unique) var id: UUID = UUID()
    var name: String = ""
    var detail: String = ""
    var coverWorkID: UUID?
    var usesCustomOrder: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \WorkListItem.list)
    var items: [WorkListItem] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var lastListenedAt: Date?
    var position: Int = 0

    var orderedItems: [WorkListItem] {
        guard !isDeleted else { return [] }
        return items.filter { $0.work != nil }.sorted {
            if usesCustomOrder, $0.position != $1.position { return $0.position < $1.position }
            if $0.addedAt != $1.addedAt { return $0.addedAt < $1.addedAt }
            if $0.position != $1.position { return $0.position < $1.position }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    var visibleItems: [WorkListItem] { orderedItems.filter { $0.work?.isHidden == false && $0.work?.trashedAt == nil } }

    var coverWork: Work? {
        guard !isDeleted else { return nil }
        if let coverWorkID, let work = visibleItems.compactMap(\.work).first(where: { $0.id == coverWorkID }) { return work }
        return visibleItems.min {
            $0.addedAt == $1.addedAt ? $0.position < $1.position : $0.addedAt < $1.addedAt
        }?.work
    }

    init(name: String, position: Int) {
        self.name = name
        self.position = position
        let now = Date()
        createdAt = now
        updatedAt = now
    }
}
