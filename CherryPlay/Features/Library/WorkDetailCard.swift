import SwiftUI

/// 沿用人物资料卡的标题胶囊、分隔线及内容间距。
struct WorkDetailCard<Content: View>: View {
    let title: String?
    var contentSpacing: CGFloat = 12
    var inset: CGFloat = 16
    @ViewBuilder var content: Content
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: contentSpacing) {
            if let title {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(title).font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundStyle(theme.palette.accent)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background {
                                Capsule().fill(LinearGradient(colors: [theme.palette.accent.opacity(theme == .day ? 0.12 : 0.16), theme.palette.accent.opacity(theme == .day ? 0.035 : 0.06)], startPoint: .leading, endPoint: .trailing))
                            }.accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                    }.frame(minHeight: 36)
                    Rectangle().fill(theme.palette.accent.opacity(theme == .day ? 0.16 : 0.24)).frame(height: 1)
                        .accessibilityHidden(true)
                }
            }
            content
        }.frame(maxWidth: .infinity, alignment: .leading).padding(inset).appGlass()
    }
}

