import SwiftUI

struct StorageErrorView: View {
    let message: String
    let retry: () -> Void
    var title = "资料库暂时无法打开"
    var explanation = "请尝试重新打开。已有资料会保留。"
    @AppStorage(AppTheme.storageKey) private var appearance: AppAppearance = .day
    @Environment(\.colorScheme) private var systemScheme
    private var theme: AppTheme { appearance.resolvedTheme(for: systemScheme) }

    var body: some View {
        ZStack {
            ThemeBackground()
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "externaldrive.badge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(theme.palette.accent)
                    Text(title)
                        .font(.title2.weight(.semibold))
                    Text(explanation)
                        .multilineTextAlignment(.center)
                    Button("重试", action: retry)
                        .buttonStyle(.borderedProminent)
                    DisclosureGroup("错误详情") {
                        Text(message)
                            .font(.footnote)
                            .textSelection(.enabled)
                    }
                }
                .foregroundStyle(theme.palette.primaryText)
                .padding(24)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .environment(\.appTheme, theme)
        .tint(theme.palette.accent)
        .preferredColorScheme(appearance.colorScheme)
    }
}
