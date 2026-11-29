import Foundation

nonisolated enum PlaybackDefaultPreferences {
    // 沿用早期已纳入备份的字幕偏好键，已有选择不被重置。
    static let subtitlesKey = "player.showSubtitles"
    static let subtitleModeKey = "player.defaultSubtitleMode"
    static let subtitleFontSizeKey = "player.subtitleFontSize"
    static let subtitleFontSizeOptions = [0, 16, 18, 20, 22, 24, 26, 28]

    static func normalizedSubtitleFontSize(_ size: Int) -> Int {
        subtitleFontSizeOptions.contains(size) ? size : 0
    }

    static let playerStyleKey = "player.defaultStyle"
    static let faceTimeHeaderFollowsControlsKey = "player.faceTimeHeaderFollowsControls"
    static let portraitTitleFollowsControlsKey = "player.portraitTitleFollowsControls"
    static let faceTimeButtonsFollowControlsKey = "player.faceTimeButtonsFollowControls"
    static let rateKey = "playback.defaultRatePercent"
    static let rateOptions = [75, 100, 125, 150, 200]
    static let supportedRates = rateOptions.map { Float($0) / 100 }

    static func ratePercent(in defaults: UserDefaults = .standard) -> Int {
        let value = defaults.double(forKey: rateKey)
        guard rateOptions.contains(where: { Double($0) == value }) else { return 100 }
        return Int(value)
    }
    static func rate(in defaults: UserDefaults = .standard) -> Float {
        // 默认速度设置已移除；旧偏好仅为备份格式兼容保留，不再影响播放起点。
        1
    }
}

nonisolated enum PlaybackSubtitlePreference: String, CaseIterable {
    case automatic, single, centeredSingle, multiple, off

    var title: String {
        switch self {
        case .automatic: "随播放器样式"
        case .single: "单行字幕"
        case .centeredSingle: "居中单行字幕"
        case .multiple: "多行字幕"
        case .off: "关闭字幕"
        }
    }
}

nonisolated enum PlayerStyle: String, CaseIterable, Identifiable {
    case normal, subtitles, subtitlesB, call
    var id: Self { self }
    var subtitleFontSizeKey: String { PlaybackDefaultPreferences.subtitleFontSizeKey + "." + rawValue }
    var subtitlePreferenceKey: String { "player.defaultSubtitleMode." + rawValue }
    var subtitleOptions: [PlaybackSubtitlePreference] {
        switch self {
        case .normal: [.single, .multiple, .off]
        case .subtitlesB: [.single, .centeredSingle, .multiple, .off]
        case .subtitles: [.multiple, .off]
        case .call: [.single, .off]
        }
    }

    func subtitleTitle(for option: PlaybackSubtitlePreference) -> String {
        self == .subtitlesB && option == .single ? "底部单行字幕" : option.title
    }

    var standardSubtitles: PlaybackSubtitlePreference { usesSubtitleLayout ? .multiple : .single }

    var usesSubtitleLayout: Bool { self == .subtitles || self == .subtitlesB }
    var title: String {
        switch self {
        case .normal: "默认样式"
        case .subtitles: "全屏字幕 A"
        case .subtitlesB: "全屏字幕 B"
        case .call: "FaceTime"
        }
    }
    var icon: String {
        switch self {
        case .normal: "square"
        case .subtitles, .subtitlesB: "text.alignleft"
        case .call: "video"
        }
    }
}

/// 从1×开始；手动速度仅在当前 App 播放会话保留。
nonisolated struct PlaybackRateSelection {
    private(set) var manual: Float?
    private(set) var temporary: Float?
    func rate(defaultRate: Float) -> Float { temporary ?? manual ?? defaultRate }
    mutating func select(_ rate: Float) -> Bool {
        guard PlaybackDefaultPreferences.supportedRates.contains(rate) else { return false }
        manual = rate
        return true
    }
    mutating func beginTemporary(_ rate: Float) -> Bool {
        guard PlaybackDefaultPreferences.supportedRates.contains(rate) else { return false }
        temporary = rate
        return true
    }
    mutating func endTemporary() { temporary = nil }
}
