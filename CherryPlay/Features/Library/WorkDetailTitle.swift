import SwiftUI
import UIKit

/// 混排长标题使用原生两端对齐排版；末行自然结束，不改变实际标题。
struct WorkDetailTitle: UIViewRepresentable {
    let text: String
    @Environment(\.appTheme) private var theme
    private let serif: Bool
    private let secondary: Bool
    private let lineLimit: Int?
    @ScaledMetric private var fontSize: CGFloat

    init(text: String, fontSize: CGFloat = 20, serif: Bool = true, secondary: Bool = false,
         lineLimit: Int? = nil) {
        self.text = text
        self.serif = serif
        self.secondary = secondary
        self.lineLimit = lineLimit
        _fontSize = ScaledMetric(wrappedValue: fontSize,
                                relativeTo: serif ? .title3 : (secondary ? .caption2 : .subheadline))
    }
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = lineLimit ?? 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.isAccessibilityElement = true
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        let base = UIFont.systemFont(ofSize: fontSize, weight: secondary ? .regular : .semibold)
        let font = serif ? UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: fontSize) : base
        label.font = font
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        paragraph.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
        label.lineBreakMode = paragraph.lineBreakMode
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: UIColor(secondary ? theme.palette.secondaryText : theme.palette.primaryText), .paragraphStyle: paragraph
        ])
        label.accessibilityLabel = text
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        uiView.preferredMaxLayoutWidth = width
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(measured))
    }
}
