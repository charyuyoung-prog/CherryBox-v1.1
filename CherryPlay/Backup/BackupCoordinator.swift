import Foundation
import Observation
import SwiftData

@Observable
final class BackupCoordinator {
    var busy = false
    var progress = 0.0
    var message = ""
    var error: String?
    var result: String?
    var exportURL: URL?
    var lightMode = LightBackupRestore.Mode.update
    var lightPreview: LightBackupRestore.Plan?
    var preview: BackupLibrary.Plan?
    @ObservationIgnored private var directory: URL?
    @ObservationIgnored private var prepared: PreparedBackup?
    @ObservationIgnored private var cancellation = Progress()

    func cancel() { cancellation.cancel() }
    private func start() throws -> URL {
        cancellation = Progress(); progress = 0; busy = true; error = nil; result = nil
        let root = try WorkFiles.libraryURL()
        let task = try BackupArchive.makeTaskDirectory(in: root); directory = task
        return root
    }
    private func update(_ text: String, _ value: Double) {
        message = text; progress = value
    }
    func export(context: ModelContext, player: PlaybackStore) async {
        guard !busy, preview == nil, lightPreview == nil, exportURL == nil else { return }
        player.pause()
        do {
            var snapshot = try BackupLibrary.snapshot(context, includePersonEntries: true)
            snapshot.version = 4; snapshot.kind = "lightweight"; snapshot.archivesPersonEntries = true
            let root = try start(); message = "正在准备备份"
            let directory = directory!, cancellation = cancellation
            let report: @Sendable (String, Double) -> Void = { [weak self] text, value in
                Task { @MainActor [weak self] in self?.update(text, value) }
            }
            let worker = Task.detached {
                try BackupArchive.export(snapshot, library: root, directory: directory, progress: cancellation, update: report)
            }
            exportURL = try await worker.value
            try BackupArchive.check(cancellation)
        } catch { handle(error); discard() }
        busy = false
    }
    func prepare(_ source: URL, context: ModelContext, player: PlaybackStore) async {
        guard !busy, preview == nil, lightPreview == nil, exportURL == nil else { return }
        player.pause()
        do {
            try context.save()
            let root = try start(); message = "正在读取备份"
            let directory = directory!, cancellation = cancellation
            let report: @Sendable (String, Double) -> Void = { [weak self] text, value in
                Task { @MainActor [weak self] in self?.update(text, value) }
            }
            let worker = Task.detached {
                try BackupArchive.prepare(source, library: root, directory: directory, progress: cancellation, update: report)
            }
            let backup = try await worker.value
            try BackupArchive.check(cancellation)
            let current = try BackupLibrary.snapshot(context)
            guard !RJRecordMigration.hasReimportedWorks(old: backup.manifest, current: current) else {
                throw BackupError.reimportedLibraryUseRecords
            }
            if backup.manifest.isLightweight { lightPreview = try LightBackupRestore.plan(backup.manifest, mode: lightMode, context: context) }
            else { preview = try BackupLibrary.plan(backup.manifest, context: context) }
            prepared = backup
        } catch { handle(error); discard() }
        busy = false
    }
    func restore(context: ModelContext, player: PlaybackStore) async {
        if lightPreview != nil { await restoreLight(context: context, player: player); return }
        guard !busy, let prepared else { return }
        busy = true; progress = 0; message = "正在恢复资料"; preview = nil; cancellation = Progress()
        var receipt: BackupFileReceipt?
        do {
            player.pause(); try context.save()
            let plan = try BackupLibrary.plan(prepared.manifest, context: context)
            let root = try WorkFiles.libraryURL(), cancellation = cancellation
            let report: @Sendable (String, Double) -> Void = { [weak self] text, value in
                Task { @MainActor [weak self] in self?.update(text, value) }
            }
            let worker = Task.detached {
                try BackupRestoreFiles.install(plan, prepared: prepared, library: root, progress: cancellation, update: report)
            }
            receipt = try await worker.value
            try BackupArchive.check(cancellation)
            try BackupLibrary.insert(plan, context: context)
            prepared.manifest.preferences.restoreMissing()
            player.applyVisibility()
            result = "恢复完成。\n" + plan.summary + "\n补回 \(receipt!.restoredFiles) 个文件，保留 \(receipt!.preservedFiles) 个已有文件。"
        } catch { receipt?.undo(); handle(error) }
        busy = false; discard()
    }
    func changeLightMode(_ mode: LightBackupRestore.Mode, context: ModelContext) {
        guard !busy, let prepared, prepared.manifest.isLightweight else { return }
        do { lightMode = mode; lightPreview = try LightBackupRestore.plan(prepared.manifest, mode: mode, context: context) }
        catch { self.error = error.localizedDescription }
    }
    private func restoreLight(context: ModelContext, player: PlaybackStore) async {
        guard !busy, let prepared, let plan = lightPreview else { return }
        busy = true; cancellation = Progress(); message = "正在恢复轻量档案"; progress = 0
        var receipt: LightBackupFileReceipt?
        var keepRecovery = false
        do {
            if let id = player.currentTrack?.workID { try player.releaseMedia(for: id, message: "档案已恢复，请重新选择音轨") }
            guard try LightBackupRestore.fingerprint(context) == plan.current else { throw BackupError.conflict }
            let root = try WorkFiles.libraryURL(), cancellation = cancellation
            let worker = Task.detached { try LightBackupFiles.install(plan, prepared: prepared, library: root, progress: cancellation) }
            receipt = try await worker.value
            try BackupArchive.check(cancellation)
            try LightBackupRestore.apply(plan, context: context, workCounts: receipt?.workCounts ?? [:],
                                         workMediaFiles: receipt?.workMediaFiles ?? [:])
            let defaults = UserDefaults.standard
            for (key, value) in plan.manifest.preferences.booleans { defaults.set(value, forKey: key) }
            for (key, value) in plan.manifest.preferences.strings { defaults.set(value, forKey: key) }
            for (key, value) in plan.manifest.preferences.integers ?? [:] { defaults.set(value, forKey: key) }
            player.applyVisibility()
            result = "恢复完成。\n" + plan.summary + "\n原音视频文件保留。缺失媒体可通过关联原文件接回。"
        } catch {
            do { try receipt?.undo() }
            catch { keepRecovery = true; self.error = LightBackupRestoreError.recovery(prepared.directory.path).localizedDescription }
            if error is LightBackupRestoreError { keepRecovery = true }
            if !keepRecovery { handle(error) }
        }
        busy = false
        if keepRecovery { directory = nil }
        discard()
    }
    func finishExport(_ error: Error? = nil) {
        if let error { handle(error) }
        else { result = "备份已保存。请妥善保管这个 ZIP 文件；恢复时选择原文件即可。" }
        discard()
    }
    func discard() {
        exportURL = nil; preview = nil; lightPreview = nil; prepared = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
    }
    private func handle(_ error: Error) {
        if error is CancellationError || cancellation.isCancelled { result = "已取消。" }
        else { self.error = error.localizedDescription }
    }
}

extension BackupCoordinator {
    func restoreArchive(_ inspection: ArchiveRestoreInspection, categories: Set<ArchiveRestoreCategory>,
                        handling: ArchiveRestoreHandling, context: ModelContext, player: PlaybackStore) async {
        guard !busy, inspection.ready, let sourceURL = inspection.url, !categories.isEmpty else { return }
        let expectedWorks = inspection.incoming, expectedTargets = inspection.targetIDs
        let expectedMissing = Set(inspection.missing.map(\.id)), share = inspection.isShare
        var receipt: LightBackupFileReceipt?
        var keepRecovery = false
        defer {
            if keepRecovery { directory = nil }
            discard()
            busy = false
        }
        do {
            let root = try start()
            message = "正在验证备份"
            let directory = directory!, cancellation = cancellation
            let worker = Task.detached {
                if share {
                    let backup = try LibraryMetadataShare.read(sourceURL)
                    let manifest = try backup.restoreManifest()
                    return (PreparedBackup(manifest: manifest, directory: directory), ArchiveRestoreInspection.source(backup))
                }
                let prepared = try BackupArchive.prepare(sourceURL, library: root, directory: directory,
                                                         progress: cancellation, update: { _, _ in })
                return (prepared, ArchiveRestoreInspection.source(prepared.manifest))
            }
            let (prepared, source) = try await worker.value
            try BackupArchive.check(cancellation)
            guard source.works == expectedWorks, categories.isSubset(of: source.categories) else { throw BackupError.conflict }
            let fresh = ArchiveRestoreInspection()
            try fresh.resolve(source, context: context)
            guard fresh.targetIDs == expectedTargets, Set(fresh.missing.map(\.id)) == expectedMissing else { throw BackupError.conflict }
            if let id = player.currentTrack?.workID, expectedTargets.values.contains(id) && handling != .newOnly &&
                !categories.isDisjoint(with: [.tracks, .listening, .tags]) {
                try player.releaseMedia(for: id, message: "正在恢复档案，请重新选择音轨")
            }
            let plan = try LightBackupRestore.scopedPlan(prepared.manifest, targets: fresh.targetIDs,
                eligible: Set(fresh.targetIDs.keys).union(expectedMissing), categories: categories, handling: handling, context: context)
            message = "正在恢复档案"
            if !plan.manifest.payloads.isEmpty {
                let install = Task.detached {
                    try LightBackupFiles.install(plan, prepared: prepared, library: root, progress: cancellation)
                }
                receipt = try await install.value
            }
            try BackupArchive.check(cancellation)
            try LightBackupRestore.apply(plan, context: context)
            if categories.contains(.settings) {
                let defaults = UserDefaults.standard
                for (key, value) in plan.manifest.preferences.booleans { defaults.set(value, forKey: key) }
                for (key, value) in plan.manifest.preferences.strings { defaults.set(value, forKey: key) }
                for (key, value) in plan.manifest.preferences.integers ?? [:] { defaults.set(value, forKey: key) }
            }
            player.applyVisibility()
            result = "恢复完成。\n" + plan.summary
        } catch {
            do { try receipt?.undo() }
            catch { keepRecovery = true; self.error = LightBackupRestoreError.recovery(directory?.path ?? "").localizedDescription }
            if error is LightBackupRestoreError { keepRecovery = true; self.error = error.localizedDescription }
            if !keepRecovery { handle(error) }
        }
    }
}
