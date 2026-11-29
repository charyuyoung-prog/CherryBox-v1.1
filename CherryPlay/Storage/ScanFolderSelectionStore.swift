import Foundation
import SwiftData

/// 目录选择与权限变化是明确事件；只发布有关故事的展示版本，不改数据库整理记录。
@MainActor enum ScanFolderSelectionStore {
    static func select(_ url: URL?, context: ModelContext) async throws -> ScanFolderStore.Selection {
        let task = Task.detached(priority: .utility) { try ScanFolderStore.shared.choose(url) }
        let change = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        // 目录保存已完成，即使页面随后离开，也要使旧的缺失展示失效。
        try refresh(change.changedRoots, context: context)
        return change.selection
    }
    static func refresh(_ roots: Set<UUID>, context: ModelContext) throws {
        for id in roots {
            let prefix = ScanFolderStore.prefix + id.uuidString + "/"
            // 数据库先按来源筛选，不为了一个文件夹取出整个人物／故事库。
            let request = FetchDescriptor<Work>(predicate: #Predicate { $0.mediaDirectory.contains(prefix) })
            for work in try context.fetch(request) where work.mediaDirectory.hasPrefix(prefix) && !work.isDeleted {
                MediaContentChanges.shared.publish(work, kinds: .all)
            }
        }
    }
}
