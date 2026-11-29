import SwiftUI
import Charts

/// 刻度和柱子共用日期下标，月视图只标首尾及四个中间日期。
func reviewDateAxis(dates: [Date], monthly: Bool, color: Color) -> some AxisContent {
    let positions = dates.count > 7
        ? (0..<6).map { (Double($0) * Double(dates.count - 1) / 5).rounded() }
        : dates.indices.map { Double($0) }
    return AxisMarks(preset: .aligned, values: positions) { value in
        AxisValueLabel(centered: false, anchor: .center, collisionResolution: .greedy, offsetsMarks: false) {
            if let position = value.as(Double.self), dates.indices.contains(Int(position)) {
                let number = ListeningHistory.calendar.component(monthly ? .month : .day, from: dates[Int(position)])
                Text(String(number)).font(.caption2).foregroundStyle(color)
            }
        }
    }
}

/// 日/周显示7日、月显示30日、年显示6月；零记录不画假柱子。
struct ListeningReviewChart: View {
    let title: String
    let dates: [Date]
    let totals: [String: Double]
    let monthly: Bool
    let selectedDate: Date
    @Binding var selectedPeriod: ReviewPeriod
    @Environment(\.appTheme) private var theme

    private struct Point: Identifiable {
        let index: Int
        let date: Date
        let seconds: Double
        var id: Date { date }
    }
    private var points: [Point] {
        let months = monthly ? ListeningStatistics.monthlyTotals(totals) : [:]
        return dates.enumerated().map { index, date in
            Point(index: index, date: date, seconds: monthly
                ? months[String(ListeningHistory.key(date).prefix(7)), default: 0]
                : totals[ListeningHistory.key(date), default: 0])
        }
    }
    private func monthLabel(_ date: Date) -> String {
        let parts = ListeningHistory.calendar.dateComponents([.year, .month], from: date)
        return "\(parts.year ?? 0)年\(parts.month ?? 0)月"
    }
    private func highlighted(_ date: Date) -> Bool {
        guard selectedPeriod != .all else { return false }
        if monthly, selectedPeriod == .year {
            return ListeningHistory.calendar.component(.year, from: date) == ListeningHistory.calendar.component(.year, from: selectedDate)
        }
        if selectedPeriod == .month {
            return ListeningHistory.calendar.isDate(date, equalTo: selectedDate, toGranularity: .month)
        }
        return ListeningHistory.calendar.isDate(date, equalTo: selectedDate, toGranularity: monthly ? .month : .day)
    }
    private func monthDay(_ date: Date) -> String {
        let parts = ListeningHistory.calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日"
    }

    var body: some View {
        let points = points
        let peak = points.map(\.seconds).max() ?? 0
        HomeSection(title: title, showsFlowers: false, accessory: {
            if selectedPeriod != .all {
                Picker("图表统计周期", selection: $selectedPeriod) {
                    ForEach(selectedPeriod == .month || selectedPeriod == .year ? [ReviewPeriod.month, .year] : [.day, .week]) { option in
                        Text(option.title).tag(option)
                    }
                }.pickerStyle(.segmented).frame(width: 82)
            }
        }) {
            VStack(alignment: .leading, spacing: 14) {
                if monthly, let start = dates.first, let end = dates.last {
                    Text("\(monthLabel(start)) — \(monthLabel(end))")
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                } else if dates.count > 7, let start = dates.first, let end = dates.last {
                    Text("\(monthDay(start)) — \(monthDay(end))")
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
                Chart(points) { point in
                    let center = Double(point.index)
                    RectangleMark(xStart: .value("日期", center - 0.35),
                                  xEnd: .value("日期", center + 0.35),
                                  yStart: .value("小时", 0.0),
                                  yEnd: .value("小时", point.seconds / 3600))
                        .foregroundStyle(theme.palette.accent.opacity(highlighted(point.date) ? 0.95 : 0.4))
                        .cornerRadius(5)
                        .accessibilityLabel(point.date.formatted(.dateTime.year().month().day()))
                        .accessibilityValue(ListeningStatistics.time(point.seconds))
                }
                .chartXScale(domain: -0.5...(Double(max(1, dates.count)) - 0.5),
                             range: .plotDimension(startPadding: 10, endPadding: 10))
                .chartYScale(domain: 0...(peak > 0 ? max(1.0 / 60, peak / 3600 * 1.15) : 1))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(theme.palette.secondaryText.opacity(0.12))
                        AxisValueLabel {
                            if let hours = value.as(Double.self) {
                                Text(hours < 1 && hours > 0 ? "\((hours * 60).formatted(.number.precision(.fractionLength(0...1))))m" : "\(ReviewNumber.compact(Decimal(hours), fractionDigits: 1))h")
                                    .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                    }
                }
                .chartXAxis {
                    reviewDateAxis(dates: dates, monthly: monthly, color: theme.palette.secondaryText)
                }
                .frame(height: 170)
                if points.allSatisfy({ $0.seconds == 0 }) {
                    Text("这段时间还没有收听记录").font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
            }
        }
    }
}

struct ReviewHeatmapGrid<DayCell: View>: View {
    let start: Date
    let end: Date
    @ViewBuilder let dayCell: (Date, CGFloat) -> DayCell
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 22
    @State private var width: CGFloat = 280
    private let spacing: CGFloat = 3

    private func cellSize(width: CGFloat, columns: Int) -> CGFloat {
        let visibleColumns = CGFloat(max(1, min(28, columns)))
        let fitting = min(18, max(1, (width - (visibleColumns - 1) * spacing) / visibleColumns))
        return columns <= 28 ? fitting : max(9, fitting)
    }

    var body: some View {
        let weeks = ListeningHistory.heatmapWeeks(from: start, through: end)
        GeometryReader { geometry in
            let cell = cellSize(width: geometry.size.width, columns: weeks.count)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    monthAxis(weeks: weeks, columnStride: cell + spacing)
                        .frame(width: max(geometry.size.width, CGFloat(weeks.count) * (cell + spacing) - spacing),
                               height: labelHeight)
                    LazyHStack(alignment: .top, spacing: spacing) {
                        ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                            VStack(spacing: spacing) {
                                ForEach(week, id: \.self) { date in
                                    if date >= start && date <= end {
                                        dayCell(date, cell)
                                    } else {
                                        Color.clear.frame(width: cell, height: cell).accessibilityHidden(true)
                                    }
                                }
                            }
                            .frame(width: cell)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.trailing)
        }
        .frame(height: labelHeight + cellSize(width: width, columns: weeks.count) * 7 + spacing * 6)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func monthAxis(weeks: [[Date]], columnStride: CGFloat) -> some View {
        let calendar = ListeningHistory.calendar
        return Canvas { context, size in
            var nextLabelX = size.width + spacing
            // 从右向左摆放，避免范围开头的残月标签盖住下一个月的月初。
            for (column, week) in weeks.enumerated().reversed() {
                let monthStart = week.first {
                    $0 >= start && $0 <= end && calendar.component(.day, from: $0) == 1
                }
                guard let date = monthStart ?? (column == 0 ? start : nil) else { continue }
                let label = context.resolve(
                    Text("\(calendar.component(.month, from: date))月")
                        .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                )
                let labelWidth = label.measure(in: size).width
                let x = max(0, min(CGFloat(column) * columnStride, size.width - labelWidth))
                guard x + labelWidth + spacing <= nextLabelX else { continue }
                context.draw(label, at: CGPoint(x: x, y: 0), anchor: .topLeading)
                nextLabelX = x
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 按所选日期范围展示每日收听；长范围可横滑，与月历共用固定时长色阶。
struct ListeningReviewHeatmap: View {
    let startingAt: Date
    let endingAt: Date
    let totals: [String: Double]
    @Environment(\.appTheme) private var theme
    @State private var selectedDay: Date

    init(startingAt: Date, endingAt: Date, totals: [String: Double]) {
        self.startingAt = startingAt
        self.endingAt = endingAt
        self.totals = totals
        _selectedDay = State(initialValue: endingAt)
    }

    private func dateLabel(_ date: Date) -> String {
        let parts = ListeningHistory.calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日"
    }
    private func heatColor(_ seconds: Double) -> Color {
        let level = ListeningHistory.heatLevel(seconds)
        return level == 0 ? theme.palette.secondaryText.opacity(0.09)
            : theme.palette.accent.opacity([0, 0.16, 0.34, 0.68, 0.95][level])
    }

    var body: some View {
        let end = ListeningHistory.calendar.startOfDay(for: min(endingAt, Date()))
        let start = ListeningHistory.calendar.startOfDay(for: startingAt)
        let days = max(0, (ListeningHistory.calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
        HomeSection(title: "收听热力", showsFlowers: false, accessory: {
            Text("\(days)天").font(.caption).foregroundStyle(theme.palette.secondaryText)
        }) {
            VStack(alignment: .leading, spacing: 16) {
                ReviewHeatmapGrid(start: start, end: end) { date, cell in
                    Button { selectedDay = date } label: {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(heatColor(totals[ListeningHistory.key(date), default: 0]))
                            .overlay {
                                RoundedRectangle(cornerRadius: 2).strokeBorder(
                                    ListeningHistory.calendar.isDate(date, inSameDayAs: selectedDay)
                                        ? theme.palette.primaryText.opacity(0.7) : .clear,
                                    lineWidth: 1)
                            }
                            .frame(width: cell, height: cell)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(dateLabel(date))
                        .accessibilityValue(ListeningStatistics.time(totals[ListeningHistory.key(date), default: 0]))
                }
                HStack(spacing: 8) {
                    Text(dateLabel(selectedDay)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Text(ListeningHistory.hoursMinutes(totals[ListeningHistory.key(selectedDay), default: 0]))
                        .monospacedDigit()
                }.font(.caption).foregroundStyle(theme.palette.secondaryText)
                HStack(spacing: 8) {
                    ForEach(0..<5) { level in
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(heatColor([0, 1, 1800, 3600, 7200][level])).frame(height: 8)
                            Text(["0", "<30m", "30m+", "1h+", "2h+"][level])
                                .font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7)
                        }.frame(maxWidth: .infinity)
                    }
                }.foregroundStyle(theme.palette.secondaryText)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("每格一天，从上至下周一到周日；零、少于30分钟、30分钟起、1小时起、2小时以上，颜色逐渐加深")
            }
        }
        .onChange(of: ListeningHistory.key(startingAt) + ListeningHistory.key(endingAt)) { _, _ in selectedDay = endingAt }
    }
}

struct ReviewCalendarScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { viewport in
            let calendar = ScrollView {
                content()
                    .padding(20).frame(maxWidth: 600).frame(maxWidth: .infinity)
                    .frame(minHeight: viewport.size.height, alignment: .top)
            }
            if #available(iOS 18.0, *) {
                calendar
                    .defaultScrollAnchor(.top, for: .initialOffset)
                    .defaultScrollAnchor(.top, for: .alignment)
            } else {
                calendar.defaultScrollAnchor(.top)
            }
        }
    }
}

func reviewCalendarSelectionTransaction() -> Transaction {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    if #available(iOS 18.0, *) {
        transaction.scrollContentOffsetAdjustmentBehavior = .disabled
    }
    return transaction
}

struct ReviewCalendarPodium: View {
    struct Entry {
        let name: String
        let value: String
        let cover: URL?
        var workID: UUID? = nil
        var compactValue: String?
    }

    let entries: [Entry]?
    @Environment(\.appTheme) private var theme

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: 3), spacing: 0) {
            ForEach([2, 1, 3], id: \.self) { position in
                let entry = entries.flatMap { $0.indices.contains(position - 1) ? $0[position - 1] : nil }
                if let id = entry?.workID {
                    NavigationLink(value: LibraryRoute.work(id)) {
                        slot(entry, position: position)
                    }.buttonStyle(.plain)
                } else {
                    slot(entry, position: position)
                }
            }
        }
        .overlay {
            if entries?.isEmpty != false {
                Text(entries == nil ? "汇总收听记录…" : "当天没有收听记录")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }
    }

    private func slot(_ entry: Entry?, position: Int) -> some View {
        VStack(spacing: 6) {
            Group {
                if position == 1 {
                    let gold = theme == .night ? Color(red: 1, green: 0.86, blue: 0.55)
                        : Color(red: 0.49, green: 0.30, blue: 0.08)
                    Image(systemName: "crown.fill").font(.subheadline)
                        .foregroundStyle(gold)
                        .frame(width: 32, height: 24)
                        .background(gold.opacity(0.16), in: Capsule())
                } else {
                    HomeRankNumber(position: position)
                }
            }
            .frame(height: 24)
            Group {
                if let entry {
                    LocalArtwork(url: entry.cover, maximumPixels: 320)
                } else {
                    Color.clear
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 8))
            .padding(position == 1 ? 0 : 12)
            .accessibilityHidden(true)
            Text(entry?.name ?? " ")
                .font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .top)
            SingleLineNumber(full: entry?.value ?? " ", compact: entry?.compactValue ?? entry?.value ?? " ",
                             minimumScale: 0.75)
                .font(.caption2).monospacedDigit().foregroundStyle(theme.palette.secondaryText)
        }
        .opacity(entry == nil ? 0 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(entry == nil)
        .accessibilityLabel(entry.map { "第\(position)名，\($0.name)，\($0.value)" } ?? "")
        .accessibilitySortPriority(Double(4 - position))
    }
}

/// 月历直接展示每天的强弱与时长；固定刻度便于跨月比较。
struct ListeningReviewCalendar: View {
    @Binding private var reviewDate: Date
    let review: ListeningReviewData?
    let information: [UUID: LibraryWorkInfo]
    private let workByID: [UUID: Work]
    private let periodTotals: ReviewCalendarTotals<Double>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var selectedDate: Date
    @State private var month: Date
    @State private var dailyRanks: (request: RankingRequest, ranks: [ListeningRank])?

    private struct RankingRequest: Equatable {
        let day: Date
        let revision: UUID?
    }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)

    init(selectedDate: Binding<Date>, review: ListeningReviewData?, works: [Work], information: [UUID: LibraryWorkInfo]) {
        _reviewDate = selectedDate
        _selectedDate = State(initialValue: selectedDate.wrappedValue)
        self.review = review
        self.information = information
        workByID = works.reduce(into: [:]) { $0[$1.id] = $1 }
        periodTotals = ReviewCalendarTotals(review?.dailyTotals ?? [:], zero: 0, merge: +=)
        _month = State(initialValue: ListeningHistory.interval(.month, at: selectedDate.wrappedValue)?.start ?? selectedDate.wrappedValue)
    }
    private var totals: [String: Double] { review?.dailyTotals ?? [:] }
    private var monthTitle: String {
        let parts = ListeningHistory.calendar.dateComponents([.year, .month], from: month)
        return "\(parts.year ?? 0)年\(parts.month ?? 0)月"
    }
    private var canMoveForward: Bool {
        let next = ListeningHistory.shifted(month, period: .month, by: 1)
        return next <= Date()
    }

    var body: some View {
        let rankingRequest = RankingRequest(day: selectedDate, revision: review?.revision)
        let hasListening = totals[ListeningHistory.key(selectedDate), default: 0] > 0
        LibraryNavigationStack {
            ReviewCalendarScroll {
                VStack(spacing: 18) {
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
                                    DayCell(date: date, total: totals[ListeningHistory.key(date, calendar: calendar), default: 0],
                                            selected: date == selectedDay, future: date > today,
                                            selection: $selectedDate).equatable()
                                } else {
                                    Color.clear.frame(minHeight: 50).accessibilityHidden(true)
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            ForEach(0..<5) { level in
                                VStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 4).fill(heatColor(level)).frame(height: 10)
                                    Text(["0", "<30m", "30m+", "1h+", "2h+"][level])
                                        .font(.system(size: 9)).foregroundStyle(theme.palette.secondaryText)
                                        .lineLimit(1).minimumScaleFactor(0.7)
                                }.frame(maxWidth: .infinity)
                            }
                        }.accessibilityElement(children: .ignore)
                            .accessibilityLabel("收听时长颜色刻度：零、少于30分钟、30分钟起、1小时起、2小时以上，颜色逐渐加深")
                    }.padding(14).homeGlass(showsFlowers: false)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(ReviewCalendarTotals<Double>.periods) { period in
                            calendarMetric(period)
                        }
                    }
                    let ranks = dailyRanks?.request == rankingRequest ? dailyRanks?.ranks : nil
                    dailyRanking(review != nil && !hasListening ? [] : ranks)
                }
            }
            .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText)
            .navigationTitle("收听日历").navigationBarTitleDisplayMode(.inline)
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
            .task(id: rankingRequest) {
                guard let review, hasListening else { return }
                let values = await review.secondsByWork(on: rankingRequest.day)
                guard !Task.isCancelled else { return }
                let candidates = values.keys.compactMap { workByID[$0] }
                let ranks = ListeningStatistics.ranking(
                    candidates, information: [:], kind: .works, secondsByWork: values
                )
                withTransaction(reviewCalendarSelectionTransaction()) {
                    dailyRanks = (rankingRequest, Array(ranks.prefix(3)))
                }
            }
    }

    private func chooseDate(_ date: Date) {
        guard !ListeningHistory.calendar.isDate(date, inSameDayAs: selectedDate) else { return }
        withTransaction(reviewCalendarSelectionTransaction()) { selectedDate = date }
    }

    private func dailyRanking(_ ranks: [ListeningRank]?) -> some View {
        return HomeSection(title: "当日收听前三", showsFlowers: false, titleStyle: .title3, accessory: {
            Text(selectedDate.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN"))))
                .foregroundStyle(theme.palette.secondaryText)
        }) {
            ReviewCalendarPodium(entries: ranks?.map { rank in
                .init(name: rank.name, value: ListeningStatistics.time(rank.seconds),
                      cover: rank.workIDs.first.flatMap { information[$0]?.cover })
            })
        }
    }

    private func calendarMetric(_ period: ReviewPeriod) -> some View {
        let seconds = periodTotals.value(for: period, at: selectedDate) ?? 0
        return VStack(spacing: 10) {
            Text(ListeningHistory.hoursMinutes(seconds))
                .font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(period.title).font(.caption).foregroundStyle(theme.palette.secondaryText)
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity).aspectRatio(1, contentMode: .fit)
        .homeGlass(radius: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("所选日期所在\(period.title)的收听时长")
        .accessibilityValue(ListeningStatistics.time(seconds))
    }

    private struct DayCell: View, Equatable {
        let date: Date
        let total: Double
        let selected: Bool
        let future: Bool
        @Binding var selection: Date
        @Environment(\.appTheme) private var theme

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.date == rhs.date && lhs.selected == rhs.selected && lhs.future == rhs.future
                && lhs.total == rhs.total
        }

        var body: some View {
            let level = ListeningHistory.heatLevel(total)
            return Button {
                guard !selected else { return }
                withTransaction(reviewCalendarSelectionTransaction()) { selection = date }
            } label: {
                VStack(spacing: 5) {
                    Text("\(ListeningHistory.calendar.component(.day, from: date))")
                        .font(.system(.caption, design: .rounded).weight(selected ? .bold : .medium))
                    Text(future ? "—" : compactTime(total))
                        .font(.system(size: 9)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                }
                .foregroundStyle(level >= 3 ? (theme == .night ? theme.palette.backgroundBottom : Color.white) : theme.palette.primaryText)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(future ? Color.clear : listeningCalendarHeatColor(level, theme: theme), in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? theme.palette.primaryText : .clear, lineWidth: 2)
                }
                .opacity(future ? 0.3 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).disabled(future)
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                .accessibilityValue(future ? "未来日期" : ListeningStatistics.time(total))
                .accessibilityAddTraits(selected ? .isSelected : [])
        }
        private func compactTime(_ seconds: Double) -> String {
            guard seconds > 0 else { return "0" }
            if seconds < 60 { return "<1m" }
            if seconds < 3600 { return "\(Int(seconds / 60))m" }
            return "\((seconds / 3600).formatted(.number.precision(.fractionLength(0...1))))h"
        }
    }
    private func heatColor(_ level: Int) -> Color {
        listeningCalendarHeatColor(level, theme: theme)
    }
}

private func listeningCalendarHeatColor(_ level: Int, theme: AppTheme) -> Color {
    level == 0 ? theme.palette.secondaryText.opacity(0.07) : theme.palette.accent.opacity([0, 0.16, 0.34, 0.68, 0.95][level])
}
