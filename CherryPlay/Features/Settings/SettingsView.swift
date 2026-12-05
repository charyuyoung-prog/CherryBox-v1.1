import SwiftUI
import SwiftData
import UIKit

struct SettingsView: View {
    @Binding var selectedAppearance: AppAppearance
    let onImported: (Work) -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var modelContext
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumePlayback = true
    @AppStorage(PlaybackStore.speakerProtectionKey) private var muteDeviceSpeaker = true
    @AppStorage(NowPlayingController.artworkPrivacyKey) private var lockScreenArtworkPrivacy = true
    @AppStorage(PlaybackSeekPreferences.backwardKey) private var backwardSeconds = 10
    @AppStorage(PlaybackSeekPreferences.forwardKey) private var forwardSeconds = 10
    @AppStorage(PlaybackDefaultPreferences.playerStyleKey) private var defaultPlayerStyle: PlayerStyle = .normal
    private var subtitleDefaults = PlayerSubtitleDefaults()
    private enum PlayerDefaultField { case style, subtitles }
    @State private var expandedPlayerDefault: PlayerDefaultField?
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @AppStorage(PurchaseUnit.storageKey) private var purchaseUnitCode = PurchaseUnit.points.code
    @AppStorage(ReviewExclusions.purchaseKey) private var hiddenPurchases = ""
    @AppStorage(ReviewExclusions.listeningKey) private var hiddenListening = ""
    @FocusState private var editingPurchaseUnit: Bool
    @AppStorage(LibraryAudioFilter.defaultHideWithoutAudioKey) private var defaultHideWithoutAudio = false
    @AppStorage(LibraryAudioFilter.selectionKey) private var libraryAudioFilter: LibraryAudioFilter = .all
    @State private var showingFileImporter = false
    @State private var cleaningImageCopies = false
    @State private var imageCleanupMessage: String?
    @State private var choosingSeek: String?
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @AppStorage(ArtworkPrivacy.key) private var hideShelfArtwork = false
    @AppStorage(ArtworkPrivacyMode.key) private var artworkPrivacyMode: ArtworkPrivacyMode = .glass
    @State private var artworkPrivacyExpanded = false
    @ScaledMetric(relativeTo: .footnote) private var appearanceFontSize = 14.0
    @ScaledMetric(relativeTo: .footnote) private var headingToSectionSpacing = 32.0
    @ScaledMetric(relativeTo: .body) private var settingRowHeight = 52.0
    @ScaledMetric(relativeTo: .body) private var settingIconWidth = 18.0
    @ScaledMetric(relativeTo: .body) private var appearanceControlWidth = 156.0
    @ScaledMetric(relativeTo: .footnote) private var cardToCardSpacing = 48.0
    @ScaledMetric(relativeTo: .footnote) private var captionHeight = 16.0
    @ScaledMetric(relativeTo: .footnote) private var captionToCardSpacing = 8.0
    // 设计间距标注：24px＋16px说明区域＋8px＝48px，纯留白合计32px；数值原样用于布局，不按屏幕倍率换算。
    private var sectionSpacing: CGFloat { max(0, cardToCardSpacing - captionHeight - captionToCardSpacing) }

    var body: some View {
        LibraryNavigationStack {
            settingsContent
                .navigationTitle("")
                .toolbar(.hidden, for: .navigationBar)
                .toolbarBackground(.hidden, for: .navigationBar)
                .alert("清理图片副本", isPresented: Binding(get: { imageCleanupMessage != nil }, set: { if !$0 { imageCleanupMessage = nil } })) {
                    Button("好", role: .cancel) { imageCleanupMessage = nil }
                } message: {
                    Text(imageCleanupMessage ?? "")
                }
                .onChange(of: hideWorkNames) { player.updateNowPlaying() }
                .onChange(of: backwardSeconds) { NowPlayingController.updateSeekIntervals() }
                .onChange(of: forwardSeconds) { NowPlayingController.updateSeekIntervals() }
                .workImportFlow(isPresented: $showingFileImporter, onImported: onImported)
        }
    }

    private var settingsContent: some View {
        ZStack {
            HomeAtmosphere()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: sectionSpacing) {
                    heading
                        // 保留标题原位置，仅调整标题布局下沿至首组说明区域的间距。
                        .padding(.bottom, headingToSectionSpacing - sectionSpacing)
                    settingsSection("外观与显示", symbol: "paintpalette") {
                        HStack(spacing: 8) {
                            settingsLabel("外观", symbol: "circle.lefthalf.filled").fixedSize()
                            Spacer(minLength: 8)
                            appearancePicker
                        }
                        .frame(minHeight: settingRowHeight)
                        Divider()
                        HStack(spacing: 8) {
                            settingsLabel("列表数量", symbol: "square.grid.2x2")
                            Spacer(minLength: 8)
                            pageSizePicker
                        }
                        .frame(minHeight: settingRowHeight)
                        Divider()
                        Toggle(isOn: Binding(get: { defaultHideWithoutAudio }, set: { enabled in
                            defaultHideWithoutAudio = enabled
                            libraryAudioFilter = enabled ? .nonArchive : .all
                        })) {
                            settingsLabel("默认过滤纯档案", symbol: "waveform")
                        }
                        .frame(minHeight: settingRowHeight)
                        .toggleStyle(SettingsCompactToggleStyle())
                        .accessibilityHint("开启后，花名册默认隐藏既没有本地文件、也没有 OpenList 关联的纯档案作品；收藏夹仍正常显示。")
                        Divider()
                        NavigationLink { HomeModuleSettingsView().toolbar(.visible, for: .navigationBar) } label: {
                            settingsRow("首页模块", symbol: "house")
                        }
                    }

                    settingsSection("隐私保护", symbol: "lock.shield") {
                        Toggle(isOn: $muteDeviceSpeaker) {
                            settingsLabel("设备扬声器静音保护", symbol: "speaker.slash")
                        }.frame(minHeight: settingRowHeight)
                        .toggleStyle(SettingsCompactToggleStyle())
                        Divider()
                        Toggle(isOn: $lockScreenArtworkPrivacy) {
                            settingsLabel("锁屏保护", symbol: "cat")
                        }.frame(minHeight: settingRowHeight)
                        .toggleStyle(SettingsCompactToggleStyle())
                        Divider()
                        Toggle(isOn: $hideWorkNames) { settingsLabel("隐藏作品名", symbol: "textformat") }
                            .frame(minHeight: settingRowHeight).toggleStyle(SettingsCompactToggleStyle())
                            .accessibilityIdentifier("privacy.hideWorkNames")
                        Divider()
                        Toggle(isOn: $hideShelfArtwork) {
                            settingsLabel("隐藏封面", symbol: "lock")
                        }
                        .frame(minHeight: settingRowHeight)
                        .toggleStyle(SettingsCompactToggleStyle())
                        .accessibilityHint("开启后按所选模式遮挡书架及播放器等应用内图片。")
                        Divider()
                        settingsDisclosure("隐藏封面模式", symbol: "photo", value: artworkPrivacyMode.rawValue,
                                           expanded: artworkPrivacyExpanded) { artworkPrivacyExpanded.toggle() }
                        if artworkPrivacyExpanded {
                            ForEach(ArtworkPrivacyMode.allCases, id: \.self) { mode in
                                playerDefaultChoice(mode.rawValue, selected: artworkPrivacyMode == mode) {
                                    artworkPrivacyMode = mode
                                    artworkPrivacyExpanded = false
                                }
                            }
                        }
                    }


                    settingsSection("播放与字幕", symbol: "play.circle") {
                        Button { player.stopPlayback() } label: {
                            settingsLabel("停止播放", symbol: "stop.circle")
                                .frame(maxWidth: .infinity, minHeight: settingRowHeight, alignment: .leading)
                                .contentShape(Rectangle())
                        }.disabled(player.currentTrack == nil)
                        Divider()
                        Toggle(isOn: $resumePlayback) {
                            settingsLabel("默认继续播放", symbol: "play.circle")
                        }.frame(minHeight: settingRowHeight)
                        .toggleStyle(SettingsCompactToggleStyle())
                        Divider()
                        seekPicker("后退步长", symbol: "arrow.uturn.backward", selection: $backwardSeconds)
                        Divider()
                        seekPicker("快进步长", symbol: "arrow.uturn.forward", selection: $forwardSeconds)
                    }

                    settingsSection("播放器默认设置", symbol: "slider.horizontal.3") {
                        playerDefaultOptions
                    }

                    settingsSection("数据统计", symbol: "chart.bar") {
                        purchaseUnitField
                        Divider()
                        reviewExclusionRow("不纳入消费统计", review: "消费回顾", symbol: "bag", saved: $hiddenPurchases)
                        Divider()
                        reviewExclusionRow("不纳入收听统计", review: "收听回顾", symbol: "headphones", saved: $hiddenListening)
                        Divider()
                        NavigationLink {
                            WorkStatisticsBatchEditor()
                                .toolbar(.visible, for: .navigationBar)
                        } label: {
                            settingsRow("资料快速填写", symbol: "square.and.pencil")
                        }
                    }

                    settingsSection("数据存储与备份", symbol: "externaldrive") {
                        Button { showingFileImporter = true } label: {
                            settingsRow("添加作品", symbol: "square.and.arrow.down")
                        }
                        .accessibilityHint("从文件添加，或先建一个档案")
                        Divider()
                        NavigationLink { LibraryInventoryView().toolbar(.visible, for: .navigationBar) } label: {
                            settingsRow("媒体库存更新", symbol: "arrow.triangle.2.circlepath")
                        }
                        Divider()
                        NavigationLink { LibraryBackupView().toolbar(.visible, for: .navigationBar) } label: {
                            settingsRow("档案备份与恢复", symbol: "externaldrive")
                        }
                        Divider()
                        Button(action: cleanImageCopies) {
                            settingsRow(cleaningImageCopies ? "正在清理图片副本…" : "清理未使用的图片副本", symbol: "eraser")
                        }
                        .accessibilityIdentifier("settings.cleanImageCopies")
                        .accessibilityHint("清理 CherryBox 内未被档案使用的图片副本，保留源图片。")
                        Divider()
                        NavigationLink { HiddenWorksView().toolbar(.visible, for: .navigationBar) } label: {
                            settingsRow("隐藏作品列表", symbol: "eye.slash")
                        }
                        Divider()
                        NavigationLink { WorkTrashView().toolbar(.visible, for: .navigationBar) } label: {
                            settingsRow("回收站", symbol: "trash")
                        }
                    }.disabled(cleaningImageCopies)



                    Text(versionLabel)
                        .font(.system(size: 16))
                        .foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .font(.system(size: 16, weight: .regular))
                .buttonStyle(.plain)
                .foregroundStyle(theme.palette.primaryText)
                .tint(theme.palette.accent)
                .playbackContentPadding()
                .frame(maxWidth: 640, alignment: .leading)
                .padding(AppLayout.pageHorizontalInset)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func cleanImageCopies() {
        guard !cleaningImageCopies else { return }
        cleaningImageCopies = true
        Task {
            defer { cleaningImageCopies = false }
            do {
                imageCleanupMessage = try await ArchiveImageCleanup.run(in: modelContext).message
            } catch {
                imageCleanupMessage = "暂时无法核对档案图片，本次未删除任何图片。"
            }
        }
    }

    private func settingsLabel(_ title: String, symbol: String) -> some View {
        SettingsIconLabel(title, symbol: symbol, spacing: 12, columnWidth: settingIconWidth, iconSize: settingIconWidth, iconWeight: .medium)
    }

    private func settingsSection<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: symbol,
                        titleFont: .system(size: 13, weight: .regular), titleSpacing: captionToCardSpacing, contentInset: 20,
                        showsTitleSymbol: false, contentVerticalInset: 0, titleHorizontalInset: 0, titleMinHeight: captionHeight, radius: 12, content: content)
    }

    private var heading: some View {
        Text("设定")
            .font(.system(size: 36, weight: .regular, design: .rounded))
            .tracking(3)
            .padding(.vertical, 8)
            .shadow(color: theme.palette.primaryText.opacity(0.9), radius: 0, x: 0.6)
            .shadow(color: theme.palette.primaryText.opacity(0.9), radius: 0, x: -0.6)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var appearancePicker: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Picker("外观", selection: $selectedAppearance) {
                ForEach(AppAppearance.allCases) { option in
                    Text(option.settingsControlTitle).tag(option).accessibilityLabel(option.title)
                }
            }
            .pickerStyle(.menu)
        } else {
            SettingsSegmentedControl(selection: $selectedAppearance, values: AppAppearance.allCases,
                                     title: { $0.settingsControlTitle }, accessibilityTitle: { $0.title },
                                     label: "外观", fontSize: appearanceFontSize)
                .frame(width: appearanceControlWidth)
        }
    }

    @ViewBuilder
    private var pageSizePicker: some View {
        let selection = Binding(get: { BrowsePageSettings.normalized(itemsPerPage) },
                                set: { itemsPerPage = $0 })
        if dynamicTypeSize.isAccessibilitySize {
            Picker("每页数量", selection: selection) {
                ForEach(BrowsePageSettings.options, id: \.self) { count in
                    Text("\(count) 项").tag(count)
                }
            }
            .pickerStyle(.menu)
        } else {
            SettingsSegmentedControl(selection: selection, values: BrowsePageSettings.options,
                                     title: { "\($0)" }, accessibilityTitle: { "\($0) 项" },
                                     label: "每页数量", fontSize: appearanceFontSize)
                .frame(width: appearanceControlWidth)
        }
    }

    private var playerDefaultOptions: some View {
        let subtitleMode = subtitleDefaults.mode(for: defaultPlayerStyle)
        return VStack(spacing: 0) {
            playerDefaultDisclosure("默认播放器模式", symbol: "play.rectangle",
                                    value: defaultPlayerStyle.title, field: .style)
            if expandedPlayerDefault == .style {
                ForEach(PlayerStyle.allCases) { option in
                    playerDefaultChoice(option.title, selected: defaultPlayerStyle == option) {
                        defaultPlayerStyle = option
                        expandedPlayerDefault = .subtitles
                    }
                }
            }
            Divider()
            playerDefaultDisclosure("默认字幕模式", symbol: "captions.bubble",
                                    value: defaultPlayerStyle.subtitleTitle(for: subtitleMode), field: .subtitles)
            if expandedPlayerDefault == .subtitles {
                ForEach(defaultPlayerStyle.subtitleOptions, id: \.self) { option in
                    playerDefaultChoice(defaultPlayerStyle.subtitleTitle(for: option), selected: subtitleMode == option) {
                        subtitleDefaults.set(option, for: defaultPlayerStyle)
                        expandedPlayerDefault = nil
                    }
                }
            }

        }
    }

    private func playerDefaultDisclosure(_ title: String, symbol: String, value: String,
                                         field: PlayerDefaultField) -> some View {
        settingsDisclosure(title, symbol: symbol, value: value, expanded: expandedPlayerDefault == field) {
            expandedPlayerDefault = expandedPlayerDefault == field ? nil : field
        }
    }

    private func settingsDisclosure(_ title: String, symbol: String, value: String,
                                    expanded: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                settingsLabel(title, symbol: symbol)
                Spacer(minLength: 8)
                Text(value).font(.subheadline).foregroundStyle(theme.palette.accent)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: settingRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private func playerDefaultChoice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .font(.subheadline)
            .foregroundStyle(selected ? theme.palette.accent : theme.palette.primaryText)
            .padding(.leading, settingIconWidth + 12)
            .padding(.trailing, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func seekPicker(_ title: String, symbol: String, selection: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            settingsLabel(title, symbol: symbol)
            Spacer(minLength: 8)
            Button { choosingSeek = title } label: { Text("\(selection.wrappedValue) 秒") }
                .background {
                    ImmediateOptionPopover(
                        isPresented: Binding(get: { choosingSeek == title }, set: { if !$0 { choosingSeek = nil } }),
                        size: CGSize(width: 160, height: min(CGFloat(PlaybackSeekPreferences.options.count) * 44 + 12, 420))
                    ) {
                        CompactOptionPopover(rowCount: PlaybackSeekPreferences.options.count) {
                            ForEach(PlaybackSeekPreferences.options, id: \.self) { seconds in
                                CompactOptionRow(title: "\(seconds) 秒", selected: selection.wrappedValue == seconds,
                                                 leadingCheck: true, singleLine: true) {
                                    selection.wrappedValue = seconds; choosingSeek = nil
                                }
                            }
                        }
                        .environment(\.appTheme, theme)
                        .preferredColorScheme(theme == .night ? .dark : .light)
                    }
                }
        }.frame(minHeight: settingRowHeight)
    }

    private var purchaseUnitField: some View {
        HStack(spacing: 8) {
            settingsLabel("消费统计单位", symbol: "chart.bar")
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            TextField(PurchaseUnit.points.code, text: $purchaseUnitCode)
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .focused($editingPurchaseUnit)
                .submitLabel(.done)
                .onSubmit { editingPurchaseUnit = false }
                .font(.subheadline)
                .foregroundStyle(theme.palette.secondaryText)
                .frame(width: 72)
                .frame(minHeight: 44)
                .accessibilityLabel("消费统计单位")
                .accessibilityHint("留空时使用点数。")
            Image(systemName: "pencil")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.palette.secondaryText)
                .accessibilityHidden(true)
                .onTapGesture { editingPurchaseUnit = true }
        }
        .frame(minHeight: settingRowHeight)
    }

    private func reviewExclusionRow(_ title: String, review: String, symbol: String, saved: Binding<String>) -> some View {
        NavigationLink { [title, review, saved] in
            ReviewExclusionList(title: title, review: review, saved: saved)
                .toolbar(.visible, for: .navigationBar)
        } label: {
            settingsRow(title, symbol: symbol)
        }
    }

    private func settingsRow(_ title: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            settingsLabel(title, symbol: symbol)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                .accessibilityHidden(true)
        }
        .frame(minHeight: settingRowHeight)
        .contentShape(Rectangle())
    }

    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        return "CherryBox · \(version)"
    }
}

/// 设定与帮助共用的分组标题、卡片与行尺寸，不管理偏好数据。
struct SettingsSection<Content: View>: View {
    let title: String
    let symbol: String
    let content: Content
    let solid: Bool
    let titleFont: Font
    let titleSpacing: CGFloat
    let contentInset: CGFloat
    let showsTitleSymbol: Bool
    let contentVerticalInset: CGFloat
    let titleHorizontalInset: CGFloat
    let titleMinHeight: CGFloat?
    let radius: CGFloat
    @Environment(\.appTheme) private var theme

    init(_ title: String, symbol: String, solid: Bool = false, titleFont: Font = .system(.subheadline, design: .serif).weight(.semibold), titleSpacing: CGFloat = 8, contentInset: CGFloat = 12, showsTitleSymbol: Bool = true, contentVerticalInset: CGFloat? = nil, titleHorizontalInset: CGFloat? = nil, titleMinHeight: CGFloat? = nil, radius: CGFloat = 22, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
        self.solid = solid
        self.titleFont = titleFont
        self.titleSpacing = titleSpacing
        self.contentInset = contentInset
        self.showsTitleSymbol = showsTitleSymbol
        self.contentVerticalInset = contentVerticalInset ?? contentInset
        self.titleHorizontalInset = titleHorizontalInset ?? (showsTitleSymbol ? 4 : contentInset)
        self.titleMinHeight = titleMinHeight
        self.radius = radius
    }

    var body: some View {
        VStack(alignment: .leading, spacing: titleSpacing) {
            Group {
                if showsTitleSymbol {
                    SettingsIconLabel(title, symbol: symbol, spacing: 6)
                        .font(titleFont)
                        .accessibilityAddTraits(.isHeader)
                } else {
                    Text(title)
                        .font(titleFont)
                        .foregroundStyle(theme.palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: titleMinHeight, alignment: .leading)
            .padding(.horizontal, titleHorizontalInset)
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, contentInset)
            .padding(.vertical, contentVerticalInset)
            .background {
                if solid {
                    RoundedRectangle(cornerRadius: 16).fill(theme.editorSurface)
                }
            }
            .modifier(SettingsSectionGlass(solid: solid, radius: radius))
        }
    }
}

private struct SettingsSectionGlass: ViewModifier {
    let solid: Bool
    let radius: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if solid { content } else { content.homeGlass(radius: radius, showsFlowers: false) }
    }
}

/// 固定图标列，让不同 SF Symbol 后的文字保持同一起点。
struct SettingsIconLabel: View {
    let title: String
    let symbol: String
    let spacing: CGFloat
    let iconAlignment: Alignment
    let columnWidth: CGFloat?
    let iconSize: CGFloat?
    let iconWeight: Font.Weight
    @ScaledMetric(relativeTo: .body) private var iconWidth = 26.0

    init(_ title: String, symbol: String, spacing: CGFloat = 12, iconAlignment: Alignment = .center, columnWidth: CGFloat? = nil, iconSize: CGFloat? = nil, iconWeight: Font.Weight = .medium) {
        self.title = title
        self.symbol = symbol
        self.spacing = spacing
        self.iconAlignment = iconAlignment
        self.columnWidth = columnWidth
        self.iconSize = iconSize
        self.iconWeight = iconWeight
    }

    var body: some View {
        HStack(spacing: spacing) {
            Group {
                if let iconSize {
                    SettingsSymbol(symbol: symbol, size: iconSize, weight: iconWeight)
                } else {
                    Image(systemName: symbol)
                }
            }
            .frame(width: columnWidth ?? iconWidth, alignment: iconAlignment)
            .accessibilityHidden(true)
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 设定相关页面共用图标规范：等比画布、单色及明确字重。
struct SettingsSymbol: View {
    let symbol: String
    let size: CGFloat
    var weight: Font.Weight = .medium

    var body: some View {
        Group {
            if symbol == "settings.cherries" {
                SettingsCherriesShape()
                    .stroke(style: StrokeStyle(lineWidth: size / 11, lineCap: .round, lineJoin: .round))
                    .frame(width: size, height: size)
            } else {
                Image(systemName: symbol)
                    .resizable().scaledToFit()
                    .font(.system(size: size, weight: weight))
                    .symbolRenderingMode(.monochrome)
                    .frame(width: size, height: size)
            }
        }
    }
}

/// 沿用花名册／收藏夹的主题色胶囊选中样式，保持设定页原有尺寸和字号。
struct SettingsSegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let values: [Value]
    let title: (Value) -> String
    let accessibilityTitle: (Value) -> String
    let label: String
    let fontSize: CGFloat
    var symbol: ((Value) -> String)? = nil
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(values, id: \.self) { option in
                Button { selection = option } label: {
                    Group {
                        if let symbol { Image(systemName: symbol(option)) }
                        else { Text(title(option)) }
                    }
                        .font(.system(size: fontSize, weight: .regular))
                        .foregroundStyle(selection == option ? theme.palette.surface : theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background {
                            if selection == option {
                                Capsule()
                                    .fill(LinearGradient(colors: [theme.palette.accent.opacity(0.85), theme.palette.accent],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .shadow(color: theme.palette.surface.opacity(0.18), radius: 5, y: 2)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label)，\(accessibilityTitle(option))")
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(2)
        .background {
            Capsule().fill(Color(uiColor: .tertiarySystemFill))
        }
    }
}

private extension AppAppearance {
    var settingsControlTitle: String {
        switch self {
        case .day: "日"
        case .night: "夜"
        case .system: "跟随"
        }
    }
}

/// 本页短开关：保留 Toggle 的绑定和辅助功能语义，缩短轨道而不缩小点击范围。
struct SettingsCompactToggleStyle: ToggleStyle {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var trackWidth = 48.0
    @ScaledMetric(relativeTo: .body) private var trackHeight = 32.0
    @ScaledMetric(relativeTo: .body) private var thumbSize = 24.0
    @ScaledMetric(relativeTo: .body) private var inset = 4.0

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 8)
            Button { configuration.isOn.toggle() } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? theme.palette.accent : Color(uiColor: .tertiarySystemFill))
                    Circle().fill(.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .padding(inset)
                }
                .frame(width: trackWidth, height: trackHeight)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: configuration.isOn)
                .frame(width: max(44, trackWidth), height: max(44, trackHeight))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

/// 设定页局部线条图标，使用同一24单位画布和圆润描边。
private struct SettingsCherriesShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addEllipse(in: CGRect(x: 2, y: 11, width: 9, height: 10))
        p.addEllipse(in: CGRect(x: 13, y: 12, width: 9, height: 10))
        p.move(to: CGPoint(x: 6.5, y: 11))
        p.addQuadCurve(to: CGPoint(x: 14, y: 3), control: CGPoint(x: 12, y: 10))
        p.move(to: CGPoint(x: 17.5, y: 12))
        p.addQuadCurve(to: CGPoint(x: 14, y: 3), control: CGPoint(x: 17, y: 6))
        p.move(to: CGPoint(x: 14, y: 3))
        p.addQuadCurve(to: CGPoint(x: 21, y: 3), control: CGPoint(x: 18, y: 0))
        p.addQuadCurve(to: CGPoint(x: 14, y: 3), control: CGPoint(x: 18, y: 8))
        return p.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}
