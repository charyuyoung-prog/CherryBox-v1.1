import Foundation
import SwiftData

/// 音轨的稳定身份。路径相对于所属作品目录，顺序不依赖关系数组。
@Model
final class Track {
    @Attribute(.unique) var id: UUID = UUID()
    var work: Work?
    var relativePath: String = ""
    /// nil 为本地音轨；远端按来源＋相对路径区分，不能仅按文件名合并。
    var openListFile: Data? = nil
    var openListAvailable: Bool = true
    var duration: Double?
    var defaultOrder: Int = 0
    /// 用户收听数据；旧记录自动以零位置、未收听迁移，不修改媒体。
    var listeningPosition: Double = 0
    /// 从统计功能启用后累计的实际播放秒数，定位和暂停不增加。
    var playbackSeconds: Double = 0
    /// 每日实际播放时长，独立于旧累计值；nil表示尚无可定位到日期的记录。
    var listeningDays: Data? = nil
    var lastListenedAt: Date?
    /// nil 表示不在稍后再听；顺序独立于作品排序和本次播放队列。
    var laterPosition: Int? = nil
    @Relationship(deleteRule: .cascade, inverse: \TrackCollectionItem.track)
    var collectionItems: [TrackCollectionItem] = []

    init(work: Work, relativePath: String, duration: Double?, defaultOrder: Int) {
        self.work = work
        self.relativePath = relativePath
        self.duration = duration
        self.defaultOrder = defaultOrder
    }
}
