import SwiftUI

/// 保存用户的外观选择，实际配色始终解析为日间或夜间。
enum AppAppearance: String, CaseIterable, Identifiable {
    case day, night, system
    var id: Self { self }
    var title: String {
        switch self {
        case .day: "日间"
        case .night: "夜间"
        case .system: "跟随系统"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .day: .light
        case .night: .dark
        case .system: nil
        }
    }
    func resolvedTheme(for systemScheme: ColorScheme) -> AppTheme {
        switch self {
        case .day: .day
        case .night: .night
        case .system: systemScheme == .dark ? .night : .day
        }
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case day
    case night

    var id: String { rawValue }
    static let storageKey = "appearance.theme"

    var title: String { self == .day ? "日间" : "夜间" }
    var subtitle: String { self == .day ? "晨樱 · 柔和的粉与奶白" : "夜澜 · 安静的蓝与深墨" }
    var symbol: String { self == .day ? "sun.max" : "moon.stars" }
    var colorScheme: ColorScheme { self == .day ? .light : .dark }

    /// 编辑表单与纯色列表框共用底色；夜间采用比纯黑略亮的近黑色。
    var editorSurface: Color { self == .day ? .white : Color(hex: 0x1C1C1E) }

    var subtitleGreen: Color { self == .day ? Color(hex: 0x729985) : Color(hex: 0x97B8A4) }

    var palette: ThemePalette {
        switch self {
        case .day:
            ThemePalette(
                backgroundTop: Color(hex: 0xF8E7ED),
                backgroundBottom: Color(hex: 0xFFFBF7),
                glow: Color(hex: 0xEBCEDA),
                bloomLeading: Color(hex: 0xEDB5CC),
                bloomTrailing: Color(hex: 0xD7C7ED),
                bloomBottom: Color(hex: 0xF3D8C4),
                surface: Color(hex: 0xFFFAFC),
                primaryText: Color(hex: 0x49323E),
                secondaryText: Color(hex: 0x7A606F),
                accent: Color(hex: 0xA74468),
                border: Color(hex: 0xE8D5DF)
            )
        case .night:
            ThemePalette(
                backgroundTop: Color(hex: 0x202C47),
                backgroundBottom: Color(hex: 0x101623),
                glow: Color(hex: 0x394B73),
                bloomLeading: Color(hex: 0x45649C),
                bloomTrailing: Color(hex: 0x695281),
                bloomBottom: Color(hex: 0x2B6778),
                surface: Color(hex: 0x202B40),
                primaryText: Color(hex: 0xEBEAF5),
                secondaryText: Color(hex: 0xADB6CF),
                accent: Color(hex: 0xB7BEF2),
                border: Color(hex: 0x3B4964)
            )
        }
    }
}

struct ThemePalette {
    let backgroundTop: Color
    let backgroundBottom: Color
    let glow: Color
    let bloomLeading: Color
    let bloomTrailing: Color
    let bloomBottom: Color
    let surface: Color
    let primaryText: Color
    let secondaryText: Color
    let accent: Color
    let border: Color
}

private struct AppThemeKey: EnvironmentKey {
    static let defaultValue: AppTheme = .day
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}
