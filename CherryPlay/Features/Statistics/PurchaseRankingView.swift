import SwiftUI
import SwiftData

/// 本地消费排行榜，榜单与购买日历均引用原作品。
struct PurchaseRankingView: View {
    struct PreparedRecords {
        let sources: [HomeGreetingCatalog.Snapshot]
        let records: [PurchaseRecord]
        let failedIDs: Set<UUID>
    }

    @AppStorage(ReviewExclusions.purchaseKey) private var hiddenPurchases = ""
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @State private var prepared: PreparedRecords?
    @State private var category: LibraryCategory = .circles
    @State private var rankingDescending = true
    @State private var sort: PurchaseSort = .count
    @State private var period: ReviewPeriod = .all
    @State private var selectedDate = Date()
    @State private var showingCalendar = false
    @State private var showingHeatmapDate = false
    @State private var heatmapStart = ListeningHistory.calendar.date(byAdding: .month, value: -6, to: Date()) ?? Date()
    @State private var heatmapEnd = Date()
    @State private var trendMetric: PurchaseTrendMetric = .spending
    @State private var selectedChampion: PurchaseRank?
    init(period: ReviewPeriod = .all, sort: PurchaseSort = .count, category: LibraryCategory = .circles,
         prepared: PreparedRecords? = nil) {
        _period = State(initialValue: period)
        _sort = State(initialValue: sort)
        _category = State(initialValue: category)
        _prepared = State(initialValue: prepared)
    }
    private var group: ReviewPeriod {
        switch period {
        case .day, .week: .week
        case .month, .year: .year
        case .all: .all
        }
    }
    private var trendEndDate: Date {
        guard let interval = ListeningHistory.interval(period, at: selectedDate) else { return selectedDate }
        return min(Date(), interval.end.addingTimeInterval(-1))
    }
    var body: some View {
        let ids = Set(works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }.map(\.id))
            .subtracting(ReviewExclusions.decode(hiddenPurchases))
        let sources = works.map { HomeGreetingCatalog.Snapshot($0) }
        let visible = (prepared?.records ?? []).filter { ids.contains($0.id) }
        let failedCount = prepared?.failedIDs.intersection(ids).count ?? 0
        let selected = PurchaseStatistics.records(visible, during: ListeningHistory.interval(period, at: selectedDate))
        let totals = PurchaseStatistics.dailyTotals(visible)
        let entries = Array(PurchaseStatistics.ranking(selected, category: category, sort: sort, descending: rankingDescending).prefix(8))
        // 冠军独立于榜单升降序，复用本次已筛选的周期记录。
        let champion = PurchaseStatistics.ranking(selected, category: .actors, sort: .spending)
            .first { $0.pricedCount > 0 && $0.total > 0 }
        let lastIndex = entries.count - 1
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HomeSectionMetrics.spacing) {
                periodControls
                if period == .all { heatmapRangeControls }
                else { dateControls }
                if prepared == nil {
                    ProgressView("读取购买资料…").frame(maxWidth: .infinity)
                } else {
                    championCard(champion, emptyMessage: championEmptyMessage(selected: selected, visible: visible))
                    if period == .all {
                        PurchaseReviewHeatmap(startingAt: heatmapStart, endingAt: heatmapEnd, totals: totals)
                    } else {
                        PurchaseReviewChart(
                            dates: period == .year ? ListeningHistory.chartMonths(at: trendEndDate)
                                : ListeningHistory.chartDays(period, at: period == .month ? trendEndDate : selectedDate),
                            totals: totals, monthly: period == .year, comparison: comparisonText(selected: selected, visible: visible),
                            period: $period, metric: $trendMetric)
                    }
                    summary(selected)
                    let undated = visible.filter { $0.hasPurchase && $0.date == nil }.count
                    if undated > 0 {
                        Text("\(undated) 部未填购入日期")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    }
                    HomeSection(title: "消费排行", showsFlowers: false, accessory: { rankingOrderButton }) {
                        Picker("榜单分类", selection: $category) {
                            Text("社团").tag(LibraryCategory.circles)
                            Text("CV").tag(LibraryCategory.actors)
                        }.pickerStyle(.segmented)
                        Picker("排名依据", selection: $sort) {
                            ForEach(PurchaseSort.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented)
                        if entries.isEmpty {
                            ContentUnavailableView("暂无购买排行", systemImage: "chart.bar", description: Text("试试切换统计周期。"))
                        }
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            HStack(spacing: 12) {
                                HomeRankNumber(position: index + 1)
                                LocalArtwork(url: entry.cover, maximumPixels: 192).frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        .foregroundStyle(theme.palette.primaryText)
                                    purchaseUnit.amountLine(entry.pricedCount > 0 ? entry.total : nil, prefix: "\(entry.records.count) 部 · 花费 ", missing: "未填写")
                                    purchaseUnit.amountLine(entry.average, prefix: "均价 ", missing: "未填写")
                                }.font(.caption).foregroundStyle(theme.palette.secondaryText)
                                Spacer(minLength: 0)
                            }.padding(.vertical, 5)
                            .accessibilityElement(children: .combine)
                            if index < lastIndex { Divider().opacity(0.4) }
                        }
                    }
                    if failedCount > 0 {
                        Text("\(failedCount) 部作品的本地资料读取失败，本次未计入。退出后重新打开可重试。")
                            .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    }
                }
            }.padding(.horizontal, 20).padding(.vertical, HomeSectionMetrics.spacing).frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("消费回顾").font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingCalendar = true } label: {
                    Image(systemName: "calendar").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("购买日历")
            }
        }
        .sheet(isPresented: $showingCalendar) {
            PurchaseReviewCalendar(selectedDate: $selectedDate, totals: totals, records: visible, works: works)
        }
        .sheet(isPresented: $showingHeatmapDate) {
            LibraryNavigationStack {
                Form {
                    DatePicker("开始日期", selection: $heatmapStart, in: ...heatmapEnd, displayedComponents: .date)
                    DatePicker("结束日期", selection: $heatmapEnd, in: heatmapStart...Date(), displayedComponents: .date)
                }.environment(\.calendar, ListeningHistory.calendar)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .scrollContentBackground(.hidden).background { HomeAtmosphere() }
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
        .sheet(item: $selectedChampion) { entry in
            LibraryNavigationStack {
                LibraryView(importedWork: .constant(nil), categoryFilter: LibraryCategoryFilter(category: .actors, name: entry.name))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("返回回顾") { selectedChampion = nil } }
                    }
            }.presentationDetents([.large])
        }
        .task(id: sources) {
            if let prepared, prepared.sources == sources, prepared.failedIDs.isEmpty { return }
            let worker = Task.detached {
                var result: [PurchaseRecord] = []
                var failures: Set<UUID> = []
                for source in sources {
                    if Task.isCancelled { break }
                    do {
                        let overview = try WorkPresentation.overview(relativePath: source.directory, archivedData: source.archive)
                        result.append(PurchaseRecord(id: source.id, overview: overview, customCV: source.cv, customCVAliases: source.aliases))
                    }
                    catch { failures.insert(source.id) }
                }
                return (result, failures)
            }
            let loaded = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            prepared = PreparedRecords(sources: sources, records: loaded.0, failedIDs: loaded.1)
        }
    }

    private var periodControls: some View {
        HStack(spacing: 10) {
            ForEach([ReviewPeriod.week, .year, .all]) { option in
                Button { period = option } label: { periodTab(option) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(option.title)消费回顾")
                    .accessibilityAddTraits(group == option ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func periodTab(_ option: ReviewPeriod) -> some View {
        let selected = group == option
        let label = Text(option.title).font(.subheadline.weight(selected ? .semibold : .medium))
            .frame(maxWidth: .infinity).frame(minHeight: 44)
        if #available(iOS 26, *), !reduceTransparency {
            label.glassEffect(.regular.tint(selected ? theme.palette.accent.opacity(0.26) : .clear).interactive(), in: Capsule())
                .overlay { Capsule().strokeBorder(theme.palette.accent.opacity(selected ? 0.5 : 0.08), lineWidth: 1) }
        } else {
            label.background {
                if reduceTransparency { Capsule().fill(theme.palette.surface) }
                else { Capsule().fill(.ultraThinMaterial) }
                Capsule().fill(theme.palette.accent.opacity(selected ? 0.22 : 0.04))
            }.overlay { Capsule().strokeBorder(theme.palette.accent.opacity(selected ? 0.5 : 0.12), lineWidth: 1) }
        }
    }

    private var dateControls: some View {
        HStack(spacing: 8) {
            Button { shiftDate(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel("上一\(period.title)")
            Text(dateTitle).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            Button { shiftDate(1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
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
                Text(range).frame(maxWidth: .infinity).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.down").font(.caption2).frame(width: 44, height: 44)
            }.font(.subheadline.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 4).homeGlass(radius: 18)
                .contentShape(RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain).accessibilityLabel("消费热力图范围，\(range)")
            .accessibilityHint("选择开始日期和结束日期")
    }

    @ViewBuilder private func championCard(_ champion: PurchaseRank?, emptyMessage: String) -> some View {
        if let champion {
            Button { selectedChampion = champion } label: {
                ZStack(alignment: .topTrailing) {
                    LocalArtwork(url: champion.cover)
                    LinearGradient(colors: [.black.opacity(0.08), .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "crown.fill").font(.system(size: 23, weight: .medium))
                        .foregroundStyle(Color(red: 1, green: 0.86, blue: 0.55))
                        .padding(12).background(.ultraThinMaterial.opacity(0.8), in: Circle()).padding(16)
                }.frame(height: typeSize.isAccessibilitySize ? 300 : 208).frame(maxWidth: .infinity)
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(period.title)销冠 CV").font(.caption).foregroundStyle(theme.palette.secondaryText.opacity(0.8))
                            Text(champion.name).font(.system(.title2, design: .serif).weight(.semibold)).lineLimit(2)
                            purchaseUnit.amountLine(champion.total, suffix: " · \(champion.records.count) 部")
                                .font(.subheadline).monospacedDigit()
                            if champion.pricedCount < champion.records.count {
                                Text("\(champion.records.count - champion.pricedCount) 部未填购入价").font(.caption2)
                            }
                        }.foregroundStyle(theme.palette.primaryText.opacity(0.8))
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .background((theme == .day ? theme.palette.backgroundTop : theme.palette.surface)
                                .opacity(reduceTransparency ? 1 : 0.62), in: RoundedRectangle(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.palette.border.opacity(0.4), lineWidth: 0.5) }
                            .padding(16)
                    }.homeGlass(artwork: true).clipShape(RoundedRectangle(cornerRadius: 22))
                    .contentShape(RoundedRectangle(cornerRadius: 22))
            }.buttonStyle(.plain)
                .accessibilityLabel("\(period.title)消费最多的CV，\(champion.name)，\(purchaseUnit.money(champion.total))，查看CV作品")
        } else {
            ReviewEmptyChampionCard(title: "等待销冠 CV", message: emptyMessage, symbol: "bag")
        }
    }

    private func championEmptyMessage(selected: [PurchaseRecord], visible: [PurchaseRecord]) -> String {
        if selected.isEmpty {
            return visible.contains(where: \.hasPurchase)
                ? "这段时间没有购买记录，换个周期看看吧。"
                : "记录第一笔购入后，这里会自动展示你的销冠 CV。"
        }
        if selected.allSatisfy({ $0.price == nil }) { return "已有购买记录，填入购入价和 CV 资料后，销冠会自动出现。" }
        if selected.allSatisfy({ ($0.price ?? 0) == 0 }) { return "已有免费购买记录。有已记录的支出后，销冠会自动出现。" }
        return "已有消费记录，补充作品的 CV 资料后，这里会自动显示销冠。"
    }

    private func comparisonText(selected: [PurchaseRecord], visible: [PurchaseRecord]) -> SingleLineNumber {
        func line(_ text: String) -> SingleLineNumber { SingleLineNumber(full: text, compact: text) }
        let current = PurchaseStatistics.summary(selected)
        let previous = PurchaseStatistics.summary(PurchaseStatistics.records(visible,
            during: PurchaseStatistics.comparisonInterval(period, at: selectedDate)))
        let ongoing = (ListeningHistory.interval(period, at: selectedDate)?.end ?? .distantPast) > Date()
        let label = "较\(period.previousTitle)" + (ongoing && period != .day ? "同期" : "")
        if trendMetric == .count {
            guard current.count > 0 || previous.count > 0 else { return line("暂无可比较的购买记录") }
            let difference = current.count - previous.count
            return line(label + (difference == 0 ? " 持平" : (difference > 0 ? " ↑ " : " ↓ ") + "\(abs(difference)) 部"))
        }
        guard let currentAmount = current.amount, let previousAmount = previous.amount else { return line("补充购入价后，可比较花费变化") }
        guard current.count > 0 || previous.count > 0 else { return line("暂无可比较的消费记录") }
        let difference = currentAmount - previousAmount
        let prefix = current.missingPrices + previous.missingPrices > 0 ? "已填金额 · " : ""
        if difference == 0 { return line(prefix + label + " 持平") }
        return purchaseUnit.amountLine(abs(difference), prefix: prefix + label + (difference > 0 ? " ↑ " : " ↓ "))
    }

    private var canMoveForward: Bool {
        let next = ListeningHistory.shifted(selectedDate, period: period, by: 1)
        return (ListeningHistory.interval(period, at: next)?.start ?? next) <= Date()
    }

    private func shiftDate(_ offset: Int) {
        selectedDate = min(Date(), ListeningHistory.shifted(selectedDate, period: period, by: offset))
    }

    private var dateTitle: String {
        let calendar = ListeningHistory.calendar
        switch period {
        case .week:
            if let interval = ListeningHistory.interval(.week, at: selectedDate) {
                return monthDay(interval.start) + " — " + monthDay(interval.end.addingTimeInterval(-1))
            }
            return "本周"
        case .month: return "\(calendar.component(.year, from: selectedDate))年\(calendar.component(.month, from: selectedDate))月"
        case .year: return "\(calendar.component(.year, from: selectedDate))年"
        case .all: return "累计"
        case .day: return monthDay(selectedDate)
        }
    }

    private func monthDay(_ date: Date) -> String {
        let calendar = ListeningHistory.calendar
        return "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }

    private var rankingOrderButton: some View {
        HomeRankingOrderButton(descending: $rankingDescending, title: "消费排行")
    }

    private func summary(_ values: [PurchaseRecord]) -> some View {
        PurchaseSummaryCards(summary: PurchaseStatistics.summary(values),
                             amountTitle: period == .all ? "累计花费" : "总花费")
    }
}


/// 仅在选中日期的购入作品中按已填金额排行，其他作品仍可从下方打开。
struct PurchaseWorkRows: View {
    let records: [PurchaseRecord]
    let workByID: [UUID: Work]
    let date: Date
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    var body: some View {
        let rows = records.filter {
            guard let work = workByID[$0.id] else { return false }
            return !work.isDeleted && !work.isHidden && work.trashedAt == nil
        }.sorted {
            if $0.date != $1.date { return ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            return $0.id.uuidString < $1.id.uuidString
        }
        let ranked = rows.compactMap { record -> (record: PurchaseRecord, price: Decimal)? in
            guard let price = record.price else { return nil }
            return (record, price)
        }.sorted {
            if $0.price != $1.price { return $0.price > $1.price }
            return $0.record.id.uuidString < $1.record.id.uuidString
        }.prefix(3)
        let rankedIDs = Set(ranked.map { $0.record.id })
        let remaining = rows.filter { !rankedIDs.contains($0.id) }
        if !ranked.isEmpty {
            HomeSection(title: "当日消费前三", showsFlowers: false, titleStyle: .title3, accessory: {
                Text(date.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN"))))
                    .foregroundStyle(theme.palette.secondaryText)
            }) {
                ReviewCalendarPodium(entries: ranked.compactMap { item in
                    guard let work = workByID[item.record.id] else { return nil }
                    return .init(name: work.displayTitle, value: purchaseUnit.money(item.price),
                                 cover: item.record.info.cover, workID: work.id,
                                 compactValue: purchaseUnit.compactMoney(item.price))
                })
            }
        }
        if !remaining.isEmpty {
            HomeSection(title: ranked.isEmpty ? "当日购入" : "其他购入", showsFlowers: false, titleStyle: .title3,
                        accessory: { EmptyView() }) {
                workList(remaining)
            }
        }
    }

    private func workList(_ rows: [PurchaseRecord]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { record in
                if let work = workByID[record.id] {
                    NavigationLink(value: LibraryRoute.work(work.id)) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(work.displayTitle).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.palette.primaryText)
                                    .lineLimit(2).truncationMode(.tail).multilineTextAlignment(.leading)
                                Text(record.info.circle.isEmpty ? "社团未填写" : record.info.circle)
                                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                                    .lineLimit(1).truncationMode(.tail)
                                purchaseUnit.amountLine(record.price,
                                                        prefix: "\(record.date.map { ListeningHistory.key($0) } ?? "购买日期未填写") · ",
                                                        missing: "未填写")
                                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption)
                                .foregroundStyle(theme.palette.secondaryText).accessibilityHidden(true)
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.top, record.id == rows.first?.id ? 0 : 10)
                            .padding(.bottom, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if record.id != rows.last?.id { Divider().opacity(0.4) }
                }
            }
        }
    }
}
