import SwiftUI

/// 默认保留三行；只测量可见卡片的文本高度，超过时才提供展开。
struct CollectionReviewText: View {
    let text: String
    @Binding var expanded: Bool
    @Binding var overflows: Bool
    @State private var fullHeight: CGFloat = 0
    @State private var collapsedHeight: CGFloat = 0
    @Environment(\.appTheme) private var theme
    private var displayedText: String { text.isEmpty ? " \n \n " : text }
    private var exceedsThreeLines: Bool { collapsedHeight > 0 && fullHeight > collapsedHeight + 1 }
    var body: some View {
        Group {
            if expanded { Text(displayedText).fixedSize(horizontal: false, vertical: true) }
            else { Text(displayedText).lineLimit(3, reservesSpace: true) }
        }.font(.caption2).foregroundStyle(theme.palette.secondaryText)
            .accessibilityHidden(text.isEmpty)
            .frame(minHeight: expanded ? nil : collapsedHeight, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) {
                Text(" \n \n ").font(.caption2).lineLimit(3, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading).hidden().accessibilityHidden(true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { collapsedHeight = $0 }
            }
            .background(alignment: .topLeading) {
                Text(text).font(.caption2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).hidden().accessibilityHidden(true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(theme.palette.accent.opacity(theme == .day ? 0.07 : 0.14),
                        in: RoundedRectangle(cornerRadius: 6))
            .onChange(of: exceedsThreeLines) { overflows = exceedsThreeLines }
            .onChange(of: text) { expanded = false }
    }
}
