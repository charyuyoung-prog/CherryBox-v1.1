import SwiftUI
import SwiftData

/// 只读取现有收听记录；作品冠军、榜单与趋势共享同一批可见作品。
struct ListeningStatisticsView: View {
    @AppStorage(ReviewExclusions.listeningKey) private var hiddenListening = ""
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @State private var rankingDescending = true
    @State private var kind: RankingKind = .works
    @State private var sources = ListeningReviewSources()
    @State private var displayedReview: DisplayedReview?
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var championWork: Work?
    @State private var showingChampion = false
    @State private var period: ReviewPeriod = .week
    @State private var selectedDate = Date()
    @State private var showingCalendar = false
    @State private var showingHeatmapDate = false
    @State private var heatmapStart = ListeningHistory.calendar.date(byAdding: .month, value: -6, to: Date()) ?? Date()
    @State private var heatmapEnd = Date()

    private struct DisplayedReview {
        let exclusions: String
        let data: ListeningReviewData
    }

    private struct ReviewRequest: Equatable {
        let sources: ListeningReviewSources.Request
        let exclusions: String
    }

    private enum ReviewGroup: String, CaseIterable, Identifiable {
        case recent = "周", longer = "年", all = "累计"
        var id: Self { self }
    }
    private var group: ReviewGroup {
        switch period {
        case .day, .week: .recent
        case .month, .year: .longer
        case .all: .all
        }
    }
    private var groupSelection: Binding<ReviewGroup> {
        Binding(get: { group }, set: { period = $0 == .recent ? .week : ($0 == .longer ? .year : .all) })
    }
    private var visibleWorks: [Work] { works.filter { !$0.isDeleted } }
    private var reviewData: ListeningReviewData? {
        displayedReview?.exclusions == hiddenListening ? displayedReview?.data : nil
    }
    private var interval: DateInterval? { ListeningHistory.interval(period, at: selectedDate) }
    var body: some View {
        let request = ReviewRequest(sources: .init(ids: visibleWorks.map(\.id), revision: sources.revision),
                                    exclusions: hiddenListening)
        let totals = reviewData?.dailyTotals ?? [:]
        let values = reviewData?.secondsByWork(during: interval) ?? [:]
        let ranks = ListeningStatistics.ranking(visibleWorks, information: information, kind: kind, during: interval, descending: rankingDescending, secondsByWork: values)
        let champion = kind == .works && rankingDescending ? ranks.first
            : ListeningStatistics.ranking(visibleWorks, information: information, kind: .works, during: interval, secondsByWork: values).first
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HomeSectionMetrics.spacing) {
                periodControls
                if period == .all { heatmapRangeControls }
                else { dateControls }
                if reviewData == nil {
                    ProgressView("汇总收听记录…").frame(maxWidth: .infinity)
                } else {
                    championCard(champion)
                    if group == .recent {
                        ListeningReviewChart(title: period == .week ? "本周" : "近7日",
                            dates: ListeningHistory.chartDays(period, at: selectedDate), totals: totals, monthly: false,
                            selectedDate: selectedDate, selectedPeriod: $period)
                    } else if period == .month {
                        ListeningReviewChart(title: "本月",
                            dates: ListeningHistory.chartDays(.month, at: trendEndDate), totals: totals, monthly: false,
                            selectedDate: selectedDate, selectedPeriod: $period)
                    } else if period == .year {
                        ListeningReviewChart(title: "近6月",
                            dates: ListeningHistory.chartMonths(at: trendEndDate), totals: totals, monthly: true,
                            selectedDate: selectedDate, selectedPeriod: $period)
                    } else {
                        ListeningReviewHeatmap(startingAt: heatmapStart, endingAt: heatmapEnd, totals: totals)
                    }
                    reviewMetrics(totals: totals, total: values.values.reduce(0, +))
                    rankingCard(ranks)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, HomeSectionMetrics.spacing).frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("收听回顾").font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingCalendar = true } label: {
                    Image(systemName: "calendar").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("收听日历")
            }
        }
        .sheet(isPresented: $showingCalendar) {
            ListeningReviewCalendar(selectedDate: $selectedDate, review: reviewData, works: visibleWorks,
                                    information: information)
        }
        .sheet(isPresented: $showingHeatmapDate) {
            LibraryNavigationStack {
                Form {
                    DatePicker("开始日期", selection: $heatmapStart, in: ...heatmapEnd, displayedComponents: .date)
                    DatePicker("结束日期", selection: $heatmapEnd, in: heatmapStart...Date(), displayedComponents: .date)
                }
                    .scrollContentBackground(.hidden)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .background { HomeAtmosphere() }
                    .navigationTitle("热力图范围").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("近半年") {
                                heatmapEnd = Date()
                                heatmapStart = ListeningHistory.calendar.date(byAdding: .month, value: -6, to: heatmapEnd) ?? heatmapEnd
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { showingHeatmapDate = false } }
                    }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingChampion) {
            LibraryNavigationStack {
                Group {
                    if let championWork { WorkDetailDestination(workID: championWork.id) }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("返回回顾") { showingChampion = false } }
                }
            }
            .presentationDetents([.large])
        }
        .task(id: request) {
            let expected = request.sources.revision
            guard let input = await sources.snapshot(visibleWorks), !Task.isCancelled,
                  sources.revision == expected else { return }
            guard let loaded = try? await ListeningReviewCache.shared.load(input),
                  let data = try? await loaded.review.excludingFromReview(ReviewExclusions.decode(request.exclusions)),
                  !Task.isCancelled, sources.revision == expected else { return }
            displayedReview = DisplayedReview(exclusions: request.exclusions, data: data)
        }
        .task(id: visibleWorks.map(HomeGreetingCatalog.Snapshot.init)) {
            let inputs = HomeGreetingCatalog.Snapshot.unique(visibleWorks)
            let loaded = await HomeGreetingCatalog.shared.load(inputs, includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            information = loaded.information
        }
    }

    private var periodControls: some View {
        HStack(spacing: 10) {
            ForEach(ReviewGroup.allCases) { option in
                Button { groupSelection.wrappedValue = option } label: {
                    reviewTab(option)
                }.buttonStyle(.plain)
                    .accessibilityLabel("\(option.rawValue)收听回顾")
                    .accessibilityAddTraits(group == option ? .isSelected : [])
            }
        }.frame(maxWidth: .infinity)
    }

    private var dateControls: some View {
        HStack(spacing: 8) {
            Button { shiftDate(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("上一\(period.title)")
            Text(dateTitle).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            Button { shiftDate(1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("下一\(period.title)").disabled(!canMoveForward)
        }.padding(.horizontal, 10).padding(.vertical, 4).homeGlass(radius: 18)
    }

    private var heatmapRangeControls: some View {
        let calendar = ListeningHistory.calendar
        let startYear = calendar.component(.year, from: heatmapStart)
        let endYear = calendar.component(.year, from: heatmapEnd)
        let range = "\(startYear)年" + monthDay(heatmapStart) + " — "
            + (startYear == endYear ? "" : "\(endYear)年") + monthDay(heatmapEnd)
        return Button { showingHeatmapDate = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar").frame(width: 44, height: 44)
                Text(range).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                Image(systemName: "chevron.down").font(.caption2).frame(width: 44, height: 44)
            }.font(.subheadline.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .homeGlass(radius: 18)
        }.buttonStyle(.plain).accessibilityLabel("热力图范围，\(range)")
            .accessibilityHint("选择开始日期和结束日期")
    }

    @ViewBuilder private func reviewTab(_ option: ReviewGroup) -> some View {
        let selected = group == option
        let label = Text(option.rawValue).font(.subheadline.weight(selected ? .semibold : .medium))
            .foregroundStyle(theme.palette.primaryText)
            .frame(maxWidth: .infinity).frame(height: 44)
        if #available(iOS 26, *), !reduceTransparency {
            label.glassEffect(.regular.tint(selected ? theme.palette.accent.opacity(0.26) : .clear).interactive(), in: Capsule())
                .overlay { Capsule().strokeBorder(theme.palette.accent.opacity(selected ? 0.5 : 0.08), lineWidth: 1) }
        } else {
            label
                .background {
                    if reduceTransparency { Capsule().fill(theme.palette.surface) }
                    else { Capsule().fill(.ultraThinMaterial) }
                    Capsule().fill(theme.palette.accent.opacity(selected ? 0.22 : 0.04))
                }
                .overlay { Capsule().strokeBorder(theme.palette.accent.opacity(selected ? 0.5 : 0.12), lineWidth: 1) }
        }
    }

    @ViewBuilder private func championCard(_ champion: ListeningRank?) -> some View {
        if let champion, let work = visibleWorks.first(where: { champion.workIDs.contains($0.id) }) {
            let periodSeconds = champion.seconds
            Button {
                // 点击时固定资料快照，避免导航过渡中反复解析并重建目的页。
                championWork = work
                showingChampion = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    LocalArtwork(url: champion.cover)
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.20), location: 0),
                        .init(color: .clear, location: 0.4),
                        .init(color: .black.opacity(0.18), location: 0.55),
                        .init(color: .black.opacity(0.88), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "crown.fill")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(Color(red: 1, green: 0.86, blue: 0.55))
                        .padding(12)
                        .background(.ultraThinMaterial.opacity(0.8), in: Circle())
                        .padding(16)
                }
                .frame(height: 208).frame(maxWidth: .infinity)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(ListeningHistory.hoursMinutes(periodSeconds, compact: true))
                            .font(.system(.title, design: .rounded).weight(.medium)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(period == .all ? "累计收听" : "\(period.title)收听").font(.caption).foregroundStyle(theme.palette.secondaryText.opacity(0.8))
                    }
                    .foregroundStyle(theme.palette.primaryText.opacity(0.8))
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background((theme == .day ? theme.palette.backgroundTop : theme.palette.surface)
                        .opacity(reduceTransparency ? 1 : 0.62), in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.palette.border.opacity(0.4), lineWidth: 0.5) }
                    .padding(16)
                }
                .homeGlass(radius: 22, artwork: true)
                .clipShape(RoundedRectangle(cornerRadius: 22))
                // 封面的裁切只限制显示；点击边界也必须限定在卡片内。
                .contentShape(RoundedRectangle(cornerRadius: 22))
            }.buttonStyle(.plain)
                .accessibilityLabel("\(period.title)收听最多：\(work.displayTitle)，收听\(ListeningStatistics.time(periodSeconds))")
                .accessibilityHint("打开作品资料")
        } else {
            ReviewEmptyChampionCard(
                title: "等待收听冠军",
                message: reviewData?.hasListened == true
                    ? "这段时间还没有收听记录，换个周期看看吧。"
                    : "第一段收听开始后，这里会自动展示你的收听冠军。",
                symbol: "headphones")
        }
    }

    private func reviewMetrics(totals: [String: Double], total: Double) -> some View {
        let previous = ListeningHistory.interval(period, at: ListeningHistory.shifted(selectedDate, period: period, by: -1))
        let previousTotal = period == .all ? 0 : ListeningStatistics.total(totals, during: previous)
        let difference = total - previousTotal
        let days = interval.map { ListeningHistory.elapsedDays($0) } ?? totals.values.filter { $0 > 0 }.count
        let averageTotal = period == .all ? totals.values.reduce(0, +) : total
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            metric(period == .all ? "累计时长" : "总收听时长", value: ListeningHistory.hoursMinutes(total, compact: true), icon: "headphones")
            if period == .all {
                metric("收听天数", value: "\(days) 天", icon: "calendar")
            } else {
                metric("较\(period.previousTitle)", value: (difference > 0 ? "+" : (difference < 0 ? "−" : "")) + ListeningHistory.hoursMinutes(abs(difference), compact: true),
                       icon: difference > 0 ? "arrow.up.right" : (difference < 0 ? "arrow.down.right" : "minus"))
            }
            metric(period == .all ? "记录日均" : "日均时长", value: ListeningHistory.hoursMinutes(days > 0 ? averageTotal / Double(days) : 0, compact: true), icon: "sun.horizon")
        }
    }

    private func metric(_ title: String, value: String, icon: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.subheadline).foregroundStyle(theme.palette.accent)
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(title).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit).homeGlass(radius: 16)
        .accessibilityElement(children: .combine)
    }

    private var rankingOrderButton: some View {
        HomeRankingOrderButton(descending: $rankingDescending, title: "收听排行")
    }

    private func rankingCard(_ rankings: [ListeningRank]) -> some View {
        // 在行闭包外汇总一次，避免每行读取 count 时重新遍历全库音轨。
        // 榜单只展示排名；详情入口仅保留冠军卡。
        let entries = Array(rankings.prefix(8))
        let lastIndex = entries.count - 1
        return HomeSection(title: "收听排行", showsFlowers: false, accessory: { rankingOrderButton }) {
            VStack(spacing: HomeSectionMetrics.spacing) {
                Picker("榜单分类", selection: $kind) {
                    Text("作品").tag(RankingKind.works)
                    Text("社团").tag(RankingKind.circles)
                    Text("CV").tag(RankingKind.actors)
                }.pickerStyle(.segmented)
                VStack(spacing: 12) {
                    if entries.isEmpty {
                        Text(kind == .works ? "暂无作品收听排行" : "暂无\(kind == .actors ? "CV" : "社团")收听排行")
                            .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                            .frame(maxWidth: .infinity).padding(.vertical, 24)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            HStack(spacing: 12) {
                                HomeRankNumber(position: index + 1)
                                LocalArtwork(url: entry.cover, maximumPixels: 192).frame(width: 64, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(entry.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    Text(ListeningStatistics.time(entry.seconds)).font(.caption).foregroundStyle(theme.palette.secondaryText)
                                }
                                Spacer(minLength: 0)
                            }.padding(.vertical, 5)
                            .accessibilityElement(children: .combine)
                            if index < lastIndex { Divider().opacity(0.4) }
                        }
                    }
                }
            }
        }
    }

    private var dateTitle: String {
        let calendar = ListeningHistory.calendar
        let year = calendar.component(.year, from: selectedDate)
        let month = calendar.component(.month, from: selectedDate)
        return switch period {
        case .day: monthDay(selectedDate)
        case .week:
            if let interval { monthDay(interval.start) + " — " + monthDay(interval.end.addingTimeInterval(-1)) }
            else { "本周" }
        case .month: "\(year)年\(month)月"
        case .year: "\(year)年"
        case .all: "\(year)年" + monthDay(selectedDate)
        }
    }
    private func monthDay(_ date: Date) -> String {
        let calendar = ListeningHistory.calendar
        return "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }
    private var trendEndDate: Date {
        guard period == .month || period == .year, let interval else { return selectedDate }
        return min(Date(), interval.end.addingTimeInterval(-1))
    }
    private var canMoveForward: Bool {
        let next = ListeningHistory.shifted(selectedDate, period: period, by: 1)
        return (ListeningHistory.interval(period, at: next)?.start ?? next) <= Date()
    }
    private func shiftDate(_ offset: Int) {
        selectedDate = min(Date(), ListeningHistory.shifted(selectedDate, period: period, by: offset))
    }
}
