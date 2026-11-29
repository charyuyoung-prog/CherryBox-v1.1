import SwiftUI

/// 作品详情和人物详情共用切换栏，保持尺寸、玻璃和选中样式一致。
struct DetailCategoryBar<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(.headline, design: .serif).weight(selection == option ? .semibold : .medium))
                        .foregroundStyle(selection == option ? theme.palette.surface : theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background {
                            if selection == option {
                                Capsule().fill(LinearGradient(colors: [theme.palette.accent.opacity(theme == .day ? 0.85 : 1), theme.palette.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .shadow(color: theme.palette.surface.opacity(theme == .day ? 0.18 : 0), radius: 5, y: 2)
                            }
                        }.contentShape(Capsule())
                }.buttonStyle(.plain)
                    .accessibilityLabel(selection == option ? "\(title(option))，当前分类" : title(option))
                    .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }.modifier(DetailCategorySurface())
    }
}

/// 与Profile分类栏共用同一外框，供独立操作按钮复用。
struct DetailCategorySurface: ViewModifier {
    @Environment(\.appTheme) private var theme
    func body(content: Content) -> some View {
        content.padding(4).homeGlass(radius: 28, showsFlowers: false)
            .overlay {
                if theme == .night {
                    RoundedRectangle(cornerRadius: 28)
                        .strokeBorder(LinearGradient(colors: [theme.palette.accent.opacity(0.25), .white.opacity(0.04), theme.palette.accent.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
    }
}

struct DetailCategoryActionStyle: ButtonStyle {
    var height: CGFloat = 54
    @Environment(\.appTheme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(theme.palette.surface)
            .frame(maxWidth: .infinity, minHeight: height)
            .background {
                Capsule().fill(LinearGradient(colors: [theme.palette.accent.opacity(theme == .day ? 0.60 : 0.65), theme.palette.accent.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: theme.palette.surface.opacity(theme == .day ? 0.18 : 0), radius: 5, y: 2)
            }

    }
}
