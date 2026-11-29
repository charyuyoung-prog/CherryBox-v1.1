import SwiftUI
import SwiftData

@main struct MyApp: App {
    @UIApplicationDelegateAdaptor(OrientationAppDelegate.self) private var orientationDelegate
    @State private var container: ModelContainer?
    @State private var startupError: String?
    @State private var storageNotice: String?
    @State private var isOpeningLibrary = false
    @State private var libraryGeneration = UUID()
    @State private var isResetting = false
    @State private var resetError: String?
    @State private var startupResetPending = false
    @AppStorage(AppTheme.storageKey) private var appearance: AppAppearance = .day

    var body: some Scene {
        WindowGroup {
            Group {
                if let resetError, let container {
                    StorageErrorView(message: resetError, retry: {
                        Task { await retryReset(container) }
                    }, title: "清空尚未完成", explanation: "已确认的清空操作需要继续完成，之后即可重新导入。源文件保留。")
                    .disabled(isResetting)
                } else if let container {
                    ContentView()
                        .modelContainer(container)
                        .id(libraryGeneration)
                        .disabled(isResetting)
                        .overlay {
                            if isResetting {
                                ProgressView("正在清空资料库…").padding(24)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                } else if let startupError {
                    StorageErrorView(message: startupError, retry: {
                        Task { await openLibrary() }
                    }, title: startupResetPending ? "清空尚未完成" : "资料库暂时无法打开",
                       explanation: startupResetPending ? "请重试以继续已确认的清空操作。源文件保留。" : "请尝试重新打开。已有资料会保留。")
                } else {
                    StartupView()
                        .task { await openLibrary() }
                }
            }
            // 进入资料库后由 ThemeWindowBackground 同步窗口外观，避免两条外观切换路径叠加。
            .preferredColorScheme(container == nil ? appearance.colorScheme : nil)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                ArtworkThumbnailCache.removeAll()
            }
            .onReceive(NotificationCenter.default.publisher(for: LibraryResetStore.didReset)) { _ in
                isResetting = false
                resetError = nil
                storageNotice = nil
                libraryGeneration = UUID()
            }
            .onReceive(NotificationCenter.default.publisher(for: LibraryResetStore.willReset)) { _ in isResetting = true }
            .onReceive(NotificationCenter.default.publisher(for: LibraryResetStore.resetFailed)) { notification in
                isResetting = false
                if LibraryResetStore.isPending { resetError = notification.object as? String ?? "清空操作尚未完成。" }
            }
            .alert("存储提示", isPresented: Binding(get: { storageNotice != nil }, set: { if !$0 { storageNotice = nil } })) {
                Button("好", role: .cancel) { storageNotice = nil }
            } message: { Text(storageNotice ?? "") }
        }
    }

    private func retryReset(_ container: ModelContainer) async {
        guard !isResetting else { return }
        isResetting = true
        defer { isResetting = false }
        do {
            try await LibraryResetStore.resumeIfNeeded(container: container)
            resetError = nil; storageNotice = nil; libraryGeneration = UUID()
        } catch { resetError = error.localizedDescription }
    }

    private func openLibrary() async {
        guard container == nil, !isOpeningLibrary else { return }
        let startupTrace = PerformanceTrace.begin(.startup)
        defer { startupTrace.end() }
        isOpeningLibrary = true
        defer { isOpeningLibrary = false }
        do {
            let opened = try await Task.detached(priority: .userInitiated) {
                let trace = PerformanceTrace.begin(.databaseOpen)
                defer { trace.end() }
                let container = try LibraryStore.makeContainer()
                try await LibraryResetStore.resumeIfNeeded(container: container)
                let coverReport = try await WorkCoverArchiveMigration(modelContainer: container).run()
                let roleReport = try await WorkRoleImageArchiveMigration(modelContainer: container).run()
                let documentImagesUnavailable = try await WorkDocumentImageMigration(modelContainer: container).run()
                let portraitReport = try await PickPhotoArchiveMigration(modelContainer: container).run()
                // 旧人物摘录按现有资料补建，无法补建的记录留给下次检查。
                _ = try await DetachedPickArchiveMigration(modelContainer: container).run()
                // 只准备目录，不扫描或导入媒体；失败时仍允许打开资料库。
                let inboxError: String?
                do {
                    _ = try PendingWorkScan.inboxURL()
                    inboxError = nil
                } catch {
                    inboxError = "未能准备待导入文件夹：\(error.localizedDescription)\n可到“导入作品 → 扫描已解压文件夹”重试。"
                }
                let coverNotice = coverReport.unavailable == 0 ? nil : "\(coverReport.unavailable) 部作品原先采用的封面暂时不可用，档案与原选择已保留，没有改用其他图片。"
                let portraitNotice = portraitReport.unavailable == 0 ? nil : "\(portraitReport.unavailable) 份人物原先采用的头像暂时不可用，人物资料、裁剪与原选择已保留。"
                let roleNotice = roleReport.unavailable == 0 ? nil : "\(roleReport.unavailable) 张原先采用的角色图暂时不可用，角色资料与原选择已保留。"
                let documentNotice = documentImagesUnavailable == 0 ? nil : "\(documentImagesUnavailable) 张原先采用的图文图片暂时不可用，原引用和文字档案已保留。"
                return (container, [inboxError, coverNotice, portraitNotice, roleNotice, documentNotice].compactMap { $0 }.joined(separator: "\n"))
            }.value
            let cleanupMessage = await TrashMaintenance.run(in: opened.0.mainContext)
            container = opened.0
            startupError = nil
            // 不因清除失败阻止打开资料库，进入后显示可重试提示。
            let notices = [opened.1.isEmpty ? nil : opened.1, cleanupMessage].compactMap { $0 }
            storageNotice = notices.isEmpty ? nil : notices.joined(separator: "\n\n")
        } catch {
            startupResetPending = LibraryResetStore.isPending
            startupError = error.localizedDescription
        }
    }
}
