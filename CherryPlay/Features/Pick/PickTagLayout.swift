import SwiftUI

struct PickTagBadge: View {
    enum Style { case standard, invitation }

    let tag: PickTag
    var usesLibraryColor = true
    var symbol: String? = nil
    var style: Style = .standard
    @Environment(\.pickTagLibrary) private var library
    @Environment(\.appTheme) private var theme
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    var body: some View {
        let tag = usesLibraryColor ? PickTagLibraryStore.resolved(self.tag, definitions: library) : self.tag
        let invitation = style == .invitation
        let fill = (tag.color?.ink(for: theme) ?? theme.palette.accent).opacity(theme == .day ? 0.12 : 0.16)
        HStack(spacing: 6) {
            Text(tag.name).fixedSize(horizontal: false, vertical: true)
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.semibold)) }
        }.font(.caption.weight(.medium))
            .padding(.horizontal, invitation ? 12 : 10).padding(.vertical, invitation ? 8 : 6)
            .frame(minHeight: invitation ? 38 : nil)
            .foregroundStyle(tag.color?.ink(for: theme) ?? theme.palette.primaryText)
            .background {
                if invitation { RoundedRectangle(cornerRadius: 14).fill(fill) }
                else { Capsule().fill(fill) }
            }
            .accessibilityLabel("\(categoryTexts.title(tag.category))：\(tag.name)，\(tag.color?.title ?? "主题色")")
    }
}

extension PickTagColor {
    func ink(for theme: AppTheme) -> Color {
        let components: (Double, Double, Double)
        switch (self, theme) {
        case (.rose, .day): components = (0.61, 0.20, 0.35)
        case (.rose, .night): components = (1, 0.70, 0.78)
        case (.lavender, .day): components = (0.45, 0.28, 0.65)
        case (.lavender, .night): components = (0.81, 0.73, 1)
        case (.blue, .day): components = (0.20, 0.39, 0.62)
        case (.blue, .night): components = (0.68, 0.82, 1)
        case (.mint, .day): components = (0.19, 0.43, 0.34)
        case (.mint, .night): components = (0.65, 0.88, 0.76)
        case (.gold, .day): components = (0.51, 0.35, 0.10)
        case (.gold, .night): components = (0.96, 0.82, 0.57)
        case (.gray, .day): components = (0.38, 0.38, 0.43)
        case (.gray, .night): components = (0.77, 0.79, 0.84)
        }
        return Color(red: components.0, green: components.1, blue: components.2)
    }
}

/// 随可用宽度换行；只测量当前文字，不生成或保存图片。
struct PickTagLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat? = nil
    var alignment: HorizontalAlignment = .leading

    struct Row {
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    struct Cache {
        var idealSizes: [CGSize]
        var width: CGFloat?
        var spacing: CGFloat?
        var rows: [Row] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(idealSizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        // 标签文字、颜色、字体或成员变化后重新测量；缓存只属于当前布局。
        cache = makeCache(subviews: subviews)
    }

    private func rows(width: CGFloat, subviews: Subviews, cache: inout Cache) -> [Row] {
        if cache.width == width && cache.spacing == spacing { return cache.rows }
        var rows: [Row] = [], row = Row()
        for (index, view) in subviews.enumerated() {
            let ideal = cache.idealSizes[index]
            let size = view.sizeThatFits(ProposedViewSize(width: min(ideal.width, width), height: nil))
            let gap = row.sizes.isEmpty ? 0 : spacing
            if !row.sizes.isEmpty && row.width + gap + size.width > width {
                rows.append(row); row = Row()
            }
            row.width += (row.sizes.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.sizes.append(size)
        }
        if !row.sizes.isEmpty { rows.append(row) }
        cache.width = width
        cache.spacing = spacing
        cache.rows = rows
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let idealWidth = cache.idealSizes.reduce(CGFloat.zero) { $0 + $1.width }
            + CGFloat(max(0, subviews.count - 1)) * spacing
        let width = max(0, proposal.width ?? idealWidth)
        let rows = rows(width: width, subviews: subviews, cache: &cache)
        let height = rows.reduce(CGFloat.zero) { $0 + $1.height }
            + CGFloat(max(0, rows.count - 1)) * (rowSpacing ?? spacing)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var index = 0, y: CGFloat = 0
        for row in rows(width: bounds.width, subviews: subviews, cache: &cache) {
            var x: CGFloat = alignment == .center ? max(0, (bounds.width - row.width) / 2)
                : (alignment == .trailing ? max(0, bounds.width - row.width) : 0)
            for size in row.sizes {
                subviews[index].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                                      anchor: .topLeading,
                                      proposal: ProposedViewSize(width: size.width, height: size.height))
                index += 1; x += size.width + spacing
            }
            y += row.height + (rowSpacing ?? spacing)
        }
    }
}
