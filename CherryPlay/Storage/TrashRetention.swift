import Foundation

nonisolated enum TrashRetention {
    static func expires(_ date: Date) -> Date { date.addingTimeInterval(30 * 24 * 60 * 60) }
    static func remainingText(_ date: Date, now: Date = Date()) -> String {
        let seconds = expires(date).timeIntervalSince(now)
        guard seconds > 0 else { return "已到期" }
        let minutes = max(1, Int(ceil(seconds / 60)))
        let days = minutes / (24 * 60)
        let hours = (minutes % (24 * 60)) / 60
        if days > 0 { return "剩余 \(days) 天 \(hours) 小时" }
        if hours > 0 { return "剩余 \(hours) 小时 \(minutes % 60) 分钟" }
        return "剩余 \(minutes) 分钟"
    }

    static func expired(_ date: Date?, now: Date = Date()) -> Bool {
        date.map { now >= expires($0) } ?? false
    }
}

nonisolated enum TrashError: LocalizedError {
    case expired, unsafe, sharedMedia, pendingCleanup, sourceUsedByNewWork
    var errorDescription: String? {
        switch self {
        case .expired: "已超过30天保留期，无法恢复。"
        case .unsafe: "媒体目录或回收记录异常，已停止清除并保留文件。"
        case .sharedMedia: "另一部作品也引用这个媒体目录，无法安全清除。请先检查原文件关联。"
        case .pendingCleanup: "档案已永久删除，但媒体副本尚未完全清除。下次打开 App 时会重试释放空间。"
        case .sourceUsedByNewWork: "原来源已关联另一部作品。请先将占用来源的作品移入回收站，再恢复这份旧档案。"
        }
    }
}
