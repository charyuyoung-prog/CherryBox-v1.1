import Foundation
import SwiftData

/// iOS 不保证后台准点执行；启动及回到前台时清除满30天的档案。
enum TrashMaintenance {
    private static var running = false
    static func run(in context: ModelContext, now: Date = Date(), prepare: (UUID) throws -> Void = { _ in }) async -> String? {
        guard !running, !WorkTrashStore.hasActivePurge else { return nil }
        let trace = PerformanceTrace.begin(.trashMaintenance)
        defer { trace.end() }
        running = true
        defer { running = false }
        var failures: [String] = []
        do {
            let tickets = try TrashMediaStore.tickets().filter { !WorkTrashStore.isPurging($0.id) }
            // 兼容旧版已隔离但未完成的事务：即使档案已删除，也只归还原文件，绝不续删媒体。
            for ticket in tickets { try TrashMediaStore.undo(ticket) }
            // 由数据库筛选回收站项，避免每次启动和回前台都装载整个正常资料库。
            let works = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.trashedAt != nil }))
            for work in works where !work.isDeleted && TrashRetention.expired(work.trashedAt, now: now) {
                do { try prepare(work.id); try await WorkTrashStore.purge(work, in: context) }
                catch { failures.append(error.localizedDescription) }
            }
            let profiles = try context.fetch(FetchDescriptor<PickProfile>(
                predicate: #Predicate { $0.trashedAt != nil && !$0.permanentlyDeleted }))
            for profile in profiles where TrashRetention.expired(profile.trashedAt, now: now) {
                do { try PickTrashStore.purge(profile, in: context) }
                catch { failures.append(error.localizedDescription) }
            }
        } catch { failures.append(error.localizedDescription) }
        return failures.isEmpty ? nil : Array(Set(failures)).sorted().joined(separator: "\n")
    }
}
