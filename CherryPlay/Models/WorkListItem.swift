import Foundation
import SwiftData

/// 收藏夹成员只引用作品；删除条目或收藏夹不删除作品与媒体。
@Model
final class WorkListItem {
    @Attribute(.unique) var id: UUID = UUID()
    var list: WorkList?
    @Relationship(deleteRule: .nullify) var work: Work?
    var addedAt: Date = Date()
    var position: Int = 0
    /// 仅属于这个收藏夹中的成员，不写入作品资料。
    var review: String = ""

    init(list: WorkList, work: Work?, position: Int) {
        self.list = list
        self.work = work
        self.position = position
    }
}
