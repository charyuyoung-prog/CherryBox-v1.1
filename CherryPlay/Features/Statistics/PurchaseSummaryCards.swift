import SwiftUI

/// 回顾页与作者详情共用的三项消费统计，不单独读取数据库或文件。
struct PurchaseSummaryCards: View {
    let summary: PurchaseDaySummary
    var amountTitle = "累计花费"
    var usesGlass = true
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                     count: typeSize.isAccessibilitySize ? 1 : 3), spacing: 10) {
                StatisticsMetricCard(title: "购买部数", value: "\(summary.count) 部", icon: "bag", usesGlass: usesGlass)
                StatisticsMetricCard(title: amountTitle, value: summary.amount.map { purchaseUnit.money($0) } ?? "未填价", compactValue: purchaseUnit.compactMoney(summary.amount), icon: "chart.bar", usesGlass: usesGlass)
                StatisticsMetricCard(title: "平均购入价", value: summary.average.map { purchaseUnit.money($0) } ?? "—", compactValue: summary.average.map { purchaseUnit.compactMoney($0) }, icon: "divide.circle", usesGlass: usesGlass)
            }
            if summary.missingPrices > 0 {
                Text("\(summary.missingPrices) 部未填购入价")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }
    }

}

struct ListeningSummaryCards: View {
    let summary: ListeningSummary
    var usesGlass = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                 count: typeSize.isAccessibilitySize ? 1 : 3), spacing: 10) {
            StatisticsMetricCard(title: "收听作品", value: "\(summary.recordedWorks) 部", icon: "square.stack", usesGlass: usesGlass)
            StatisticsMetricCard(title: "累计收听", value: ListeningHistory.hoursMinutes(summary.seconds), icon: "headphones", usesGlass: usesGlass)
                .accessibilityLabel("累计收听，\(ListeningStatistics.time(summary.seconds))")
            StatisticsMetricCard(title: "收听音轨", value: "\(summary.recordedTracks) 轨", icon: "waveform", usesGlass: usesGlass)
        }
    }
}

/// 两组统计共用尺寸、玻璃、字号和辅助功能布局。
private struct StatisticsMetricCard: View {
    let title: String
    let value: String
    var compactValue: String?
    let icon: String
    var usesGlass = true
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder var body: some View {
        if usesGlass { content.homeGlass(radius: 16) }
        else { content }
    }
    private var content: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.subheadline).foregroundStyle(theme.palette.accent)
            Group {
                if let compactValue {
                    SingleLineNumber(full: value, compact: compactValue, minimumScale: 0.5)
                } else {
                    Text(value).lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.5)
                }
            }.font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
            Text(title).font(.caption2).foregroundStyle(theme.palette.secondaryText)
        }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(typeSize.isAccessibilitySize ? 3 : 1, contentMode: .fit)
            .accessibilityElement(children: .combine)
    }
}
