import SwiftUI
import Charts

/// 金额与购买频率共用日期轴，金额汇总仍由 Decimal 完成。
enum PurchaseTrendMetric: String, CaseIterable, Identifiable {
    case spending = "花费", count = "部数"
    var id: Self { self }
}

struct PurchaseReviewChart: View {
    let dates: [Date]
    let totals: [String: PurchaseDaySummary]
    let monthly: Bool
    let comparison: SingleLineNumber
    @Binding var period: ReviewPeriod
    @Binding var metric: PurchaseTrendMetric
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit

    private struct Point: Identifiable {
        let index: Int
        let date: Date
        let summary: PurchaseDaySummary
        var id: Date { date }
    }
    private var points: [Point] {
        let months = monthly ? PurchaseStatistics.monthlyTotals(totals) : [:]
        return dates.enumerated().map { index, date in
            Point(index: index, date: date, summary: monthly
                ? months[String(ListeningHistory.key(date).prefix(7)), default: PurchaseDaySummary()]
                : totals[ListeningHistory.key(date), default: PurchaseDaySummary()])
        }
    }
    private func value(_ summary: PurchaseDaySummary) -> Double {
        metric == .count ? Double(summary.count) : NSDecimalNumber(decimal: summary.spending).doubleValue
    }
    private var title: String {
        switch period {
        case .day: "近7日"
        case .week: "本周"
        case .month: "本月"
        default: "近6月"
        }
    }
    private var rangeTitle: String {
        guard let first = dates.first, let last = dates.last else { return "" }
        let style: Date.FormatStyle = monthly ? .dateTime.year().month() : .dateTime.month().day()
        return first.formatted(style.locale(Locale(identifier: "zh_CN"))) + " — " + last.formatted(style.locale(Locale(identifier: "zh_CN")))
    }

    var body: some View {
        let points = points
        let peak = points.map { value($0.summary) }.max() ?? 0
        let missing = points.reduce(0) { $0 + $1.summary.missingPrices }
        HomeSection(title: title, showsFlowers: false, accessory: {
            Picker("消费周期", selection: $period) {
                ForEach(monthly || period == .month ? [ReviewPeriod.month, .year] : [.day, .week]) { option in
                    Text(option.title).tag(option)
                }
            }.pickerStyle(.segmented).frame(width: 82)
        }) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(rangeTitle).font(.caption).foregroundStyle(theme.palette.secondaryText)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Picker("消费趋势依据", selection: $metric) {
                        ForEach(PurchaseTrendMetric.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).frame(width: 110)
                }
                Chart(points) { point in
                    if value(point.summary) > 0 {
                        let center = Double(point.index)
                        RectangleMark(xStart: .value("日期", center - 0.35),
                                      xEnd: .value("日期", center + 0.35),
                                      yStart: .value(metric.rawValue, 0.0),
                                      yEnd: .value(metric.rawValue, value(point.summary)))
                            .foregroundStyle(theme.palette.accent.opacity(0.75)).cornerRadius(5)
                            .accessibilityLabel(point.date.formatted(date: .complete, time: .omitted))
                            .accessibilityValue(metric == .count ? "\(point.summary.count) 部" : purchaseUnit.money(point.summary.amount))
                    }
                }
                .chartXScale(domain: -0.5...(Double(max(1, dates.count)) - 0.5),
                             range: .plotDimension(startPadding: 10, endPadding: 10))
                .chartYScale(domain: 0...(peak > 0 ? max(1, peak * 1.15) : (metric == .count ? 1 : 1000)))
                .chartYAxis {
                    AxisMarks(position: .leading, values: metric == .count ? .stride(by: max(1, ceil(peak / 3))) : .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(theme.palette.secondaryText.opacity(0.12))
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(metric == .count ? "\(ReviewNumber.compact(Decimal(number), fractionDigits: 0))部"
                                     : ReviewNumber.compact(Decimal(number), startingAt: 1_000).lowercased() + purchaseUnit.code)
                                    .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                    }
                }
                .chartXAxis {
                    reviewDateAxis(dates: dates, monthly: monthly, color: theme.palette.secondaryText)
                }.frame(height: 170)
                Label {
                    comparison
                } icon: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                if points.allSatisfy({ $0.summary.count == 0 }) {
                    Text("这段时间没有购买记录")
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                } else if metric == .spending && points.allSatisfy({ $0.summary.spending == 0 }) {
                    Text("\(missing > 0 ? "本期已填花费" : "本期花费") \(purchaseUnit.money(0))")
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
                if missing > 0 {
                    Text("\(missing) 部未填购入价")
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
            }
        }
    }
}

/// 购买日历和热力图使用同一固定金额色阶，跨月可直接比较。
private func purchaseHeatColor(_ summary: PurchaseDaySummary, theme: AppTheme) -> Color {
    let level = PurchaseStatistics.heatLevel(summary)
    return level == 0 ? theme.palette.secondaryText.opacity(0.08)
        : theme.palette.accent.opacity([0, 0.16, 0.30, 0.48, 0.70, 0.95][level])
}

private struct PurchaseHeatLegend: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    var body: some View {
        let labels = ["无", "有购买"] + ["<1k", "1k+", "3k+", "5k+"].map { purchaseUnit.label($0) }
        HStack(spacing: 6) {
            ForEach(0..<6) { level in
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(purchaseHeatColor(PurchaseDaySummary(count: level == 0 ? 0 : 1, pricedCount: level == 0 ? 0 : 1,
                            spending: [0, 0, 1, 1000, 3000, 5000][level]), theme: theme)).frame(height: 8)
                    Text(labels[level])
                        .font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7)
                }.frame(maxWidth: .infinity)
            }
        }.foregroundStyle(theme.palette.secondaryText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("单位为\(purchaseUnit.code)。无购买、有购买但金额为零或未填价、少于一千、一千起、三千起、五千起，颜色逐渐加深")
    }
}

private struct PurchaseDayCaption: View {
    let date: Date
    let summary: PurchaseDaySummary
    var reservesMissingPriceLine = false
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))))
                Spacer(minLength: 8)
                purchaseUnit.amountLine(summary.amount, prefix: "\(summary.count) 部 · ")
                    .monospacedDigit()
            }.font(.caption)
            if summary.missingPrices > 0 || reservesMissingPriceLine {
                Text("\(summary.missingPrices) 部未填购入价")
                    .font(.caption2)
                    .opacity(summary.missingPrices > 0 ? 1 : 0)
                    .accessibilityHidden(summary.missingPrices == 0)
            }
        }.foregroundStyle(theme.palette.secondaryText).accessibilityElement(children: .combine)
    }
}

struct PurchaseReviewHeatmap: View {
    let startingAt: Date
    let endingAt: Date
    let totals: [String: PurchaseDaySummary]
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @State private var selectedDay: Date

    init(startingAt: Date, endingAt: Date, totals: [String: PurchaseDaySummary]) {
        self.startingAt = startingAt
        self.endingAt = endingAt
        self.totals = totals
        _selectedDay = State(initialValue: endingAt)
    }

    private func dateLabel(_ date: Date) -> String {
        let parts = ListeningHistory.calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日"
    }
    var body: some View {
        let end = ListeningHistory.calendar.startOfDay(for: min(endingAt, Date()))
        let start = ListeningHistory.calendar.startOfDay(for: startingAt)
        let days = max(0, (ListeningHistory.calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
        HomeSection(title: "消费热力", showsFlowers: false, accessory: {
            Text("\(days)天").font(.caption).foregroundStyle(theme.palette.secondaryText)
        }) {
            VStack(alignment: .leading, spacing: 16) {
                ReviewHeatmapGrid(start: start, end: end) { date, cell in
                    let summary = totals[ListeningHistory.key(date), default: PurchaseDaySummary()]
                    Button { selectedDay = date } label: {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(purchaseHeatColor(summary, theme: theme))
                            .overlay {
                                RoundedRectangle(cornerRadius: 2).strokeBorder(
                                    ListeningHistory.calendar.isDate(date, inSameDayAs: selectedDay)
                                        ? theme.palette.primaryText.opacity(0.7) : .clear,
                                    lineWidth: 1)
                            }
                            .frame(width: cell, height: cell)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(dateLabel(date))
                        .accessibilityValue("\(summary.count) 部，" + purchaseUnit.money(summary.amount))
                }
                PurchaseDayCaption(date: selectedDay, summary: totals[ListeningHistory.key(selectedDay), default: PurchaseDaySummary()])
                PurchaseHeatLegend()
                let range = DateInterval(start: start, end: ListeningHistory.calendar.date(byAdding: .day, value: 1, to: end) ?? end)
                let summary = PurchaseStatistics.total(totals, during: range)
                purchaseUnit.amountLine(summary.amount, prefix: "范围内 \(summary.count) 部 · ")
                    .font(.caption2).foregroundStyle(theme.palette.secondaryText)

            }
        }
        .onChange(of: ListeningHistory.key(startingAt) + ListeningHistory.key(endingAt)) { _, _ in selectedDay = endingAt }
    }
}


struct PurchaseReviewCalendar: View {
    @Binding private var reviewDate: Date
    let totals: [String: PurchaseDaySummary]
    private let recordsByDay: [String: [PurchaseRecord]]
    private let workByID: [UUID: Work]
    private let periodTotals: ReviewCalendarTotals<PurchaseDaySummary>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @State private var selectedDate: Date
    @State private var month: Date
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)

    init(selectedDate: Binding<Date>, totals: [String: PurchaseDaySummary], records: [PurchaseRecord], works: [Work]) {
        _reviewDate = selectedDate
        self.totals = totals
        recordsByDay = PurchaseStatistics.records(records, during: nil).reduce(into: [:]) { days, record in
            guard let date = record.date else { return }
            days[ListeningHistory.key(date), default: []].append(record)
        }
        workByID = works.reduce(into: [:]) { $0[$1.id] = $1 }
        periodTotals = ReviewCalendarTotals(totals, zero: PurchaseDaySummary()) { total, value in
            total.count += value.count
            total.pricedCount += value.pricedCount
            total.spending += value.spending
        }
        _selectedDate = State(initialValue: selectedDate.wrappedValue)
        _month = State(initialValue: ListeningHistory.interval(.month, at: selectedDate.wrappedValue)?.start ?? selectedDate.wrappedValue)
    }
    private var monthTitle: String {
        let parts = ListeningHistory.calendar.dateComponents([.year, .month], from: month)
        return "\(parts.year ?? 0)年\(parts.month ?? 0)月"
    }
    private var canMoveForward: Bool {
        let next = ListeningHistory.shifted(month, period: .month, by: 1)
        return next <= Date()
    }

    var body: some View {
        LibraryNavigationStack {
            ReviewCalendarScroll {
                VStack(spacing: HomeSectionMetrics.spacing) {
                    VStack(spacing: 16) {
                        HStack {
                            Button { month = ListeningHistory.shifted(month, period: .month, by: -1) } label: {
                                Image(systemName: "chevron.left").frame(width: 44, height: 44)
                            }.accessibilityLabel("上个月")
                            Spacer(minLength: 0)
                            Text(monthTitle).font(.headline).monospacedDigit()
                            Spacer(minLength: 0)
                            Button { month = ListeningHistory.shifted(month, period: .month, by: 1) } label: {
                                Image(systemName: "chevron.right").frame(width: 44, height: 44)
                            }.accessibilityLabel("下个月").disabled(!canMoveForward)
                        }
                        let calendar = ListeningHistory.calendar
                        let today = calendar.startOfDay(for: Date())
                        let selectedDay = calendar.startOfDay(for: selectedDate)
                        LazyVGrid(columns: columns, spacing: 5) {
                            ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { day in
                                Text(day).font(.caption).foregroundStyle(theme.palette.secondaryText)
                                    .frame(maxWidth: .infinity).padding(.bottom, 5)
                            }
                            ForEach(Array(ListeningHistory.calendarDays(in: month, calendar: calendar).enumerated()), id: \.offset) { _, date in
                                if let date {
                                    DayCell(date: date, summary: totals[ListeningHistory.key(date, calendar: calendar), default: PurchaseDaySummary()],
                                            selected: date == selectedDay, future: date > today,
                                            selection: $selectedDate).equatable()
                                } else {
                                    Color.clear.frame(minHeight: 50).accessibilityHidden(true)
                                }
                            }
                        }
                        PurchaseDayCaption(date: selectedDate, summary: totals[ListeningHistory.key(selectedDate), default: PurchaseDaySummary()],
                                           reservesMissingPriceLine: true)
                        PurchaseHeatLegend()
                    }.padding(14).homeGlass(showsFlowers: false)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(ReviewCalendarTotals<PurchaseDaySummary>.periods) { period in
                            calendarMetric(period)
                        }
                    }
                    let dayRecords = recordsByDay[ListeningHistory.key(selectedDate), default: []]
                    if !dayRecords.isEmpty {
                        PurchaseWorkRows(records: dayRecords, workByID: workByID, date: selectedDate)
                    }
                }
            }
            .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText)
            .navigationTitle("购买日历").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("今天") {
                        let today = Date()
                        chooseDate(today)
                        month = ListeningHistory.interval(.month, at: today)?.start ?? today
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }.presentationDetents([.large])
            .onChange(of: reviewDate) { _, date in chooseDate(date) }
            .onDisappear {
                if reviewDate != selectedDate { reviewDate = selectedDate }
            }
    }

    private func chooseDate(_ date: Date) {
        guard !ListeningHistory.calendar.isDate(date, inSameDayAs: selectedDate) else { return }
        withTransaction(reviewCalendarSelectionTransaction()) { selectedDate = date }
    }

    private func calendarMetric(_ period: ReviewPeriod) -> some View {
        let summary = periodTotals.value(for: period, at: selectedDate) ?? PurchaseDaySummary()
        return VStack(spacing: 10) {
            purchaseUnit.amountLine(summary.amount, minimumScale: 0.5)
                .font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
            Text("\(period.title) · \(summary.count)部").font(.caption).foregroundStyle(theme.palette.secondaryText)
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity).aspectRatio(1, contentMode: .fit)
        .homeGlass(radius: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("所选日期所在\(period.title)的花费与购买部数")
        .accessibilityValue("\(summary.count) 部，" + purchaseUnit.money(summary.amount) + (summary.missingPrices > 0 ? "，\(summary.missingPrices) 部未填价" : ""))
    }

    private struct DayCell: View, Equatable {
        let date: Date
        let summary: PurchaseDaySummary
        let selected: Bool
        let future: Bool
        @Binding var selection: Date
        @Environment(\.appTheme) private var theme
        @Environment(\.purchaseUnit) private var purchaseUnit

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.date == rhs.date && lhs.selected == rhs.selected && lhs.future == rhs.future
                && lhs.summary.count == rhs.summary.count && lhs.summary.pricedCount == rhs.summary.pricedCount
                && lhs.summary.spending == rhs.summary.spending
        }

        var body: some View {
            let level = PurchaseStatistics.heatLevel(summary)
            return Button {
                guard !selected else { return }
                withTransaction(reviewCalendarSelectionTransaction()) { selection = date }
            } label: {
                VStack(spacing: 3) {
                    Text("\(ListeningHistory.calendar.component(.day, from: date))")
                        .font(.system(.caption, design: .rounded).weight(.medium)).monospacedDigit()
                    purchaseUnit.amountLine(future || summary.count == 0 ? nil : summary.amount,
                                            missing: future || summary.count == 0 ? "—" : "未填价", minimumScale: 0.5)
                        .font(.system(size: 9)).monospacedDigit()
                }
                .foregroundStyle(level >= 4 ? (theme == .night ? theme.palette.backgroundBottom : Color.white) : theme.palette.primaryText)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(future ? Color.clear : purchaseHeatColor(summary, theme: theme), in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? theme.palette.primaryText : .clear, lineWidth: 2)
                }
                .opacity(future ? 0.3 : 1).contentShape(RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).disabled(future)
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                .accessibilityValue(future ? "未来日期" : "\(summary.count) 部，" + purchaseUnit.money(summary.amount) + (summary.missingPrices > 0 ? "，\(summary.missingPrices) 部未填价" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}
