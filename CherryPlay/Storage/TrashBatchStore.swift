import Foundation
import SwiftData

/// 确认时固定身份及入站时间，不处理随后新增、恢复或重新移入的档案。
struct TrashBatchItem: Identifiable, Equatable {
    enum ID: Hashable {
        case work(UUID)
        case character(String)
    }
    let id: ID
    let date: Date
    let name: String

    init?(work: Work) {
        guard !work.isDeleted, let date = work.trashedAt else { return nil }
        id = .work(work.id); self.date = date; name = work.displayTitle
    }
    init?(profile: PickProfile) {
        guard !profile.isDeleted, !profile.permanentlyDeleted, let date = profile.trashedAt else { return nil }
        id = .character(profile.catalogID); self.date = date
        name = profile.trashName ?? profile.customName ?? "角色"
    }
}

enum TrashBatchStore {
    struct Result {
        var completed = 0
        var skipped = 0
        var error: String?
    }

    static func apply(_ items: [TrashBatchItem], deleting: Bool, in context: ModelContext,
                      beforeDeletingWork: (UUID) throws -> Void = { _ in }) async -> Result {
        var result = Result()
        var seen = Set<TrashBatchItem.ID>()
        for item in items where seen.insert(item.id).inserted {
            do {
                try Task.checkCancellation()
                switch item.id {
                case .work(let id):
                    let work = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })).first
                    guard let work, !work.isDeleted, work.trashedAt == item.date else {
                        result.skipped += 1; continue
                    }
                    if deleting {
                        guard !WorkTrashStore.isPurging(id) else { throw WorkTitleError.unavailable }
                        try beforeDeletingWork(id)
                        try await WorkTrashStore.purge(work, in: context)
                    } else { try WorkTrashStore.restore(work, in: context) }
                case .character(let id):
                    let profile = try context.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { $0.catalogID == id })).first
                    guard let profile, !profile.isDeleted, !profile.permanentlyDeleted,
                          profile.trashedAt == item.date else {
                        result.skipped += 1; continue
                    }
                    if deleting { try PickTrashStore.purge(profile, in: context) }
                    else { try PickTrashStore.restore(profile, in: context) }
                }
                result.completed += 1
            } catch {
                // 各项复用原有保存／回退逻辑；失败后停止，明确呈现已完成数量。
                result.error = "已完成 \(result.completed) 项，处理「\(item.name)」时停止：\(error.localizedDescription)"
                break
            }
        }
        return result
    }
}
