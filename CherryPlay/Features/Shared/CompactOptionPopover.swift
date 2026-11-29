import SwiftUI

/// 沿用作品排序弹窗：窄面板、选项靠左、勾选靠右；横屏与大字号可滚动。
struct CompactOptionPopover<Content: View>: View {
    let rowCount: Int
    var dividerCount = 0
    var width: CGFloat = 160
    var minimumHeight: CGFloat = 0
    var font: Font = .subheadline
    var fitsHost = false
    @ViewBuilder let content: () -> Content
    @Environment(\.appTheme) private var theme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 44

    var body: some View {
        ScrollView {
            VStack(spacing: 0) { content() }.padding(6)
        }
        .frame(width: fitsHost ? nil : (typeSize.isAccessibilitySize ? max(width, 200) : width),
               height: fitsHost ? nil : min(max(minimumHeight, CGFloat(rowCount) * rowHeight + CGFloat(dividerCount) * 11 + 12),
                                            verticalSizeClass == .compact ? 230 : 420))
        .font(font)
        .foregroundStyle(theme.palette.primaryText)
        .buttonStyle(.plain)
        .presentationCompactAdaptation(.popover)
    }
}

struct CompactOptionRow: View {
    let title: String
    var symbol: String? = nil
    var selected = false
    var leadingCheck = false
    var singleLine = false
    let action: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 44

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if leadingCheck { Image(systemName: "checkmark").opacity(selected ? 1 : 0).frame(width: 20).accessibilityHidden(true) }
                if let symbol { Image(systemName: symbol).frame(width: 20).accessibilityHidden(true) }
                Text(title).lineLimit(singleLine ? 1 : nil).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                Spacer(minLength: 4)
                if selected && !leadingCheck { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CompactOptionDivider: View {
    var body: some View { Divider().padding(.vertical, 5) }
}
