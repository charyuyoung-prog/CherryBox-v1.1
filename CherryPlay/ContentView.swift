import SwiftUI
import SwiftData
import UIKit

struct ContentView: View {
    @AppStorage(AppTheme.storageKey) private var appearance: AppAppearance = .day
    @AppStorage(PurchaseUnit.storageKey) private var purchaseUnitCode = PurchaseUnit.points.code
    @Environment(\.colorScheme) private var systemScheme
    private var theme: AppTheme { appearance.resolvedTheme(for: systemScheme) }
    @Query private var visibilityWorks: [Work]
    @Query private var tagLibraries: [PickTagLibraryRecord]
    @AppStorage(PlaybackStore.speakerProtectionKey) private var muteDeviceSpeaker = true
    @AppStorage(NowPlayingController.artworkPrivacyKey) private var lockScreenArtworkPrivacy = true
    private struct VisibilityState: Equatable {
        let id: UUID
        let hidden: Bool
        let trash: Date?
        let folders: Data?
    }
    private var visibilitySignature: [VisibilityState] {
        visibilityWorks.map { VisibilityState(id: $0.id, hidden: $0.isHidden, trash: $0.trashedAt, folders: $0.audioFolderOverrides) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }
    @State private var showingMissingMediaInventory = false
    @State private var selectedTab = 0
    @State private var floatingSubtitles = FloatingSubtitleController()
    @State private var openRosterRequest = 0
    @State private var openRosterCategory: LibraryTab = .characters
    @State private var previousTab = 1
    @State private var bottomBarCollapsed = false
    @State private var keyboardVisible = false
    @State private var playbackInputActive = false
    @State private var importedWork: Work?
    @State private var libraryNavigation = LibraryNavigation()
    @State private var player = PlaybackStore()
    @State private var windowScene: UIWindowScene?
    @State private var changingPlayerOrientation = false
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    private var hasMiniPlayer: Bool {
        player.currentTrack != nil && (player.isPlaying || player.currentTime < player.duration)
    }
    private var compactBottomBar: Bool { bottomBarCollapsed && hasMiniPlayer && selectedTab != 2 }
    private var bottomBarClearance: CGFloat { hasMiniPlayer ? 124 : 68 }
    @State private var tabReselectionRequest = 0

    @ViewBuilder private var bottomBar: some View {
        if selectedTab != 2 && !keyboardVisible && !playbackInputActive {
            BottomPlaybackBar(selectedTab: selectedTab, compact: compactBottomBar,
                              hasMiniPlayer: hasMiniPlayer,
                              selectTab: selectTab, expandMenu: { bottomBarCollapsed = false })
                .accessibilityIdentifier("app.bottomPlaybackBar")
        }
    }

    private func selectTab(_ tab: Int) {
        if selectedTab == tab, [0, 1, 3].contains(tab) {
            tabReselectionRequest += 1
        } else {
            changeTab(to: tab)
        }
    }

    private func changeTab(to tab: Int, openingWorkID: UUID? = nil) {
        guard selectedTab != tab, !changingPlayerOrientation else { return }
        if selectedTab == 2 {
            changingPlayerOrientation = true
            Task { @MainActor in
                let completed = await AppOrientation.returnToPortrait(in: windowScene)
                if completed {
                    if let openingWorkID {
                        let route = LibraryRoute.work(openingWorkID)
                        if libraryNavigation.path.last != route { libraryNavigation.path.append(route) }
                    }
                    applyTab(tab)
                }
                else {
                    AppOrientation.update(playerVisible: true, in: windowScene)
                    player.error = "屏幕尚未完成转回竖屏，请稍后再试退出。"
                }
                changingPlayerOrientation = false
            }
        } else {
            // 进入播放器时先保留竖屏，显示完成后由控制器回调开放横屏。
            applyTab(tab)
        }
    }

    private func applyTab(_ tab: Int) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { selectedTab = tab }
    }

    private var collapseGesture: some Gesture {
        // 页面预留高度固定，滑动途中即可收起，无需等待手指松开。
        DragGesture(minimumDistance: 12).onChanged { value in
            guard hasMiniPlayer, selectedTab != 2, !bottomBarCollapsed,
                  abs(value.translation.height) > 18,
                  abs(value.translation.height) > abs(value.translation.width) * 1.5 else { return }
            bottomBarCollapsed = true
        }
    }

    private var tabs: some View {
        TabView(selection: Binding(get: { selectedTab }, set: { changeTab(to: $0) })) {
            HomeView()
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("首页", systemImage: "house") }
            .tag(0)

            LibraryView(importedWork: $importedWork, openRosterRequest: openRosterRequest, openRosterCategory: openRosterCategory, navigation: libraryNavigation)
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("花名册", systemImage: "camera.macro") }
            .tag(1)

            PlayerView(openStory: { changeTab(to: 1, openingWorkID: $0) }) { changeTab(to: previousTab) }
            .background {
                PlayerOrientationActivation { scene in
                    guard selectedTab == 2, !changingPlayerOrientation else { return }
                    AppOrientation.update(playerVisible: true, in: scene)
                }.frame(width: 0, height: 0)
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("播放器", systemImage: "play.circle") }
            .tag(2)

            CollectionsView()
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("收藏夹", systemImage: "heart") }
            .tag(3)

            SettingsView(selectedAppearance: Binding(get: { appearance }, set: { value in
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { appearance = value }
            })) { work in
                importedWork = work
                changeTab(to: 1)
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("设定", systemImage: "gearshape") }
            .tag(4)
        }
    }

    @State private var tagCache = PickTagLibraryCache()
    private var styledTabs: some View {
        let tags = tagCache.read(definitions: tagLibraries.first?.definitions, order: tagLibraries.first?.tagOrder,
                                 deleted: tagLibraries.first?.deletedTagIDs, categories: tagLibraries.first?.categoryTexts)
        return tabs
        .toolbar(.hidden, for: .tabBar)
        .overlay(alignment: .bottom) { bottomBar }
        .simultaneousGesture(collapseGesture)
        .background(theme.palette.backgroundBottom.ignoresSafeArea())
        .background { ThemeWindowBackground(color: theme.palette.backgroundBottom, appearance: appearance).frame(width: 0, height: 0) }
        .animation(nil, value: appearance)
        .background { TabReselection(request: tabReselectionRequest).frame(width: 0, height: 0) }
        .background { AppPrivacyCover().frame(width: 0, height: 0) }
        .background {
            WindowSceneReader {
                windowScene = $0
                if selectedTab != 2, !changingPlayerOrientation {
                    AppOrientation.update(playerVisible: false, in: $0)
                }
            }.frame(width: 0, height: 0)
        }
        .environment(\.playbackContentClearance, selectedTab == 2 ? 0 : bottomBarClearance)
        .environment(\.setPlaybackInputActive, { playbackInputActive = $0 })
        .environment(\.appTheme, theme)
        .environment(\.purchaseUnit, PurchaseUnit(code: purchaseUnitCode))
        .environment(\.pickTagCategoryTexts, tags.categoryTexts)
        .environment(\.pickTagOrder, tags.order)
        .environment(\.deletedPickTags, tags.deleted)
        .environment(\.pickTagLibrary, tags.definitions)
        .environment(player)
        .task(id: player.currentTrack?.coverURL) {
            guard let url = player.currentTrack?.coverURL else { return }
            let version = MediaContentChanges.shared.artworkVersion(for: url)
            let request = await Task.detached(priority: .utility) {
                ArtworkThumbnailRequest(url: url, maximumPixels: 1200, crop: nil, version: version)
            }.value
            guard let request, !Task.isCancelled else { return }
            _ = await ArtworkThumbnailCache.load(request)
        }
        .environment(\.showPlayer, { changeTab(to: 2) })
        .environment(\.showFloatingSubtitles, { floatingSubtitles.toggle() })
        .environment(\.floatingSubtitlesEnabled, floatingSubtitles.enabled)
        .overlay(alignment: .topLeading) {
            FloatingSubtitleView(controller: floatingSubtitles) { changeTab(to: 2) }
                .environment(player)
        }
        .alert("悬浮字幕", isPresented: Binding(get: { floatingSubtitles.message != nil }, set: { if !$0 { floatingSubtitles.message = nil } })) {
            Button("好", role: .cancel) { floatingSubtitles.message = nil }
        } message: { Text(floatingSubtitles.message ?? "") }
        .environment(\.showPick, {
            openRosterCategory = .characters
            importedWork = nil
            openRosterRequest += 1
            changeTab(to: 1)
        })
        .environment(\.showHome, { changeTab(to: 0) })
        .environment(\.showWorks, {
            openRosterCategory = .works
            importedWork = nil
            openRosterRequest += 1
            changeTab(to: 1)
        })
        .tint(theme.palette.accent)
    }

    var body: some View {
        styledTabs
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .task {
            let trace = PerformanceTrace.begin(.playbackRestore)
            defer { trace.end() }
            await player.restoreLastTrack(context: modelContext)
        }
        .task(id: player.mediaRefreshRequest) { await player.refreshCurrentMediaIfNeeded() }
        .onChange(of: visibilitySignature) { player.applyVisibility() }
        .onChange(of: muteDeviceSpeaker) { player.applyOutputProtection() }
        .onChange(of: lockScreenArtworkPrivacy) { player.updateNowPlaying() }
        .onChange(of: selectedTab) { oldValue, newValue in
            PerformanceTrace.event(.tabChange, count: newValue)
            if newValue == 2, oldValue != 2 { previousTab = oldValue }
            if newValue == 2 { bottomBarCollapsed = false }
        }
        .onChange(of: hasMiniPlayer) {
            if !hasMiniPlayer { bottomBarCollapsed = false }
        }
        .onChange(of: scenePhase) {
            player.handleSceneChange()
            if scenePhase == .active {
                if !changingPlayerOrientation {
                    AppOrientation.update(playerVisible: selectedTab == 2, in: windowScene)
                }
                Task {
                    if let message = await TrashMaintenance.run(in: modelContext, prepare: { try player.releaseMedia(for: $0, message: "作品已到期清除") }) {
                        player.error = message
                    }
                    player.applyVisibility()
                }
            }
        }
        .alert("播放提示", isPresented: Binding(
            get: { player.error != nil }, set: { if !$0 { player.error = nil } }
        )) {
            if player.offersInventoryCheck {
                Button("检查库存") { player.error = nil; player.offersInventoryCheck = false; showingMissingMediaInventory = true }
            }
            Button("好", role: .cancel) { player.error = nil; player.offersInventoryCheck = false }
        }
        message: { Text(player.error ?? "") }
        .sheet(isPresented: $showingMissingMediaInventory) {
            LibraryNavigationStack {
                LibraryInventoryView(presentedAsSheet: true)
            }.environment(\.appTheme, theme)
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Work.self, PickTagLibraryRecord.self], inMemory: true)
}

private struct ShowPickKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}
extension EnvironmentValues {
    var showPick: () -> Void {
        get { self[ShowPickKey.self] }
        set { self[ShowPickKey.self] = newValue }
    }
}

private struct FloatingSubtitlesEnabledKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ShowFloatingSubtitlesKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}
extension EnvironmentValues {
    var floatingSubtitlesEnabled: Bool {
        get { self[FloatingSubtitlesEnabledKey.self] }
        set { self[FloatingSubtitlesEnabledKey.self] = newValue }
    }
    var showFloatingSubtitles: () -> Void {
        get { self[ShowFloatingSubtitlesKey.self] }
        set { self[ShowFloatingSubtitlesKey.self] = newValue }
    }
}

private struct ShowWorksKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}
extension EnvironmentValues {
    var showWorks: () -> Void {
        get { self[ShowWorksKey.self] }
        set { self[ShowWorksKey.self] = newValue }
    }
}

private struct ShowHomeKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    @Entry var purchaseUnit = PurchaseUnit.points

    var showHome: () -> Void {
        get { self[ShowHomeKey.self] }
        set { self[ShowHomeKey.self] = newValue }
    }
}
