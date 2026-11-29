import SwiftUI

/// 首页与设置预览共用经典题头，保持背景、字体和渐变一致。
struct HomeWelcomeBanner: View {
    let title: String
    let greeting: String
    let invitation: String
    var usesSettingsFontTrial = false
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var welcomeTitleSize = 42

    private var titleFont: Font {
        let text = HomeHeaderPreferences.normalized(title, for: HomeHeaderPreferences.titleKey)
        let containsCJK = text.unicodeScalars.contains {
            (0x3400...0x9FFF).contains($0.value) || (0x3040...0x30FF).contains($0.value)
        }
        if containsCJK {
            if usesSettingsFontTrial {
                return .system(size: welcomeTitleSize, weight: .semibold)
            }
            return .system(size: welcomeTitleSize, weight: .semibold, design: .serif)
        }
        return .custom("Baskerville-SemiBoldItalic", size: welcomeTitleSize)
    }

    var body: some View {
        VStack(spacing: 24) {
            Text(HomeHeaderPreferences.normalized(title, for: HomeHeaderPreferences.titleKey))
                .font(titleFont)
                .tracking(0.6)
                .lineLimit(1).minimumScaleFactor(0.45)
                .foregroundStyle(LinearGradient(colors: theme == .day
                    ? [Color(red: 0.74, green: 0.35, blue: 0.48), Color(red: 0.37, green: 0.22, blue: 0.37)]
                    : [Color(red: 1, green: 0.94, blue: 0.84), Color(red: 0.84, green: 0.79, blue: 1)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: 10) {
                Text(HomeHeaderPreferences.normalized(greeting, for: HomeHeaderPreferences.greetingKey))
                Text(HomeHeaderPreferences.normalized(invitation, for: HomeHeaderPreferences.invitationKey))
            }
            .font(usesSettingsFontTrial ? .system(size: 16) : .subheadline).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(theme.palette.primaryText).multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.top, 96)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity)
        .background {
            GeometryReader { geometry in
                let pull = max(0, geometry.frame(in: .named("homeScroll")).minY)
                Image(theme == .day ? "HomeWelcomeDay" : "HomeWelcomeNight")
                    .resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height + pull + (theme == .night ? 60 : 12), alignment: .top).clipped()
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .white, location: 0.12),
                            .init(color: .white, location: theme == .night ? 0.78 : 0.72),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .frame(width: geometry.size.width)
                    .offset(y: -pull + (theme == .day ? 20 : -48))
            }
        }
        .accessibilityElement(children: .combine)
    }

}
