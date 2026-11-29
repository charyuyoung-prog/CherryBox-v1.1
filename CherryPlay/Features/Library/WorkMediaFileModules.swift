import SwiftUI

private struct FileModuleRow: ViewModifier {
    let gap: CGFloat
    func body(content: Content) -> some View {
        content.padding(.horizontal, AppLayout.pageHorizontalInset).padding(.bottom, gap)
            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}

extension View {
    func fileModuleRow(gap: CGFloat = AppLayout.browserRowSpacing) -> some View { modifier(FileModuleRow(gap: gap)) }
}

/// 本地文件管理与在线目录共用行内容；选择和进入目录由各自流程负责。
struct WorkMediaFileRowContent: View {
    let name: String
    let symbol: String
    let detail: String
    var selected: Bool? = nil
    var mixed = false
    var canEnter = false
    @Environment(\.appTheme) private var theme
    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Image(systemName: symbol).resizable().scaledToFit()
                .foregroundStyle(theme.palette.secondaryText).frame(width: 22, height: 26)
                .frame(width: 28, height: 33).padding(.trailing, 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(WorkMediaFileTypography.file).lineLimit(1).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(WorkMediaFileTypography.auxiliary).foregroundStyle(theme.palette.secondaryText)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let selected {
                WorkMediaFileSelectionMark(selected: selected, mixed: mixed).padding(.leading, 8)
            } else if canEnter {
                Image(systemName: "chevron.right").font(.system(size: 16))
                    .foregroundStyle(theme.palette.secondaryText).frame(width: 20, height: 20).padding(.leading, 8)
            } else { Color.clear.frame(width: 20, height: 20).padding(.leading, 8) }
        }.frame(maxWidth: .infinity, minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
    }
}
struct WorkMediaFileSelectionMark: View {
    let selected: Bool
    var mixed = false
    @Environment(\.appTheme) private var theme
    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : mixed ? "minus.circle.fill" : "circle")
            .font(.system(size: 16, weight: .regular))
            .foregroundStyle(selected || mixed ? theme.palette.accent : theme.palette.secondaryText.opacity(0.5))
            .frame(width: 20, height: 20)
    }
}
