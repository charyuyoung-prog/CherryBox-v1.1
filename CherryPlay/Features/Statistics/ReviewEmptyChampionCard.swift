import SwiftUI

/// 两种回顾各自的空冠军模板；真实记录出现后由页面自动替换。
struct ReviewEmptyChampionCard: View {
    let title: String
    let message: String
    let symbol: String
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: symbol).font(.system(size: 38, weight: .light))
                    .foregroundStyle(theme.palette.accent.opacity(0.45))
                Spacer()
                Image(systemName: "crown").font(.title2)
                    .foregroundStyle(theme.palette.accent.opacity(0.6))
            }
            Spacer(minLength: 12)
            Text(title).font(.system(.title2, design: .serif).weight(.semibold))
            Text(message).font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: typeSize.isAccessibilitySize ? 240 : 208)
            .background {
                LinearGradient(colors: [theme.palette.accent.opacity(0.12), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .homeGlass(artwork: true).clipShape(RoundedRectangle(cornerRadius: 22))
            .accessibilityElement(children: .combine)
    }
}
