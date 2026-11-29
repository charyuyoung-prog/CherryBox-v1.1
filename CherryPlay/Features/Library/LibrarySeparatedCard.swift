import SwiftUI

/// 作品及作者的网格卡片：圆角图片独立显示，文字直接放在页面背景上。
struct LibrarySeparatedCard: View {
    let cover: URL?
    let title: String
    let subtitle: String
    var titleIsWorkName = false
    var subtitleIsWorkName = false
    var pinned = false
    var compact = false
    var statistics: [String] = []
    var spendingLine: SingleLineNumber?
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LocalArtwork(url: cover).aspectRatio(4.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 4) {
                    if pinned {
                        Image(systemName: "pin.fill").font(.caption2)
                            .foregroundStyle(theme.palette.accent).accessibilityHidden(true)
                    }
                    Text(title).workNamePrivacy(applies: titleIsWorkName).font(.system(compact ? .caption : .subheadline, design: .serif).weight(.semibold))
                        .foregroundStyle(theme.palette.primaryText)
                        .lineLimit(2).truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(subtitle).workNamePrivacy(applies: subtitleIsWorkName).font(.caption2)
                    .foregroundStyle(theme.palette.accent).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                spendingLine?.font(.caption2).foregroundStyle(theme.palette.secondaryText)
                ForEach(statistics, id: \.self) { text in
                    Text(text).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
