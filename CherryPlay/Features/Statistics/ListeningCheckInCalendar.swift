import SwiftUI

/// 作品和人物详情共用，只显示已有每日收听记录，不补造历史日期。
struct ListeningCheckInCalendar: View {
    let works: [Work]
    @Environment(\.appTheme) private var theme
    @State private var month = Date()
    @State private var preparedTotals = ObservedPreparation([String: Double]())
    private var calendar: Calendar { ListeningHistory.calendar }
    private var monthTitle: String {
        "\(calendar.component(.year, from: month))年\(calendar.component(.month, from: month))月"
    }

    var body: some View {
        let totals = preparedTotals.value
        let days = ListeningHistory.calendarDays(in: month)
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Button { shift(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 32, height: 44)
                }.accessibilityLabel("上个月")
                Text(monthTitle)
                    .font(.caption.weight(.medium)).foregroundStyle(theme.palette.secondaryText)
                    .frame(maxWidth: .infinity)
                Button { shift(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 32, height: 44)
                }.disabled(calendar.isDate(month, equalTo: Date(), toGranularity: .month))
                    .accessibilityLabel("下个月")
            }.buttonStyle(.plain).foregroundStyle(theme.palette.accent)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { day in
                    Text(day).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                ForEach(days.indices, id: \.self) { index in
                    if let date = days[index] {
                        dayCell(date, seconds: totals[ListeningHistory.key(date)] ?? 0)
                    } else {
                        Color.clear.frame(height: 44).accessibilityHidden(true)
                    }
                }
            }
        }.padding(16).appGlass()
            .prepareObserved(preparedTotals, input: works.map(\.id)) { [works] in
                ListeningStatistics.dailyTotals(works)
            }
    }

    private func dayCell(_ date: Date, seconds: Double) -> some View {
        let duration = ListeningHistory.checkInDuration(seconds)
        let heard = duration != nil
        return VStack(spacing: 3) {
            Text("\(calendar.component(.day, from: date))").font(.caption.monospacedDigit())
            Text(verbatim: duration ?? " ")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.65)
                .accessibilityHidden(true)
        }.foregroundStyle(heard ? theme.palette.accent : theme.palette.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(theme.palette.accent.opacity(heard ? 0.14 : 0.025), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if calendar.isDateInToday(date) {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(theme.palette.accent.opacity(0.35), lineWidth: 0.5)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted))，\(heard ? "收听 " + ListeningStatistics.time(seconds) : "无收听记录")")
    }

    private func shift(_ offset: Int) {
        month = calendar.date(byAdding: .month, value: offset, to: calendar.dateInterval(of: .month, for: month)?.start ?? month) ?? month
    }
}
