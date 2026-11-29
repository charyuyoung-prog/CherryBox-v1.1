import Foundation
import SwiftData

/// 用户确认的资料库重置。日志在数据库事务开始前落盘，启动时可继续同一次操作。
@MainActor enum LibraryResetStore {
    static let didReset = Notification.Name("CherryPlay.libraryDidReset")
    static let willReset = Notification.Name("CherryPlay.libraryWillReset")
    static let resetFailed = Notification.Name("CherryPlay.libraryResetFailed")
    nonisolated static var journal: URL {
        WorkFiles.privateLibraryLocation().appendingPathComponent("Database/LibraryReset-v1.json")
    }
    nonisolated static var isPending: Bool { FileManager.default.fileExists(atPath: journal.path) }
    static private(set) var isResetting = false

    static func reset(context: ModelContext, player: PlaybackStore) async throws {
        guard !isResetting else { throw BackupError.conflict }
        NotificationCenter.default.post(name: willReset, object: nil)
        do {
            try player.prepareLibraryReset()
            try context.save()
            try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{\"version\":1}".utf8).write(to: journal, options: .atomic)
            try await finish(context: context)
            NotificationCenter.default.post(name: didReset, object: nil)
        } catch {
            NotificationCenter.default.post(name: resetFailed, object: error.localizedDescription)
            throw error
        }
    }

    static func resumeIfNeeded(container: ModelContainer) async throws {
        if isPending { try await finish(context: ModelContext(container)) }
    }

    private static func finish(context: ModelContext) async throws {
        guard !isResetting else { throw BackupError.conflict }
        struct Request: Decodable { let version: Int }
        guard try JSONDecoder().decode(Request.self, from: Data(contentsOf: journal)).version == 1 else { throw BackupError.invalid }
        isResetting = true
        defer { isResetting = false }
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        do {
            for item in try context.fetch(FetchDescriptor<WorkListItem>()) { context.delete(item) }
            for item in try context.fetch(FetchDescriptor<TrackCollectionItem>()) { context.delete(item) }
            for item in try context.fetch(FetchDescriptor<PickProfile>()) { context.delete(item) }
            for item in try context.fetch(FetchDescriptor<WorkList>()) { context.delete(item) }
            for item in try context.fetch(FetchDescriptor<TrackCollection>()) { context.delete(item) }
            for item in try context.fetch(FetchDescriptor<Track>()) { context.delete(item) }
            for item in try context.fetch(FetchDescriptor<Work>()) { context.delete(item) }
            for item in try context.fetch(FetchDescriptor<PickTagLibraryRecord>()) { context.delete(item) }
            try context.save()
        } catch { context.rollback(); throw error }

        await WorkPresentationCache.shared.clear()
        await ArtworkThumbnailCache.clearAllAndWait()
        let cleanup = Task.detached(priority: .utility) {
            let manager = FileManager.default
            let root = try WorkFiles.privateLibraryURL()
            // 仅清理档案与派生索引。私人旧 Media、可见资料库和源文件均不在清理范围。
            for path in ["ArchiveAssets", "InventorySnapshots", "UnavailableTracks", "UnavailableSources"] {
                let target = try BackupArchive.safeURL(path, in: root)
                if manager.fileExists(atPath: target.path) { try manager.removeItem(at: target) }
            }
            try ScanFolderStore.shared.reset()
            try OpenListConnectionStore.clear()
        }
        try await cleanup.value
        if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        MediaContentChanges.shared.libraryWasRestored()
        try FileManager.default.removeItem(at: journal)
    }
}
