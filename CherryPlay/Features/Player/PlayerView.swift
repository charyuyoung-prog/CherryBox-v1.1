import SwiftUI
import UIKit
import AVFoundation

struct PlayerSubtitleDefaults: DynamicProperty {
    @AppStorage(PlaybackDefaultPreferences.subtitlesKey) private var legacyShowsSubtitles = true
    @AppStorage(PlaybackDefaultPreferences.subtitleModeKey) private var legacyMode = ""
    @AppStorage(PlayerStyle.normal.subtitlePreferenceKey) private var normal = ""
    @AppStorage(PlayerStyle.subtitles.subtitlePreferenceKey) private var subtitlesA = ""
    @AppStorage(PlayerStyle.subtitlesB.subtitlePreferenceKey) private var subtitlesB = ""
    @AppStorage(PlayerStyle.call.subtitlePreferenceKey) private var faceTime = ""

    var snapshot: [PlayerStyle: PlaybackSubtitlePreference] {
        Dictionary(uniqueKeysWithValues: PlayerStyle.allCases.map { ($0, mode(for: $0)) })
    }

    func mode(for style: PlayerStyle) -> PlaybackSubtitlePreference {
        let saved: String
        switch style {
        case .normal: saved = normal
        case .subtitles: saved = subtitlesA
        case .subtitlesB: saved = subtitlesB
        case .call: saved = faceTime
        }
        if let option = PlaybackSubtitlePreference(rawValue: saved), style.subtitleOptions.contains(option) {
            return option
        }
        if let previous = PlaybackSubtitlePreference(rawValue: legacyMode) {
            return style.subtitleOptions.contains(previous) ? previous : style.standardSubtitles
        }
        return legacyShowsSubtitles ? style.standardSubtitles : .off
    }

    func set(_ mode: PlaybackSubtitlePreference, for style: PlayerStyle) {
        switch style {
        case .normal: normal = mode.rawValue
        case .subtitles: subtitlesA = mode.rawValue
        case .subtitlesB: subtitlesB = mode.rawValue
        case .call: faceTime = mode.rawValue
        }
    }
}

private enum PlayerPanel: Hashable, Identifiable {
    case queue, sleepTimer, speed, workInformation(UUID)
    var id: Self { self }
}

private struct LandscapeWorkInformation: Identifiable {
    let id: UUID
}

// 紧凑菜单等入口使用无动画事务，原生底部面板可使用系统过渡。
var playerPopupTransaction: Transaction {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    return transaction
}

struct PlayerView: View {
    @AppStorage(AppTheme.storageKey) private var appearance: AppAppearance = .day
    @AppStorage(PlaybackStore.speakerProtectionKey) private var protectsDeviceSpeaker = true
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    var openStory: ((UUID) -> Void)? = nil
    let closePlayer: () -> Void
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PlayerStyle.normal.subtitleFontSizeKey) private var normalSubtitleSize = 0
    @AppStorage(PlayerStyle.subtitles.subtitleFontSizeKey) private var subtitleASize = 0
    @AppStorage(PlayerStyle.subtitlesB.subtitleFontSizeKey) private var subtitleBSize = 0
    @AppStorage(PlayerStyle.call.subtitleFontSizeKey) private var faceTimeSubtitleSize = 0
    @State private var showingSubtitleSizes = false

    private var savedSubtitleFontSize: Int {
        get {
            switch style {
            case .normal: normalSubtitleSize
            case .subtitles: subtitleASize
            case .subtitlesB: subtitleBSize
            case .call: faceTimeSubtitleSize
            }
        }
        nonmutating set {
            switch style {
            case .normal: normalSubtitleSize = newValue
            case .subtitles: subtitleASize = newValue
            case .subtitlesB: subtitleBSize = newValue
            case .call: faceTimeSubtitleSize = newValue
            }
        }
    }
    @ScaledMetric(relativeTo: .title2) private var fullScreenSubtitleScale: CGFloat = 1
    @ScaledMetric(relativeTo: .title3) private var standardSubtitleScale: CGFloat = 1

    private var subtitleFontSize: CGFloat {
        let selected = PlaybackDefaultPreferences.normalizedSubtitleFontSize(savedSubtitleFontSize)
        let fullScreen = style.usesSubtitleLayout
        let base = selected == 0 ? (fullScreen ? 22 : 20) : selected
        return min(28, CGFloat(base) * (fullScreen ? fullScreenSubtitleScale : standardSubtitleScale))
    }
    @ScaledMetric(relativeTo: .title2) private var defaultTrackTitleFontSize: CGFloat = 20
    @AppStorage(PlaybackSeekPreferences.backwardKey) private var savedBackwardSeconds = 10
    @AppStorage(PlaybackSeekPreferences.forwardKey) private var savedForwardSeconds = 10
    private var backwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedBackwardSeconds) ? savedBackwardSeconds : 10 }
    private var forwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedForwardSeconds) ? savedForwardSeconds : 10 }
    @AppStorage(PlaybackDefaultPreferences.playerStyleKey) private var defaultPlayerStyle: PlayerStyle = .normal
    private var subtitleDefaults = PlayerSubtitleDefaults()
    @AppStorage(PlaybackDefaultPreferences.faceTimeHeaderFollowsControlsKey) private var faceTimeHeaderFollowsControls = false
    @AppStorage(PlaybackDefaultPreferences.portraitTitleFollowsControlsKey) private var defaultTitleFollowsControls = true
    @AppStorage(PlaybackDefaultPreferences.faceTimeButtonsFollowControlsKey) private var faceTimeButtonsFollowControls = true
    private var style: PlayerStyle {
        if player.videoPlayer != nil { return .normal }
        return player.sessionPlayerStyle ?? defaultPlayerStyle
    }
    @State private var showsFullScreenVideo = false
    @State private var showsVideoControls = true
    @State private var faceTimeControlsVisible = true
    @State private var normalControlsVisible = true
    @State private var subtitleControlsVisible = true
    @AppStorage("player.fullScreenControlsCanHide") private var fullScreenControlsCanHide = true
    @State private var panel: PlayerPanel?
    @State private var pendingQueueStoryID: UUID?
    @State private var landscapeWorkInformation: LandscapeWorkInformation?
    @State private var subtitleVisibilityOverrides: [PlayerStyle: Bool] = [:]
    @State private var subtitleLayoutOverrides: [PlayerStyle: PlaybackSubtitlePreference] = [:]
    @State private var showingPlayerMenu = false
    private var playerMenuPresentation: Binding<Bool> { $showingPlayerMenu.transaction(playerPopupTransaction) }
    @State private var pendingFloatingSubtitles: Bool?
    @State private var opensSpeedPanelAfterMenu = false
    @Environment(\.floatingSubtitlesEnabled) private var floatingSubtitlesEnabled
    @Environment(\.showFloatingSubtitles) private var showFloatingSubtitles
    @State private var windowScene: UIWindowScene?
    @State private var artworkDraft: PlayerArtworkPlacement?
    @State private var editingArtworkWorkID: UUID?
    @State private var editingArtworkKey: String?
    @State private var artworkSaveError: String?
    @State private var artworkCharacterSelection: (workID: UUID, characters: [PlayerArtworkCharacter])?
    @State private var defaultArtworkSize: CGSize?

    private var showSubtitles: Bool {
        get { subtitleVisibilityOverrides[style] ?? (subtitleDefaults.mode(for: style) != .off) }
        nonmutating set { subtitleVisibilityOverrides[style] = newValue }
    }
    private var activeSubtitleLayout: PlaybackSubtitlePreference {
        if let override = subtitleLayoutOverrides[style] { return override }
        let mode = subtitleDefaults.mode(for: style)
        return mode == .off ? style.standardSubtitles : mode
    }
    private var usesMultilineSubtitles: Bool { activeSubtitleLayout == .multiple }

    private var showsDefaultTitle: Bool { artworkDraft == nil && (controlsVisible || !defaultTitleFollowsControls) }
    private var landscape: Bool { verticalSizeClass == .compact }
    private var isPortraitStyleA: Bool { style == .subtitles && !landscape }
    private var controlsVisible: Bool { style == .normal ? normalControlsVisible && artworkDraft == nil : (style.usesSubtitleLayout ? subtitleControlsVisible : faceTimeControlsVisible) }

    var body: some View {
        LibraryNavigationStack {
            ZStack {
                if theme == .day && (style == .normal || style == .subtitles) {
                    LinearGradient(colors: [Color(red: 0.95, green: 0.81, blue: 0.83),
                                            Color(red: 0.93, green: 0.74, blue: 0.79),
                                            Color(red: 0.95, green: 0.81, blue: 0.82)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                } else {
                    HomeAtmosphere()
                }
                if let track = player.currentTrack {
                    if style == .subtitles {
                        SubtitleCoverBackground(url: selectedArtworkURL, landscape: landscape, placement: artworkDraft ?? savedArtworkPlacement)
                    } else if style == .call || style == .subtitlesB {
                        PlayerCoverBackground(url: selectedArtworkURL, verticalOffset: landscape ? 0 : 40, landscapeShift: landscape ? 24 : 0,
                                              placement: artworkDraft ?? savedArtworkPlacement)
                        if style == .subtitlesB {
                            subtitleBackgroundTint
                        }
                    }
                    if style == .normal && artworkDraft == nil {
                        Button { toggleControls() } label: {
                            Color.clear.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(controlsVisible ? "隐藏播放控制" : "显示播放控制")
                    }
                    GeometryReader { geometry in
                        ZStack {
                            if style == .call {
                                callLayout(track, geometry: geometry)
                            } else if style.usesSubtitleLayout {
                                subtitleLayout(geometry: geometry)
                            } else if landscape {
                                normalLandscapeLayout(track, geometry: geometry)
                            } else {
                                normalPortraitLayout(track, geometry: geometry)
                            }
                        }
                        .allowsHitTesting(artworkDraft == nil)
                    }
                } else {
                    ContentUnavailableView("还没有播放内容", systemImage: "play.circle",
                        description: Text("前往资料库，点选作品中的一条音轨开始聆听。"))
                    VStack {
                        HStack {
                            closeButton; Spacer()
                            if !player.queue.isEmpty {
                                Button { openQueue() } label: { Image(systemName: "list.bullet").frame(width: 44, height: 44) }
                                    .accessibilityLabel("稍后再听队列")
                            }
                        }
                        Spacer()
                    }.padding(.horizontal, 14)
                }
            }
            .overlay {
                if artworkDraft != nil {
                    PlayerArtworkEditor(placement: Binding(
                        get: { artworkDraft ?? PlayerArtworkPlacement() },
                        set: { artworkDraft = $0 }), onCancel: cancelArtworkEditing, onSave: saveArtworkEditing,
                                        hasCoverImage: player.currentTrack?.coverURL != nil, characters: artworkCharacters,
                                        imageDisplaySize: style == .normal ? defaultArtworkSize : nil,
                                        imageWidthFraction: style == .subtitles && landscape ? 0.624 : (style == .subtitles ? 1.04 : 1),
                                        imageHeightFraction: style == .subtitles && !landscape ? 0.5616 : (style == .subtitles ? 1.04 : 1),
                                        imageHeightExtra: landscape && (style == .call || style == .subtitlesB) ? 48 : 0)
                }
            }
            .contentShape(Rectangle())
            .background(WindowSceneReader { windowScene = $0 }.frame(width: 0, height: 0))
            .foregroundStyle(theme.palette.primaryText)
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .sheet(item: $panel, onDismiss: openQueuedStory) { panel in
                playerPanelContent(panel)
                    .presentationCompactAdaptation(horizontal: .automatic,
                                                   vertical: style == .normal || panel == .queue || panel == .speed ? .sheet : .automatic)
                    .presentationDragIndicator(.visible)
            }
            .fullScreenCover(item: $landscapeWorkInformation) { request in
                LandscapeWorkInformationPanel(workID: request.id)
            }
            .fullScreenCover(isPresented: $showsFullScreenVideo) {
                if let video = player.videoPlayer {
                    fullScreenVideo(video)
                }
            }
            .onChange(of: verticalSizeClass) {
                cancelArtworkEditing()
            }
            .onChange(of: style, initial: true) {
                resetStyleControls()
            }
            .onChange(of: subtitleDefaults.snapshot) { previous, current in
                for option in PlayerStyle.allCases where previous[option] != current[option] {
                    subtitleVisibilityOverrides[option] = nil
                    subtitleLayoutOverrides[option] = nil
                }
            }
            .onChange(of: player.currentTrack?.workID) { cancelArtworkEditing() }
            .onChange(of: player.videoPlayer != nil) { _, hasVideo in
                cancelArtworkEditing()
                if !hasVideo { showsFullScreenVideo = false }
            }
            .task(id: artworkCharacterRequest) {
                artworkCharacterSelection = nil
                guard let request = artworkCharacterRequest else { return }
                let characters = await player.playerArtworkCharacters()
                guard !Task.isCancelled else { return }
                artworkCharacterSelection = (request.id, characters)
            }
            .task(id: player.currentTrack?.id) { await player.refreshSubtitlesIfNeeded() }
            .onDisappear { cancelArtworkEditing() }
            .alert("封面未保存", isPresented: Binding(get: { artworkSaveError != nil }, set: { if !$0 { artworkSaveError = nil } })) {
                Button("好", role: .cancel) { artworkSaveError = nil }
            } message: { Text(artworkSaveError ?? "") }
        }
    }

    @ViewBuilder private func playerPanelContent(_ panel: PlayerPanel) -> some View {
        switch panel {
        case .queue:
            queuePanel
        case .sleepTimer:
            sleepTimerPanel
        case .speed:
            playbackSpeedPanel
        case .workInformation(let workID):
            WorkInformationSheet(workID: workID)
                .presentationDetents(landscape ? [.large] : [.medium, .large])
        }
    }

    private var queuePanel: some View {
        let storyAction: ((UUID) -> Void)?
        if openStory != nil {
            storyAction = { workID in selectQueueStory(workID) }
        } else {
            storyAction = nil
        }
        return PlaybackQueueView(openStory: storyAction)
            .background(alignment: .center) {
                if landscape {
                    LandscapePlayerSheetWidth()
                }
            }
            .presentationDetents([.medium, .large])
    }

    private func toggleControls() {
        if style == .normal { normalControlsVisible.toggle() }
        else if style.usesSubtitleLayout {
            if fullScreenControlsCanHide { subtitleControlsVisible.toggle() }
        }
        else { faceTimeControlsVisible.toggle() }
    }

    private var artworkPlacementKey: String { style.rawValue + (landscape ? ".landscape" : ".portrait") }
    private var savedArtworkPlacement: PlayerArtworkPlacement {
        player.artworkPlacement(for: artworkPlacementKey, defaultSource: style == .normal ? .cover : .character)
    }

    private var artworkCharacterRequest: HomeGreetingCatalog.Snapshot? {
        guard style != .normal || artworkDraft != nil || savedArtworkPlacement.selectedSource == .character else { return nil }
        return player.artworkSourceRequest
    }

    private var artworkCharacters: [PlayerArtworkCharacter] {
        guard let artworkCharacterSelection, artworkCharacterSelection.workID == player.currentTrack?.workID else { return [] }
        return artworkCharacterSelection.characters
    }

    private var selectedArtworkCharacter: PlayerArtworkCharacter? {
        let id = (artworkDraft ?? savedArtworkPlacement).characterID
        return artworkCharacters.first { $0.id == id } ?? artworkCharacters.first
    }

    private var selectedArtworkURL: URL? {
        guard (artworkDraft ?? savedArtworkPlacement).selectedSource == .character else {
            return player.currentTrack?.coverURL
        }
        return selectedArtworkCharacter?.url ?? player.currentTrack?.coverURL
    }

    private func beginArtworkEditing() {
        guard let workID = player.currentTrack?.workID else { return }
        editingArtworkWorkID = workID
        editingArtworkKey = artworkPlacementKey
        artworkDraft = savedArtworkPlacement
        faceTimeControlsVisible = true
        playerMenuPresentation.wrappedValue = false
        guard style != .normal else { return }
        let request = player.artworkSourceRequest
        Task {
            let characters = await player.playerArtworkCharacters()
            guard player.currentTrack?.workID == workID, player.artworkSourceRequest == request, artworkDraft != nil else { return }
            artworkCharacterSelection = (workID, characters)
        }
    }

    private func cancelArtworkEditing() {
        artworkDraft = nil
        editingArtworkWorkID = nil
        editingArtworkKey = nil
    }

    private func saveArtworkEditing() {
        guard let artworkDraft, let editingArtworkWorkID, let editingArtworkKey else { return }
        do {
            try player.saveArtworkPlacement(artworkDraft, workID: editingArtworkWorkID, key: editingArtworkKey)
            cancelArtworkEditing()
        } catch { artworkSaveError = error.localizedDescription }
    }

    private var closeButton: some View {
        Button(action: closePlayer) { subtitleGlassIcon("chevron.down") }
            .accessibilityLabel("收起播放器")
    }

    private func subtitleGlassIcon(_ symbol: String, size: CGFloat = 52) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
            .frame(width: size, height: size)
            .homeGlass(radius: size / 2, showsFlowers: false)
            .foregroundStyle(theme.palette.accent)
            .frame(width: max(44, size), height: max(44, size)).contentShape(Rectangle())
    }

    private var subtitleBackgroundTint: some View {
        let palette = theme.palette
        let colors: [Color] = theme == .day
            ? [palette.bloomLeading.opacity(0.40),
               Color(.sRGB, red: 244.0 / 255, green: 210.0 / 255, blue: 226.0 / 255, opacity: 0.34),
               Color(.sRGB, red: 242.0 / 255, green: 212.0 / 255, blue: 225.0 / 255, opacity: 0.55)]
            : [palette.backgroundTop.opacity(0.70), palette.surface.opacity(0.66), palette.backgroundBottom.opacity(0.86)]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func subtitleLayout(geometry: GeometryProxy) -> some View {
        let isStyleB = style == .subtitlesB
        let isPortraitB = isStyleB && !landscape
        let isLandscapeB = isStyleB && landscape
        let usesSideColumn = landscape && !isStyleB
        let screenHeight = geometry.size.height
        let portraitArtworkBoundary = screenHeight * 0.38
        let portraitReadingHeight = max(0, screenHeight - portraitArtworkBoundary - 64)
        let readingTop: CGFloat = isStyleB
            ? (isPortraitB ? min(184, max(0, (screenHeight - 280) / 2)) : 68)
            : (landscape ? 0 : portraitArtworkBoundary + max(0, portraitReadingHeight * 0.26 - 12))
        let sideInset: CGFloat = isLandscapeB ? 128 : 16
        let showsReading = isStyleB ? showsInlineSubtitles : showSubtitles
        let usesSingleCaption = isStyleB && !usesMultilineSubtitles
        let currentFocus = screenHeight * (landscape ? 0.78 : 0.75)
        let lineHeight = UIFont.systemFont(ofSize: subtitleFontSize, weight: .medium).lineHeight
        let lastReadableCenter = screenHeight - AppLayout.browserToolHitSize - lineHeight / 2
        let landscapeCaptionDrop = (screenHeight + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom) * 0.036
        let bottomFocus = landscape ? min(currentFocus + 46 + landscapeCaptionDrop, screenHeight - 24)
            : min(currentFocus + 28, max(currentFocus, lastReadableCenter))
        let centersSingleCaption = activeSubtitleLayout == .centeredSingle
        let captionFocus = centersSingleCaption ? screenHeight / 2 : bottomFocus
        let landscapeSingleTop: CGFloat = isLandscapeB && usesSingleCaption ? 64 : 0
        let captionBottom = isLandscapeB && !centersSingleCaption ? bottomFocus + lineHeight / 2 - landscapeSingleTop : nil
        let glowScale: Float = isStyleB ? (theme == .day ? 3.1 : 1.45) : 1
        let inactiveOpacityScale = 0.9 * 0.95 * (landscape ? 0.95 : 1)
        return ZStack {
            ZStack {
                if usesSingleCaption {
                    SubtitleCaption(isVisible: showsReading, verticallyCentered: true,
                                    horizontalInsetCharacters: 1, textAlignment: .center,
                                    focusY: captionFocus - landscapeSingleTop,
                                    extraHorizontalInset: sideInset, onToggleControls: toggleControls,
                                    locatorBottomInset: landscape ? 16 : 64, reservesControls: true,
                                    usesSoftSubtitleGlow: true, scaledFontSize: subtitleFontSize,
                                    subtitleGlowScale: glowScale,
                                    reservedBottom: landscape ? 16 : nil,
                                    singleTopInset: isLandscapeB ? 4 : 68,
                                    singleCaptionBottomY: captionBottom)
                        .modifier(CoverSpeedHold())
                        .id(centersSingleCaption)
                        .transition(.opacity)
                } else {
                    FullScreenSubtitles(locatorTrailingInset: usesSideColumn ? max(0, geometry.safeAreaInsets.trailing - 8) : 0,
                                        onToggleControls: toggleControls,
                                        centersReadingPosition: isStyleB,
                                        captionAlignment: isStyleB ? (landscape ? .center : .left) : nil,
                                        threeSegments: isLandscapeB,
                                        fontSizeOverride: subtitleFontSize,
                                        focusY: isPortraitStyleA ? 12 : nil,
                                        topAlignedFocus: isPortraitStyleA,
                                        usesSoftSubtitleGlow: true,
                                        inactiveTextOpacityScale: inactiveOpacityScale,
                                        keepsReadingMaskWhileBrowsing: !isStyleB,
                                        subtitleGlowScale: glowScale)
                        .transition(.opacity)
                }
            }
                .animation(reduceMotion ? nil : .easeInOut(duration: SubtitleReadingList.transitionDuration), value: activeSubtitleLayout)
                .opacity(showsReading ? 1 : 0).allowsHitTesting(showsReading)
                .padding(.top, usesSingleCaption ? landscapeSingleTop : readingTop)
                .padding(.bottom, isStyleB ? (usesSingleCaption ? 0 : readingTop) : (landscape ? 0 : 64))
                .padding(.leading, usesSingleCaption ? 0 : (usesSideColumn ? geometry.size.width * 0.57 : sideInset))
                // 横屏只把阅读区延伸至右侧安全区，文字仍离物理屏幕边缘16点。
                .padding(.trailing, usesSingleCaption ? 0 : (usesSideColumn ? 8 - geometry.safeAreaInsets.trailing : sideInset))
                .zIndex(isLandscapeB ? 1 : 0)
            if isLandscapeB && showsReading && !usesSingleCaption {
                HStack(spacing: 0) {
                    subtitleToggleZone(width: sideInset, height: geometry.size.height)
                    Spacer(minLength: 0)
                    subtitleToggleZone(width: sideInset, height: geometry.size.height)
                }
            }
            // 图片点击层位于字幕上方、控制下方，避免透明字幕容器挡住单击。
            if !usesSingleCaption || !showsReading {
                Button(action: toggleControls) {
                    Color.clear.contentShape(Rectangle())
                        .frame(width: usesSideColumn ? geometry.size.width * 0.57 : geometry.size.width,
                               height: usesSideColumn || !showsReading ? screenHeight : readingTop)
                }.buttonStyle(.plain)
                    .modifier(CoverSpeedHold())
                    .accessibilityLabel(subtitleControlsVisible ? "隐藏标题和播放栏" : "显示标题和播放栏")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if isPortraitB && showsReading && !usesSingleCaption {
                subtitleToggleZone(width: geometry.size.width, height: readingTop)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            if isLandscapeB, let track = player.currentTrack {
                landscapeSubtitleToolbar(workID: track.workID)
                .frame(maxHeight: .infinity, alignment: .top)
                .opacity(subtitleControlsVisible && artworkDraft == nil ? 1 : 0)
                .allowsHitTesting(subtitleControlsVisible && artworkDraft == nil)
            } else {
                VStack {
                    Group {
                        if let track = player.currentTrack { subtitleTopBar(workID: track.workID) }
                    }
                    .opacity(subtitleControlsVisible && artworkDraft == nil ? 1 : 0)
                    .allowsHitTesting(subtitleControlsVisible && artworkDraft == nil)
                    Spacer(minLength: 0)
                    subtitlePlaybackRow()
                        .opacity(artworkDraft == nil && subtitleControlsVisible ? 1 : 0)
                        .allowsHitTesting(subtitleControlsVisible)
                }
                .frame(width: landscape ? geometry.size.width * 0.50 - 16 : max(0, geometry.size.width - 32))
                .frame(maxWidth: .infinity, alignment: usesSideColumn ? .leading : .center)
                .padding(.leading, usesSideColumn ? 16 : 0)
                .padding(.top, 8)
            }

        }
    }

    private func subtitleToggleZone(width: CGFloat, height: CGFloat) -> some View {
        Button(action: toggleControls) {
            Color.clear.frame(width: width, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }

    private func landscapeSubtitleToolbar(workID: UUID) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                closeButton
                workInformationButton(workID: workID, usesSubtitleGlass: true)
            }
            subtitlePlaybackRow().frame(maxWidth: 480)
            HStack(spacing: 4) {
                appearanceButton(usesSubtitleGlass: true)
                moreMenu()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private func subtitlePlaybackRow() -> some View {
        let usesFullScreenControls = style.usesSubtitleLayout || style == .call
        return HStack(spacing: 0) {
            PlayerRotationButton(windowScene: windowScene).frame(maxWidth: .infinity)
            if usesFullScreenControls {
                SleepTimerMenu(usesPopover: true, popoverArrowEdge: landscape && style != .subtitles ? .top : .bottom)
                    .frame(maxWidth: .infinity)
            }
            subtitleControl("backward.end.fill", label: "上一轨", disabled: !player.canPlayPrevious) { player.playPrevious() }
            if !usesFullScreenControls {
                subtitleControl("gobackward.\(backwardSeconds)", label: "后退 \(backwardSeconds) 秒") {
                    player.seek(to: player.currentTime - Double(backwardSeconds))
                }
            }
            Button { player.togglePlayback() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18)).frame(width: 36, height: 36)
                    .foregroundStyle(theme.palette.surface).background(theme.palette.accent, in: Circle())
                    .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
            }.accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            if !usesFullScreenControls {
                subtitleControl("goforward.\(forwardSeconds)", label: "快进 \(forwardSeconds) 秒") {
                    player.seek(to: player.currentTime + Double(forwardSeconds))
                }
            }
            subtitleControl("forward.end.fill", label: "下一轨", disabled: !player.canPlayNext) { player.playNext() }
            if style == .subtitlesB {
                let mode = inlineSubtitleMode
                subtitleControl(subtitleModeSymbol(mode), label: "切换字幕") { advanceSubtitleMode(from: mode) }
                    .accessibilityValue(floatingSubtitlesEnabled ? "悬浮字幕" : style.subtitleTitle(for: mode))
            } else if usesFullScreenControls {
                subtitleControl(showSubtitles ? "captions.bubble" : "eye.slash",
                                label: showSubtitles ? "关闭字幕" : "开启字幕") { showSubtitles.toggle() }
            }
            queueButton().frame(maxWidth: .infinity)
        }.font(.system(size: 17)).foregroundStyle(theme.palette.accent).buttonStyle(.plain)
            .padding(.horizontal, 4).padding(.vertical, 4)
            .homeGlass(radius: 26, showsFlowers: false)
    }

    private func subtitleControl(_ icon: String, label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).disabled(disabled)
    }

    private func appearanceButton(toolHitWidth: CGFloat? = nil, usesSubtitleGlass: Bool = false) -> some View {
        Button { appearance = theme == .day ? .night : .day } label: {
            let symbol = theme == .day ? "moon.stars" : "sun.max"
            if usesSubtitleGlass { subtitleGlassIcon(symbol) }
            else { RosterToolIcon(symbol: symbol, active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme == .day ? "切换夜间" : "切换日间")
    }

    private func moreMenu(size: CGFloat = 52, toolHitWidth: CGFloat? = nil) -> some View {
        Button {
            showingSubtitleSizes = false
            playerMenuPresentation.wrappedValue.toggle()
        } label: {
            if style == .normal {
                RosterToolIcon(symbol: "ellipsis", active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth)
            } else {
                subtitleGlassIcon("ellipsis", size: size)
            }
        }.accessibilityLabel("播放器设置").accessibilityValue(style.title)
            .popover(isPresented: playerMenuPresentation, arrowEdge: .top) {
                CompactOptionPopover(rowCount: showingSubtitleSizes ? PlaybackDefaultPreferences.subtitleFontSizeOptions.count + 1
                                        : (player.videoPlayer == nil ? PlayerStyle.allCases.count + 5 : 4),
                                     dividerCount: showingSubtitleSizes || player.videoPlayer != nil ? 0 : 1, width: 192) {
                    if showingSubtitleSizes {
                        CompactOptionRow(title: "返回", symbol: "chevron.left") { showingSubtitleSizes = false }
                        ForEach(PlaybackDefaultPreferences.subtitleFontSizeOptions, id: \.self) { size in
                            CompactOptionRow(title: size == 0 ? "默认字号" : "\(size) pt",
                                             selected: size == PlaybackDefaultPreferences.normalizedSubtitleFontSize(savedSubtitleFontSize)) {
                                savedSubtitleFontSize = size
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                    } else {
                        if player.videoPlayer == nil {
                            playerStyleOptions
                            CompactOptionDivider()
                            artworkEditingOption
                        }
                        visibilityOption
                        floatingSubtitleOption
                        CompactOptionRow(title: "倍速设置", symbol: "speedometer") {
                            opensSpeedPanelAfterMenu = true
                            playerMenuPresentation.wrappedValue = false
                        }
                        CompactOptionRow(title: "字幕字号", symbol: "textformat.size") { showingSubtitleSizes = true }
                    }
                }
                .preferredColorScheme(theme.colorScheme)
                .onDisappear {
                    if opensSpeedPanelAfterMenu {
                        opensSpeedPanelAfterMenu = false
                        Task { @MainActor in
                            guard panel == nil else { return }
                            withAnimation { panel = .speed }
                        }
                    }
                    if let pending = pendingFloatingSubtitles {
                        pendingFloatingSubtitles = nil
                        if pending != floatingSubtitlesEnabled { showFloatingSubtitles() }
                    }
                }
            }
    }

    private var playerStyleOptions: some View {
        ForEach(PlayerStyle.allCases) { option in
            CompactOptionRow(title: option.title, symbol: option.icon, selected: style == option) {
                withTransaction(playerPopupTransaction) {
                    player.selectPlayerStyle(option)
                    showingPlayerMenu = false
                }
            }
        }
    }

    private func resetStyleControls() {
        cancelArtworkEditing()
        faceTimeControlsVisible = true
        normalControlsVisible = true
        subtitleControlsVisible = true
    }

    private var showsInlineSubtitles: Bool { showSubtitles && !floatingSubtitlesEnabled }

    @ViewBuilder private var visibilityOption: some View {
        if style == .call {
            CompactOptionRow(title: landscape ? "通话键可隐藏" : "题头可隐藏", symbol: "eye.slash",
                             selected: landscape ? faceTimeButtonsFollowControls : faceTimeHeaderFollowsControls) {
                if landscape { faceTimeButtonsFollowControls.toggle() }
                else { faceTimeHeaderFollowsControls.toggle() }
                playerMenuPresentation.wrappedValue = false
            }
        } else if style == .normal {
            CompactOptionRow(title: "标题可隐藏", symbol: "eye.slash", selected: defaultTitleFollowsControls) {
                defaultTitleFollowsControls.toggle()
                playerMenuPresentation.wrappedValue = false
            }
        } else {
            CompactOptionRow(title: "工具栏可隐藏", symbol: "eye.slash", selected: fullScreenControlsCanHide) {
                fullScreenControlsCanHide.toggle()
                if !fullScreenControlsCanHide { subtitleControlsVisible = true }
                playerMenuPresentation.wrappedValue = false
            }
        }
    }

    private var artworkEditingOption: some View {
        CompactOptionRow(title: "调整封面", symbol: "crop.rotate", action: beginArtworkEditing)
            .disabled(selectedArtworkURL == nil)
    }

    private var floatingSubtitleOption: some View {
        CompactOptionRow(title: "悬浮字幕", symbol: "pip", selected: floatingSubtitlesEnabled) {
            pendingFloatingSubtitles = !floatingSubtitlesEnabled
            playerMenuPresentation.wrappedValue = false
        }
    }

    private func openQueue() {
        panel = .queue
    }

    private func selectQueueStory(_ workID: UUID) {
        pendingQueueStoryID = workID
        panel = nil
    }

    private func openQueuedStory() {
        guard let workID = pendingQueueStoryID else { return }
        pendingQueueStoryID = nil
        openStory?(workID)
    }

    private func queueButton(toolHitWidth: CGFloat? = nil) -> some View {
        Button { openQueue() } label: {
            if style == .normal && landscape {
                RosterToolIcon(symbol: "list.bullet", active: true, subdued: true,
                               enlarged: toolHitWidth != nil, hitWidth: toolHitWidth)
            } else {
                Image(systemName: "list.bullet").frame(width: 44, height: 44).contentShape(Rectangle())
            }
        }.accessibilityLabel("当前队列").disabled(player.queue.isEmpty)
    }

    private func subtitleTopBar(workID: UUID) -> some View {
        HStack(spacing: 4) {
            closeButton
            workInformationButton(workID: workID, usesSubtitleGlass: true)
            Spacer(minLength: 0)
            if player.isSpeakerMuted && !landscape {
                Image(systemName: "speaker.slash.fill").foregroundStyle(theme.palette.accent)
                    .accessibilityLabel("设备扬声器已静音")
            }
            appearanceButton(usesSubtitleGlass: true)
            moreMenu()
        }
        .buttonStyle(.plain)
    }

    private func portraitTopBar(workID: UUID) -> some View {
        HStack(spacing: 4) {
            Button(action: closePlayer) {
                RosterToolIcon(symbol: "chevron.down", active: true, subdued: true, enlarged: true)
            }.accessibilityLabel("收起播放器")
            workInformationButton(workID: workID)
            Spacer(minLength: 0)
            if player.isSpeakerMuted {
                RosterToolIcon(symbol: "speaker.slash", active: true, subdued: true, enlarged: true)
                    .accessibilityLabel("设备扬声器已静音")
            }
            appearanceButton()
            moreMenu()
        }.buttonStyle(.plain)
    }

    private func workInformationButton(workID: UUID, toolHitWidth: CGFloat? = nil, usesSubtitleGlass: Bool = false) -> some View {
        Button {
            if landscape { landscapeWorkInformation = LandscapeWorkInformation(id: workID) }
            else { panel = .workInformation(workID) }
        } label: {
            if usesSubtitleGlass { subtitleGlassIcon("book") }
            else { RosterToolIcon(symbol: "book", active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth) }
        }
        .accessibilityLabel("打开正在播放的作品资料")
    }

    private func defaultTitle(_ track: PlayingTrack) -> some View {
        VStack(alignment: .leading, spacing: landscape ? 1 : 4) {
            Text(track.title).font(.system(size: defaultTrackTitleFontSize, weight: .bold)).foregroundStyle(theme.palette.accent)
            if let workTitle = defaultPlayerWorkTitle(track) {
                PlayerWorkTitle(text: workTitle, color: theme.palette.secondaryText,
                                pointSize: 15, weight: .regular, scrollSpeed: 20, scrollPause: 10)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: landscape ? .infinity : nil, alignment: .leading)
        .opacity(showsDefaultTitle ? 1 : 0).accessibilityHidden(!showsDefaultTitle)
    }

    private func defaultPlayerWorkTitle(_ track: PlayingTrack) -> String? {
        if hideWorkNames { return player.isBuffering ? "缓冲中" : nil }
        return track.workTitle + (player.isBuffering ? " · 缓冲中" : "")
    }

    private func normalPortraitLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        let artworkHeight = max(0, geometry.size.height - 388)
        let artworkWidth = min(max(0, geometry.size.width - 48), 396, artworkHeight * 4 / 3)
        return VStack(spacing: 8) {
            portraitTopBar(workID: track.workID)
                .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            VStack(alignment: .leading, spacing: 8) {
                defaultTitle(track)
                defaultArtwork(width: artworkWidth)
            }
            .frame(width: artworkWidth)
            .padding(.top, 8)
            // 字幕只在预留区内排版，切换模式不重新分配封面的位置和尺寸。
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { defaultSubtitleRegion.opacity(artworkDraft == nil ? 1 : 0) }
            tools.opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            PlaybackControls(thinProgress: true)
                .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func normalLandscapeLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        let columnWidth = max(0, (geometry.size.width - 48) / 2)
        let contentHeight = max(0, geometry.size.height - 16)
        let rowHeight = AppLayout.browserToolHitSize
        let rowSpacing: CGFloat = 8
        let contentInset: CGFloat = 16
        let minimumToolbarWidth = 6 * AppLayout.browserToolDiameter
        let availableWidth = min(columnWidth, max(columnWidth - 2 * contentInset, minimumToolbarWidth))
        let coverHeight = max(0, contentHeight - 2 * (rowHeight + rowSpacing))
        let coverWidth = min(availableWidth, coverHeight * 4 / 3)
        let toolbarWidth = max(coverWidth, min(availableWidth, minimumToolbarWidth))
        let topBarWidth = max(coverWidth, min(columnWidth, 5 * rowHeight + 16))
        return HStack(spacing: 16) {
            VStack(spacing: rowSpacing) {
                landscapeTopBar(workID: track.workID, width: topBarWidth)
                    .padding(.leading, -AppLayout.browserToolInset)
                    .frame(width: topBarWidth, height: rowHeight, alignment: .leading)
                    .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
                defaultArtwork(width: coverWidth)
                    .frame(height: coverHeight)
                PlaybackControls(progressOnly: true, compactProgress: true)
                    .frame(width: coverWidth, height: rowHeight)
                    .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            }
                .frame(width: columnWidth, height: contentHeight, alignment: .top)
            VStack(spacing: rowSpacing) {
                defaultTitle(track)
                    .frame(width: toolbarWidth, height: rowHeight, alignment: .leading)
                defaultSubtitleRegion.opacity(artworkDraft == nil ? 1 : 0)
                landscapePlaybackControls(width: toolbarWidth)
                    .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            }
            .frame(width: columnWidth, height: contentHeight)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var defaultSubtitleRegion: some View {
        let multiline = showsInlineSubtitles && usesMultilineSubtitles
        let topInset: CGFloat = landscape ? 0 : 4
        return ZStack(alignment: .top) {
            if multiline {
                FullScreenSubtitles(onToggleControls: toggleControls, inline: true,
                                    inlineFocusY: landscape ? nil : 12,
                                    fontSizeOverride: subtitleFontSize,
                                    topAlignedFocus: !landscape,
                                    usesDefaultPlayerStyling: true)
                    .padding(.top, topInset)
                    .transition(.opacity)
                    .zIndex(1)
            } else {
                SubtitleCaption(isVisible: showsInlineSubtitles, verticallyCentered: landscape,
                                locatorBelowCaption: true,
                                usesDefaultPlayerStyling: true,
                                scaledFontSize: subtitleFontSize)
                    .contentShape(Rectangle()).onTapGesture(perform: toggleControls)
                    .padding(.top, topInset)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .easeInOut(duration: SubtitleReadingList.transitionDuration), value: multiline)
    }

    private func landscapeTopBar(workID: UUID, width: CGFloat) -> some View {
        let hitWidth = min(AppLayout.browserToolHitSize, max(0, (width - 16) / 5))
        return HStack(spacing: 4) {
            Button(action: closePlayer) {
                RosterToolIcon(symbol: "chevron.down", active: true, subdued: true, enlarged: true, hitWidth: hitWidth)
            }
            .accessibilityLabel("收起播放器")
            moreMenu(toolHitWidth: hitWidth)
            PlayerRotationButton(windowScene: windowScene, outlined: true, toolHitWidth: hitWidth)
            appearanceButton(toolHitWidth: hitWidth)
            workInformationButton(workID: workID, toolHitWidth: hitWidth)
        }
        .foregroundStyle(theme.palette.accent)
        .buttonStyle(.plain)
    }

    private func landscapePlaybackControls(width: CGFloat) -> some View {
        let spacing = min(8, max(0, (width - 6 * AppLayout.interactionHeight) / 5))
        let hitWidth = (width - 5 * spacing) / 6
        return HStack(spacing: spacing) {
            Button { player.togglePlayback() } label: {
                RosterToolIcon(symbol: player.isPlaying ? "pause.fill" : "play.fill",
                               active: true, subdued: true, enlarged: true, hitWidth: hitWidth,
                               filled: true)
            }.accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            Button { player.playPrevious() } label: {
                RosterToolIcon(symbol: "backward.end.fill", active: true, subdued: true,
                               enlarged: true, hitWidth: hitWidth)
            }.accessibilityLabel("上一轨").disabled(!player.canPlayPrevious)
            Button { player.playNext() } label: {
                RosterToolIcon(symbol: "forward.end.fill", active: true, subdued: true,
                               enlarged: true, hitWidth: hitWidth)
            }.accessibilityLabel("下一轨").disabled(!player.canPlayNext)
            PlayerSleepTimerButton(toolHitWidth: hitWidth) { panel = .sleepTimer }
            defaultSubtitleButton(toolHitWidth: hitWidth)
            queueButton(toolHitWidth: hitWidth)
        }
        .buttonStyle(.plain)
        .frame(width: width)
        .frame(height: AppLayout.browserToolHitSize)
    }

    @ViewBuilder private func defaultArtwork(width: CGFloat) -> some View {
        if let video = player.videoPlayer {
            ZStack(alignment: .bottomTrailing) {
                if !showsFullScreenVideo {
                    VideoSurface(player: video)
                        .allowsHitTesting(false)
                }
                Color.clear.contentShape(Rectangle())
                    .modifier(CoverSpeedHold(onTap: toggleControls))
                Button {
                    showsVideoControls = true
                    showsFullScreenVideo = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.65), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel("全屏播放视频")
                .padding(6)
            }
            .frame(width: width, height: width * 3 / 4)
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        } else {
            defaultCoverArtwork(width: width)
        }
    }

    private func fullScreenVideo(_ video: AVPlayer) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(player: video).ignoresSafeArea().allowsHitTesting(false)
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showsVideoControls.toggle() }
            } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .ignoresSafeArea()
            .accessibilityLabel(showsVideoControls ? "隐藏视频控制" : "显示视频控制")
            VStack {
                HStack {
                    Spacer()
                    Button {
                        showsFullScreenVideo = false
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .accessibilityLabel("退出视频全屏")
                }
                Spacer()
                VStack(spacing: 6) {
                    if showsInlineSubtitles, !player.subtitles.cues.isEmpty {
                        defaultSubtitleRegion.frame(height: usesMultilineSubtitles ? 100 : 54)
                    }
                    PlaybackControls(compact: true)
                }
                .padding(12)
                .frame(maxWidth: 450)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
                .environment(\.appTheme, .night)
            }
            .padding(12)
            .opacity(showsVideoControls ? 1 : 0)
            .allowsHitTesting(showsVideoControls)
            .accessibilityHidden(!showsVideoControls)
        }
    }

    private func defaultCoverArtwork(width: CGFloat) -> some View {
        let placement = artworkDraft ?? savedArtworkPlacement
        let original = PlayerArtworkPlacement(source: placement.selectedSource, characterID: placement.characterID)
        return LocalArtwork(url: selectedArtworkURL, placement: placement == original ? nil : placement,
                            hidesPlaceholderWhileLoading: true)
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .mask(LinearGradient(stops: [.init(color: .white, location: 0),
                .init(color: .white, location: 0.75), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom))
            .contentShape(Rectangle())
            .modifier(CoverSpeedHold(onTap: toggleControls))
            .accessibilityLabel(controlsVisible ? "作品封面，隐藏播放控制" : "作品封面，显示播放控制")
            .accessibilityHint("长按临时二倍速")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggleControls() }
            .frame(width: width, height: width * 3 / 4)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { defaultArtworkSize = $0 }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            PlayerRotationButton(windowScene: windowScene)
            Spacer(minLength: 0)
            PlayerSleepTimerButton { panel = .sleepTimer }
            Spacer(minLength: 0)
            defaultSubtitleButton()
            Spacer(minLength: 0)
            queueButton()
        }
        .foregroundStyle(theme.palette.accent)
        .buttonStyle(.plain)
    }

    private func defaultSubtitleButton(toolHitWidth: CGFloat? = nil) -> some View {
        let mode = inlineSubtitleMode
        let symbol = subtitleModeSymbol(mode)
        return Button {
            advanceSubtitleMode(from: mode)
        } label: {
            if let toolHitWidth {
                RosterToolIcon(symbol: symbol, active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
        }
        .accessibilityLabel("切换字幕")
        .accessibilityValue(floatingSubtitlesEnabled ? "悬浮字幕" : mode.title)
    }

    private var inlineSubtitleMode: PlaybackSubtitlePreference {
        showsInlineSubtitles ? activeSubtitleLayout : .off
    }

    private func subtitleModeSymbol(_ mode: PlaybackSubtitlePreference) -> String {
        if floatingSubtitlesEnabled { return "pip" }
        switch mode {
        case .single: return "captions.bubble"
        case .centeredSingle: return "text.aligncenter"
        case .multiple: return "text.alignleft"
        default: return "eye.slash"
        }
    }

    private func advanceSubtitleMode(from mode: PlaybackSubtitlePreference) {
        let options = style.subtitleOptions
        guard let index = options.firstIndex(of: mode) else { return }
        let next = options[(index + 1) % options.count]
        showSubtitles = next != .off
        if next != .off { subtitleLayoutOverrides[style] = next }
        if floatingSubtitlesEnabled { showFloatingSubtitles() }
    }

    private var playbackSpeedPanel: some View {
        PlayerOptionsSheet(title: "播放速度") {
            HStack(spacing: 8) {
                ForEach(PlaybackStore.supportedRates, id: \.self) { rate in
                    PlayerOptionTile(title: "\(rate.formatted())×", selected: rate == player.playbackRate) {
                        player.setPlaybackRate(rate)
                        panel = nil
                    }
                }
            }
        }
    }

    private var sleepTimerPanel: some View {
        let hasTimer = player.sleepTimerRemaining != nil || player.stopsAtTrackEnd
        return PlayerOptionsSheet(title: "睡眠倒计时", additionalRows: hasTimer ? 1 : 0, showsStatus: hasTimer) {
            HStack(spacing: 8) {
                ForEach(PlaybackStore.sleepTimerMinutes, id: \.self) { minutes in
                    PlayerOptionTile(title: "\(minutes)", detail: "分钟") {
                        player.setSleepTimer(seconds: Double(minutes * 60))
                        panel = nil
                    }
                }
                PlayerOptionTile(title: "曲末", detail: "停止", selected: player.stopsAtTrackEnd) {
                    player.stopAfterCurrentTrack()
                    panel = nil
                }
            }
            if hasTimer {
                CompactOptionRow(title: "取消定时停止", symbol: "xmark.circle") {
                    player.cancelSleepTimer()
                    panel = nil
                }
                Text(SleepTimerIndicator.status(for: player))
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
            }
        }
    }

    private func callLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        ZStack {
            if landscape {
                faceTimeLandscapeLayout(workID: track.workID, geometry: geometry)
            } else {
                faceTimePortraitLayout(track, geometry: geometry)
            }
        }
    }

    private func faceTimeLandscapeLayout(workID: UUID, geometry: GeometryProxy) -> some View {
        let panelWidth = min(geometry.size.width - 32, geometry.size.width * 0.86)
        let captionWidth = max(180, panelWidth - 144)
        let showCallButtons = artworkDraft == nil && (faceTimeControlsVisible || !faceTimeButtonsFollowControls)
        return ZStack {
            Button { faceTimeControlsVisible.toggle() } label: {
                Color.clear.contentShape(Rectangle())
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }.buttonStyle(.plain).modifier(CoverSpeedHold())
                .accessibilityLabel(faceTimeControlsVisible ? "隐藏播放栏" : "显示播放栏")
            VStack(spacing: 0) {
                landscapeSubtitleToolbar(workID: workID)
                .opacity(faceTimeControlsVisible && artworkDraft == nil ? 1 : 0)
                .allowsHitTesting(faceTimeControlsVisible && artworkDraft == nil)
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: 12) {
                    PlayerRotationButton(windowScene: windowScene, circular: true)
                        .opacity(showCallButtons ? 1 : 0)
                        .allowsHitTesting(showCallButtons)
                    if showSubtitles {
                        faceTimeCaption(height: max(74, faceTimeSubtitleLineHeight * 2 + 24))
                            .frame(maxWidth: captionWidth)
                    } else { Spacer(minLength: 0).frame(maxWidth: captionWidth) }
                    faceTimeCallButton(ending: false)
                        .opacity(showCallButtons ? 1 : 0)
                        .allowsHitTesting(showCallButtons)
                }
                .padding(.bottom, 4)
                .opacity(artworkDraft == nil ? 1 : 0)
            }.frame(width: panelWidth)
                .frame(maxWidth: .infinity)
                .padding(.top, 8).padding(.bottom, 8)
        }
    }

    private func faceTimeCallButton(ending: Bool) -> some View {
        Button {
            if ending {
                closePlayer()
            } else { player.togglePlayback() }
        } label: {
            Image(systemName: ending ? "phone.down.fill" : "phone.fill")
                .font(.system(size: 25, weight: .medium)).foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(ending ? Color.red : Color.green, in: Circle())

        }.buttonStyle(.plain)
            .accessibilityLabel(ending ? "拒接，退出播放器" : (player.isPlaying ? "接通，暂停" : "接通，播放"))
    }

    private var faceTimeName: String? {
        if (artworkDraft ?? savedArtworkPlacement).selectedSource == .character,
           let character = selectedArtworkCharacter { return character.name }
        guard let id = player.currentTrack?.id,
              let work = player.queue.first(where: { $0.id == id })?.track.work else { return nil }
        return artworkCharacters.first?.name ?? (hideWorkNames ? nil : work.displayTitle)
    }

    private func faceTimePortraitLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        let circleSize = min(52, max(36, (geometry.size.width - 32) / 5 - 8))
        let showHeader = artworkDraft == nil && (faceTimeControlsVisible || !faceTimeHeaderFollowsControls)
        return ZStack {
            // 全画面的空白／封面由同一个点击层接收；真实按钮在上层优先操作。
            Button { faceTimeControlsVisible.toggle() } label: {
                Color.clear.contentShape(Rectangle())
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }.buttonStyle(.plain).modifier(CoverSpeedHold())
                .accessibilityLabel(faceTimeControlsVisible ? "隐藏进度和播放栏" : "显示进度和播放栏")
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Group {
                        if let initials = faceTimeName {
                            Text(String(initials.prefix(2))).font(.system(size: 22, weight: .semibold))
                        } else {
                            Image(systemName: "heart.fill").font(.system(size: 22))
                        }
                    }.foregroundStyle(theme.palette.surface)
                        .frame(width: circleSize, height: circleSize)
                        .background(theme.palette.accent, in: Circle()).allowsHitTesting(false)
                    Button { panel = .workInformation(track.workID) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(faceTimeName ?? "心动").workNamePrivacy(applies: faceTimeName == nil).font(.title3.weight(.semibold))
                            Label("FaceTime 视频", systemImage: "video.fill").font(.subheadline)
                        }
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开作品资料")
                    Spacer(minLength: 4)
                    moreMenu(size: 32)
                }
                .frame(height: 52).padding(.bottom, 4)
                .opacity(showHeader ? 1 : 0).allowsHitTesting(showHeader)
                HStack(alignment: .top, spacing: 0) {
                    faceTimeDecoration(player.isSpeakerMuted ? "speaker.slash.fill" : "speaker.wave.3.fill",
                                       title: "扬声器", size: circleSize, highlighted: protectsDeviceSpeaker)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("设备扬声器静音保护")
                        .accessibilityValue(player.isSpeakerMuted ? "扬声器已静音" : (protectsDeviceSpeaker ? "已开启" : "已关闭"))
                        .allowsHitTesting(false)
                    Spacer(minLength: 0)
                    faceTimeDecoration("video.fill", title: "相机", size: circleSize)
                        .accessibilityHidden(true).allowsHitTesting(false)
                    Spacer(minLength: 0)
                    Button { appearance = theme == .day ? .night : .day } label: {
                        faceTimeDecoration(theme == .night ? "mic.slash.fill" : "mic.fill",
                                           title: theme == .night ? "静音" : "麦克风",
                                           size: circleSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme == .day ? "切换夜间" : "切换日间")
                    Spacer(minLength: 0)
                    faceTimeDecoration("rectangle.inset.filled.and.person.filled", title: "共享", size: circleSize)
                        .accessibilityHidden(true).allowsHitTesting(false)
                    Spacer(minLength: 0)
                    VStack(spacing: 6) {
                        Button {
                            closePlayer()
                        } label: {
                            Image(systemName: "xmark").font(.system(size: circleSize * 0.42, weight: .medium))
                                .foregroundStyle(.white).frame(width: circleSize, height: circleSize)
                                .background(Color.red, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel("结束，退出播放器")
                        Text("结束").font(.caption).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                    }.frame(width: circleSize)
                }
                .opacity(showHeader ? 1 : 0).allowsHitTesting(showHeader)
                Spacer(minLength: 12)
                if showSubtitles {
                    faceTimeCaption(height: max(min(120, max(98, geometry.size.height * 0.15)), faceTimeSubtitleLineHeight * 3 + 20))
                        .padding(.bottom, 72)
                        .opacity(artworkDraft == nil ? 1 : 0)
                }
                subtitlePlaybackRow()
                .opacity(faceTimeControlsVisible && artworkDraft == nil ? 1 : 0)
                .allowsHitTesting(faceTimeControlsVisible && artworkDraft == nil)
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 0)
        }
    }

    private var faceTimeSubtitleLineHeight: CGFloat {
        ceil(UIFont.systemFont(ofSize: subtitleFontSize, weight: .medium).lineHeight)
    }

    private func faceTimeCaption(height: CGFloat) -> some View {
        SubtitleCaption(isVisible: true, verticallyCentered: true,
                        extraHorizontalInset: 24, onToggleControls: toggleControls,
                        usesSoftSubtitleGlow: true, scaledFontSize: subtitleFontSize,
                        singleCaptionPadding: 10)
            .frame(height: height)
            .padding(.vertical, 4)
            .background { Color.clear.homeGlass(radius: 24, showsFlowers: false).opacity(0.78) }
    }

    private func faceTimeDecoration(_ icon: String, title: String, size: CGFloat, highlighted: Bool = false) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: size * 0.40))
                .foregroundStyle(highlighted ? Color.black : theme.palette.accent)
                .frame(width: size, height: size)
                .background { if highlighted { Circle().fill(.white) } }
                .background { if !highlighted { Color.clear.homeGlass(radius: size / 2, showsFlowers: false) } }
            Text(title).font(.caption).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
        }.frame(width: size)
    }

}

private struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        view.playerLayer.player = nil
    }

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

private struct PlayerOptionTile: View {
    let title: String
    var detail: String? = nil
    var selected = false
    let action: () -> Void
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var tileHeight = 80.0

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(title).font(.system(.body, design: .rounded).weight(.bold)).monospacedDigit()
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
            }
            .foregroundStyle(selected ? theme.palette.accent : theme.palette.primaryText)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .frame(height: tileHeight)
            .background { HomeSettingsCardSurface(radius: 8).allowsHitTesting(false) }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(theme.palette.accent.opacity(0.55), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(detail.map { "\(title) \($0)" } ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 横屏书本从全宽呈现层垂直进入，内容始终贴住底边。
private struct LandscapeWorkInformationPanel: View {
    let workID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                Button { dismiss() } label: {
                    Color.clear.frame(height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭作品资料")
                VStack(spacing: 0) {
                    ZStack(alignment: .trailing) {
                        Text("作品资料").font(.headline)
                            .frame(maxWidth: .infinity)
                            .accessibilityAddTraits(.isHeader)
                        Button("完成") { dismiss() }
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .buttonStyle(.plain)
                            .foregroundStyle(theme.palette.accent)
                    }
                    .padding(.horizontal, 12)
                    WorkInformationSheet(workID: workID, showsNavigationHeader: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.bottom, geometry.safeAreaInsets.bottom)
                .background { AppAtmosphere() }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24))
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .background { Color.black.opacity(0.22).ignoresSafeArea() }
        .presentationBackground(.clear)
    }
}

/// 横屏队列沿用系统底部弹窗，宽度跟随容器安全区。
private struct LandscapePlayerSheetWidth: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.applySheetWidth() }

    final class Controller: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            applySheetWidth()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applySheetWidth()
        }

        func applySheetWidth() {
            var ancestor = parent
            while let controller = ancestor {
                if let sheet = controller.presentationController as? UISheetPresentationController {
                    sheet.prefersEdgeAttachedInCompactHeight = true
                    sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = false
                    return
                }
                ancestor = controller.parent
            }
        }
    }
}

private struct PlayerOptionsSheet<Content: View>: View {
    let title: String
    var additionalRows = 0
    var showsStatus = false
    @ViewBuilder let content: () -> Content
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var presetAreaHeight = 84.0
    @ScaledMetric(relativeTo: .title3) private var titleHeight = 28.0
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = 44.0
    @ScaledMetric(relativeTo: .caption) private var statusHeight = 20.0

    private var sheetHeight: CGFloat {
        56 + titleHeight + presetAreaHeight + CGFloat(additionalRows) * (rowHeight + 8)
            + (showsStatus ? statusHeight + 8 : 0)
    }

    var body: some View {
        VStack(spacing: 24) {
            Text(title).font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 8, content: content)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { HomeAtmosphere() }
        .font(.subheadline)
        .foregroundStyle(theme.palette.primaryText)
        .buttonStyle(.plain)
        .presentationDetents([.height(sheetHeight)])
    }
}

/// 背景单独读取完整屏幕的尺寸，前景控制仍遵守安全区域。
private struct PlayerCoverBackground: View {
    let url: URL?
    var verticalOffset: CGFloat = 0
    var landscapeShift: CGFloat = 0
    var placement: PlayerArtworkPlacement? = nil

    var body: some View {
        GeometryReader { geometry in
            LocalArtwork(url: url, placement: placement == PlayerArtworkPlacement() ? nil : placement,
                             hidesPlaceholderWhileLoading: true)
                .frame(width: geometry.size.width, height: geometry.size.height + landscapeShift * 2)
                .offset(y: verticalOffset + landscapeShift)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .mask {
                    if verticalOffset > 0 {
                        PlayerCoverEdgeFade(edge: .top, feather: geometry.size.height * 0.105,
                                            depth: 18, inset: verticalOffset)
                            .mask {
                                PlayerCoverEdgeFade(edge: .bottom, feather: geometry.size.height * 0.40,
                                                    depth: 28, inset: geometry.size.height * 0.035)
                            }
                    } else {
                    LinearGradient(stops: [
                        .init(color: .white, location: 0),
                        .init(color: .white, location: 0.58),
                        .init(color: .white.opacity(0.94), location: 0.72),
                        .init(color: .white.opacity(0.55), location: 0.88),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    }
                }
        }
        .ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// 封面长按临时提速；手势取消、松开及离开页面都恢复之前速度。
private struct CoverSpeedHold: ViewModifier {
    var onTap: (() -> Void)? = nil
    @Environment(PlaybackStore.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @State private var previousRate: Float?

    @GestureState private var holding = false

    func body(content: Content) -> some View {
        let hold = LongPressGesture(minimumDuration: 0.35, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($holding) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .onEnded { _ in restore() }
        return Group {
            if let onTap {
                content.overlay {
                    CoverTapArea(onTap: onTap, onHold: beginHold, onRelease: restore)
                        .accessibilityHidden(true)
                }
            } else {
                content.simultaneousGesture(hold)
            }
        }
            .onChange(of: holding) {
                if holding { beginHold() }
                else { restore() }
            }
            .onDisappear(perform: restore)
            .onChange(of: scenePhase) { if scenePhase != .active { restore() } }
    }

    private func beginHold() {
        guard player.currentTrack != nil, previousRate == nil else { return }
        previousRate = player.playbackRate
        player.setTemporaryPlaybackRate(2)
    }

    private func restore() {
        guard let rate = previousRate else { return }
        previousRate = nil
        player.restorePlaybackRate(afterTemporary: rate)
    }
}

private struct CoverTapArea: UIViewRepresentable {
    let onTap: () -> Void
    let onHold: () -> Void
    let onRelease: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(actions: self) }

    func makeUIView(context: Context) -> UIView {
        let area = UIView()
        area.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 12
        tap.require(toFail: hold)
        area.addGestureRecognizer(tap)
        area.addGestureRecognizer(hold)
        return area
    }

    func updateUIView(_ area: UIView, context: Context) { context.coordinator.actions = self }

    final class Coordinator: NSObject {
        var actions: CoverTapArea
        init(actions: CoverTapArea) { self.actions = actions }
        @objc func tapped() { actions.onTap() }
        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began: actions.onHold()
            case .ended, .cancelled: actions.onRelease()
            default: break
            }
        }
    }
}

private struct SubtitleCaption: View {
    let isVisible: Bool
    var verticallyCentered = false
    var fontSize: CGFloat = 20
    var horizontalInsetCharacters: CGFloat = 0
    var textAlignment: TextAlignment = .center
    var focusY: CGFloat? = nil
    var extraHorizontalInset: CGFloat = 0
    var onToggleControls: (() -> Void)? = nil
    var locatorBottomInset: CGFloat = 0
    var reservesControls = false
    var locatorBelowCaption = false
    var usesDefaultPlayerStyling = false
    var usesSoftSubtitleGlow = false
    var scaledFontSize: CGFloat? = nil
    var subtitleGlowScale: Float = 1
    var reservedBottom: CGFloat? = nil
    var singleTopInset: CGFloat = 68
    var singleCaptionBottomY: CGFloat? = nil
    var singleCaptionPadding: CGFloat = 30
    @ScaledMetric(relativeTo: .title3) private var textScale: CGFloat = 1

    var body: some View {
        if isVisible {
            GeometryReader { geometry in
                let captionFontSize = scaledFontSize ?? fontSize * textScale
                FullScreenSubtitles(coveredBottom: reservedBottom ?? (reservesControls ? 64 : (locatorBelowCaption ? 56 : 0)),
                    onToggleControls: onToggleControls, inline: true,
                    captionAlignment: textAlignment == .leading ? .left : .center,
                    singleCaption: true, fontSizeOverride: captionFontSize,
                    horizontalInset: usesDefaultPlayerStyling ? nil
                        : extraHorizontalInset + captionFontSize * horizontalInsetCharacters,
                    focusY: focusY ?? (verticallyCentered ? geometry.size.height / 2 : min(30, geometry.size.height / 2)),
                    locatorBottomInset: locatorBottomInset, singleTopInset: reservesControls ? singleTopInset : 0,
                    topAlignedFocus: locatorBelowCaption && !verticallyCentered,
                    usesDefaultPlayerStyling: usesDefaultPlayerStyling,
                    usesSoftSubtitleGlow: usesSoftSubtitleGlow,
                    subtitleGlowScale: subtitleGlowScale,
                    extendsSingleWindowPastBottom: reservedBottom != nil,
                    singleCaptionBottomY: singleCaptionBottomY, singleCaptionPadding: singleCaptionPadding)
            }
        } else { Color.clear.accessibilityHidden(true) }
    }
}

/// 使用原生滑条和小圆点进度标，保留系统拖动及辅助功能。
struct InlineProgressSlider: UIViewRepresentable {
    @Binding var value: Double
    let upperBound: Double
    let color: UIColor
    let onEditingChanged: (Bool) -> Void
    let onEditingCancelled: () -> Void
    var valueLabel: ((Double) -> String)? = nil
    var trackHeight: CGFloat? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISlider {
        let slider = HintProgressSlider()
        slider.trackHeight = trackHeight
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 14, height: 14)).fill()
        }
        slider.setThumbImage(thumb, for: .normal)
        slider.setThumbImage(thumb, for: .highlighted)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.begin(_:)), for: .touchDown)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.change(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.end(_:)), for: [.touchUpInside, .touchUpOutside])
        slider.addTarget(context.coordinator, action: #selector(Coordinator.cancel(_:)), for: .touchCancel)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.parent = self
        slider.minimumValue = 0
        slider.maximumValue = Float(upperBound)
        slider.value = Float(value)
        slider.minimumTrackTintColor = color
        slider.maximumTrackTintColor = color.withAlphaComponent(0.20)
        slider.isEnabled = isEnabled
        (slider as? HintProgressSlider)?.setHint(valueLabel?(value), visible: slider.isTracking)
    }

    final class Coordinator: NSObject {
        var parent: InlineProgressSlider
        init(_ parent: InlineProgressSlider) { self.parent = parent }
        @objc func begin(_ slider: UISlider) {
            parent.onEditingChanged(true)
            (slider as? HintProgressSlider)?.setHint(parent.valueLabel?(parent.value), visible: true)
        }
        @objc func change(_ slider: UISlider) {
            parent.value = Double(slider.value)
            (slider as? HintProgressSlider)?.setHint(parent.valueLabel?(parent.value), visible: true)
        }
        @objc func end(_ slider: UISlider) {
            (slider as? HintProgressSlider)?.setHint(nil, visible: false)
            parent.onEditingChanged(false)
        }
        @objc func cancel(_ slider: UISlider) {
            (slider as? HintProgressSlider)?.setHint(nil, visible: false)
            parent.onEditingCancelled()
        }
    }
}

private final class HintProgressSlider: UISlider {
    private let hint = UILabel()
    var trackHeight: CGFloat?

    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        let track = super.trackRect(forBounds: bounds)
        guard let trackHeight else { return track }
        return CGRect(x: track.minX, y: track.midY - trackHeight / 2, width: track.width, height: trackHeight)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        hint.font = .systemFont(ofSize: 13, weight: .regular)
        hint.textAlignment = .center
        hint.textColor = .label
        hint.backgroundColor = .secondarySystemBackground
        hint.layer.cornerRadius = 6; hint.clipsToBounds = true
        hint.isHidden = true; hint.isUserInteractionEnabled = false
        addSubview(hint)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setHint(_ text: String?, visible: Bool) {
        hint.text = text; hint.isHidden = !visible || text == nil
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard !hint.isHidden else { return }
        let thumb = thumbRect(forBounds: bounds, trackRect: trackRect(forBounds: bounds), value: value)
        let width = max(44, hint.intrinsicContentSize.width + 16)
        hint.frame = CGRect(x: min(max(0, thumb.midX - width / 2), max(0, bounds.width - width)), y: -26, width: width, height: 24)
        bringSubviewToFront(hint)
    }
}

private struct PlaybackControls: View {
    @AppStorage(PlaybackSeekPreferences.backwardKey) private var savedBackwardSeconds = 10
    @AppStorage(PlaybackSeekPreferences.forwardKey) private var savedForwardSeconds = 10
    private var backwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedBackwardSeconds) ? savedBackwardSeconds : 10 }
    private var forwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedForwardSeconds) ? savedForwardSeconds : 10 }

    var compact = false
    var progressOnly = false
    var compactProgress = false
    var thinProgress = false
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var isScrubbing = false
    @State private var scrubTime = 0.0
    @State private var scrubTrackID: UUID?
    @State private var showingTimeEntry = false
    private var landscape: Bool { verticalSizeClass == .compact }
    private var smallControls: Bool { compact || landscape }

    private var progressBinding: Binding<Double> {
        Binding(get: { isScrubbing ? scrubTime : player.currentTime }, set: { value in
            guard isScrubbing, scrubTrackID == player.currentTrack?.id else { return }
            scrubTime = value
        })
    }

    private func scrubChanged(_ editing: Bool) {
        if editing {
            scrubTime = player.currentTime
            scrubTrackID = player.currentTrack?.id
            isScrubbing = true
        } else {
            guard isScrubbing, scrubTrackID == player.currentTrack?.id else { cancelScrubbing(); return }
            player.seek(to: scrubTime)
            cancelScrubbing()
        }
    }

    private func cancelScrubbing() {
        isScrubbing = false
        scrubTrackID = nil
    }

    var body: some View {
        VStack(spacing: smallControls ? 2 : 8) {
            VStack(spacing: 2) {
                Group {
                    if thinProgress {
                        InlineProgressSlider(value: progressBinding, upperBound: max(player.duration, 1),
                                             color: UIColor(theme.palette.accent), onEditingChanged: scrubChanged,
                                             onEditingCancelled: cancelScrubbing, trackHeight: 3)
                            .frame(height: 28)
                    } else if progressOnly {
                        InlineProgressSlider(value: progressBinding, upperBound: max(player.duration, 1),
                                             color: UIColor(theme.palette.accent), onEditingChanged: scrubChanged,
                                             onEditingCancelled: cancelScrubbing)
                            .padding(.horizontal, compactProgress ? 0 : 14)
                            .frame(height: compactProgress ? 28 : 52)
                            .background {
                                if !compactProgress { Color.clear.homeGlass(radius: 26, showsFlowers: false) }
                            }
                    } else {
                        Slider(value: progressBinding, in: 0...max(player.duration, 1), onEditingChanged: scrubChanged)
                            .controlSize(smallControls ? .mini : .regular)
                            .frame(height: smallControls ? 20 : nil)
                    }
                }
                .disabled(player.duration <= 0).accessibilityLabel("播放进度")
                .accessibilityValue(WorkPresentation.timeLabel(isScrubbing ? scrubTime : player.currentTime))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: player.seek(to: player.currentTime + Double(forwardSeconds))
                    case .decrement: player.seek(to: player.currentTime - Double(backwardSeconds))
                    @unknown default: break
                    }
                    scrubTime = player.currentTime
                }
                HStack {
                    Button { showingTimeEntry = true } label: {
                        Text(WorkPresentation.timeLabel(isScrubbing ? scrubTime : player.currentTime))
                            .padding(.vertical, progressOnly ? 0 : 6).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("当前时间，点按精确跳转")
                    Spacer()
                    Text(WorkPresentation.timeLabel(player.duration)).accessibilityLabel("总时长")
                }.font(compactProgress ? .caption2 : .caption).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(compactProgress ? 0.7 : 1)
                    .padding(.horizontal, progressOnly && !compactProgress ? 14 : 0)
                    .foregroundStyle(theme.palette.secondaryText)
            }
            if !progressOnly {
            HStack(spacing: smallControls ? 2 : 12) {
                Button { player.playPrevious() } label: {
                    Image(systemName: "backward.end.fill").font(.body).frame(width: 44, height: 44)
                }.accessibilityLabel("上一轨").disabled(!player.canPlayPrevious)
                Button { player.seek(to: player.currentTime - Double(backwardSeconds)) } label: {
                    Image(systemName: "gobackward.\(backwardSeconds)").font(landscape ? .title3 : .title2).frame(width: 44, height: 44)
                }.accessibilityLabel("后退 \(backwardSeconds) 秒")
                Button { player.togglePlayback() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: smallControls ? 20 : 24)).frame(width: smallControls ? 40 : 56, height: smallControls ? 40 : 56)
                        .foregroundStyle(theme.palette.surface)
                        .background(theme.palette.accent, in: Circle())
                }.accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                Button { player.seek(to: player.currentTime + Double(forwardSeconds)) } label: {
                    Image(systemName: "goforward.\(forwardSeconds)").font(landscape ? .title3 : .title2).frame(width: 44, height: 44)
                }.accessibilityLabel("快进 \(forwardSeconds) 秒")
                Button { player.playNext() } label: {
                    Image(systemName: "forward.end.fill").font(.body).frame(width: 44, height: 44)
                }.accessibilityLabel("下一轨").disabled(!player.canPlayNext)
            }
            .frame(maxWidth: compact ? .infinity : nil)
            .padding(.vertical, compact ? 3 : 0)
            .background { if compact { Capsule().fill(theme.palette.surface.opacity(0.3)) } }
            .foregroundStyle(theme.palette.accent)
            }
        }
        .frame(maxWidth: landscape && !progressOnly ? 280 : .infinity)
        .tint(theme.palette.accent)
        .sheet(isPresented: $showingTimeEntry) {
            PlaybackTimeEntry(time: player.currentTime, duration: player.duration)
                .presentationDetents([.height(290)])
                .presentationDragIndicator(.visible)
        }
        .onDisappear { cancelScrubbing() }
        .onChange(of: player.currentTrack?.id) { cancelScrubbing() }
    }
}

struct MiniPlayerView: View {
    var embedded = false
    let showPlayer: () -> Void
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(max(player.currentTime / player.duration, 0), 1)
    }
    private var playbackStatus: String {
        player.isPlaying ? (player.isSpeakerMuted ? "静音播放" : "正在播放") : "已暂停"
    }

    var body: some View {
        if embedded {
            controls
        } else {
            controls
                .modifier(MiniPlayerGlass())
                .frame(maxWidth: 720)
                .padding(.horizontal, 20).padding(.vertical, 6)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var controls: some View {
        if let track = player.currentTrack, player.isPlaying || player.currentTime < player.duration {
            HStack(spacing: 8) {
                Button(action: showPlayer) {
                    HStack(spacing: 10) {
                        LocalArtwork(url: track.coverURL).frame(width: 32, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 5) {
                            ScrollingTrackTitles(title: track.title)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 8) {
                                ProgressView(value: progress).progressViewStyle(.linear)
                                    .tint(theme.palette.accent)
                                    .scaleEffect(x: 1, y: 0.75)
                                if player.isPlaying && player.isSpeakerMuted {
                                    Image(systemName: "speaker.slash.fill")
                                        .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                                }
                            }
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("打开播放器，\(track.title)")
                    .accessibilityValue("\(playbackStatus)，收听进度\(progress.formatted(.percent.precision(.fractionLength(0))))")
                Button { player.togglePlayback() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            }
            .padding(.leading, 12).padding(.trailing, 6)
            .foregroundStyle(theme.palette.primaryText)
        }
    }
}

/// 迷你播放器独立浮在原生菜单栏上方，让页面背景自然透入。
struct MiniPlayerGlass: ViewModifier {
    var capsule = false
    var radius: CGFloat = 22
    var backingOpacity: Double? = nil
    private var cornerRadius: CGFloat { capsule ? 100 : radius }
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var tint: Color {
        theme == .day
            ? Color(red: 0.92, green: 0.76, blue: 0.82)
            : Color(red: 0.36, green: 0.30, blue: 0.48)
    }

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(theme == .day ? theme.palette.surface : Color(red: 0.22, green: 0.20, blue: 0.31),
                               in: RoundedRectangle(cornerRadius: cornerRadius))
        } else if #available(iOS 26, *) {
            content.glassEffect(.clear.tint(tint.opacity(theme == .day ? 0.03 : 0.05)),
                                in: RoundedRectangle(cornerRadius: cornerRadius))
                .background((theme == .day ? Color.white : Color(red: 0.10, green: 0.08, blue: 0.16))
                                .opacity(backingOpacity ?? (theme == .day ? 0.22 : 0.25)),
                            in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            content
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(.ultraThinMaterial)
                        .opacity(backingOpacity.map { $0 / 0.22 } ?? 1)
                }
                .background(tint.opacity(theme == .day ? 0.03 : 0.05), in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(.white.opacity(theme == .day ? 0.45 : 0.10), lineWidth: 0.5)
                }
        }
    }
}

private struct ShowPlayerKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    var showPlayer: () -> Void {
        get { self[ShowPlayerKey.self] }
        set { self[ShowPlayerKey.self] = newValue }
    }
}

/// 长作品名在自己的单行范围内匀速滚动，不占用字幕翻阅手势。
private struct PlayerWorkTitle: UIViewRepresentable {
    let text: String
    let color: Color
    var pointSize: CGFloat = 17
    var weight: UIFont.Weight = .medium
    var centersShortTitles = false
    var scrollSpeed: CGFloat = 28
    var scrollPause: Double = 1.8
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> PlayerWorkTitleSurface { PlayerWorkTitleSurface() }
    func updateUIView(_ view: PlayerWorkTitleSurface, context: Context) {
        view.update(text: text, font: .systemFont(ofSize: pointSize * scale, weight: weight),
                    color: UIColor(color), reduceMotion: reduceMotion, centersShortTitles: centersShortTitles,
                    scrollSpeed: scrollSpeed, scrollPause: scrollPause)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PlayerWorkTitleSurface, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: ceil(uiView.title.font.lineHeight))
    }
}

private final class PlayerWorkTitleSurface: UIView {
    let title = UILabel()
    private let repeatedTitle = UILabel()
    private let strip = UIView()
    private var reduceMotion = false
    private var centersShortTitles = false
    private var scrollSpeed: CGFloat = 28
    private var scrollPause: Double = 1.8
    private var lastWidth: CGFloat = -1
    private var textWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; clipsToBounds = true
        isUserInteractionEnabled = false
        strip.isUserInteractionEnabled = false
        addSubview(strip)
        for label in [title, repeatedTitle] {
            label.backgroundColor = .clear; label.isOpaque = false
            strip.addSubview(label)
        }
        isAccessibilityElement = true
        repeatedTitle.isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(text: String, font: UIFont, color: UIColor, reduceMotion: Bool, centersShortTitles: Bool,
                scrollSpeed: CGFloat, scrollPause: Double) {
        let changed = title.text != text || title.font != font || self.reduceMotion != reduceMotion
            || self.centersShortTitles != centersShortTitles || self.scrollSpeed != scrollSpeed || self.scrollPause != scrollPause
        for label in [title, repeatedTitle] { label.text = text; label.font = font; label.textColor = color }
        accessibilityLabel = text
        self.reduceMotion = reduceMotion
        self.centersShortTitles = centersShortTitles
        self.scrollSpeed = scrollSpeed
        self.scrollPause = scrollPause
        if changed {
            textWidth = ceil(title.sizeThatFits(CGSize(width: .greatestFiniteMagnitude, height: font.lineHeight)).width)
            lastWidth = -1
            invalidateIntrinsicContentSize(); setNeedsLayout()
        }
    }
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: ceil(title.font.lineHeight)) }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.width != lastWidth else { return }
        lastWidth = bounds.width
        strip.layer.removeAnimation(forKey: "workTitleScroll")
        strip.transform = .identity
        let scrolls = textWidth > bounds.width + 1 && !reduceMotion
        title.textAlignment = centersShortTitles && !scrolls ? .center : .left
        let distance = textWidth + 36
        strip.frame = CGRect(x: 0, y: 0, width: scrolls ? distance + textWidth : bounds.width, height: bounds.height)
        title.frame = CGRect(x: 0, y: 0, width: scrolls ? textWidth : bounds.width, height: bounds.height)
        repeatedTitle.frame = CGRect(x: distance, y: 0, width: textWidth, height: bounds.height)
        repeatedTitle.isHidden = !scrolls
        guard scrolls else { return }
        let travel = Double(distance / scrollSpeed)
        let duration = travel + scrollPause
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, -distance, -distance]
        animation.keyTimes = [0, NSNumber(value: travel / duration), 1]
        animation.beginTime = strip.layer.convertTime(CACurrentMediaTime(), from: nil) + 1.8
        animation.duration = duration
        animation.calculationMode = .linear
        animation.repeatCount = .infinity
        strip.layer.add(animation, forKey: "workTitleScroll")
    }
}
