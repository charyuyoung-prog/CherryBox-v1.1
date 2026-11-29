import SwiftUI

struct SingleLineNumber: View {
    let full: String
    let compact: String
    var minimumScale: CGFloat = 0.7

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(full).fixedSize(horizontal: true, vertical: false)
            Text(compact).minimumScaleFactor(minimumScale)
        }
        .lineLimit(1)
        .accessibilityLabel(full)
    }
}

extension PurchaseUnit {
    func amountLine(
        _ amount: Decimal?,
        prefix: String = "",
        suffix: String = "",
        missing: String = "未填价",
        minimumScale: CGFloat = 0.7
    ) -> SingleLineNumber {
        let full = amount.map { money($0) } ?? missing
        let compact = amount.map { compactMoney($0) } ?? missing
        return SingleLineNumber(full: prefix + full + suffix, compact: prefix + compact + suffix,
                                minimumScale: minimumScale)
    }
}
