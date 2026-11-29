import SwiftUI
import SwiftData

/// 索引只使用传入的作品范围；筛选、计数和进入详情沿用同一范围。
struct LibraryCategoryBrowser: View {
    let category: LibraryCategory
    let works: [Work]
    let information: [UUID: LibraryWorkInfo]
    let query: String
    var mode: LibraryDisplayMode = .list
    var sort: LibrarySort = .title
    var descending = false
    var randomSeed: UInt64 = 42
    var onPageChange: () -> Void = {}
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @AppStorage(CategoryCoverPreferences.key) private var covers = ""
    @State private var currentPage = 1
    @State private var preparedListening = PreparedListening()
    private var pageSize: Int { BrowsePageSettings.normalized(itemsPerPage) }

    private struct Entry {
        let filter: LibraryCategoryFilter
        var name: String { filter.name }
        let count: Int
        let cover: URL?
        let imported: Date?
        let listened: Date?
        let released: Date?
        let purchased: Date?
        let seconds: Double
        let spending: PurchaseDaySummary
    }

    private var entries: [Entry] {
        let trace = PerformanceTrace.begin(.categoryPrepare, count: works.count)
        defer { trace.end() }
        let selectedCovers = CategoryCoverPreferences.read(covers)
        var groups: [LibraryCategoryFilter: [Work]] = [:]
        // 同一作者的关联作品按 ID 去重；隐藏作品不计入当前显示范围。
        var seen = Set<UUID>()
        let recentWorks = works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil && seen.insert($0.id).inserted }.sorted {
            if $0.importedAt == $1.importedAt { return $0.id.uuidString < $1.id.uuidString }
            return $0.importedAt > $1.importedAt
        }
        for work in recentWorks {
            for filter in information[work.id]?.categoryFilters(for: category) ?? [] {
                groups[filter, default: []].append(work)
            }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchingGroups = groups.filter { needle.isEmpty || $0.key.name.localizedStandardContains(needle) }
        // 只有所选排序需要时读取音轨；同一作品出演多个 CV 也只汇总一次。
        let secondsByWork = sort == .totalListening ? preparedListening.values.mapValues(\.seconds) : [:]
        let listenedByWork = sort == .listened ? preparedListening.values.compactMapValues(\.lastListened) : [:]
        return matchingGroups.map { filter, related -> Entry in
            var spending = PurchaseDaySummary()
            for work in related where sort == .totalSpending {
                guard let info = information[work.id], info.purchased != nil || info.price != nil else { continue }
                spending.count += 1
                if let price = info.price { spending.pricedCount += 1; spending.spending += price }
            }
            return Entry(filter: filter, count: related.count,
                         cover: selectedCovers[CategoryCoverPreferences.identity(category, filter.coverName)]
                            .flatMap { id in related.first { $0.id == id }.flatMap { information[$0.id]?.cover } }
                            ?? related.compactMap { information[$0.id]?.cover }.first,
                         imported: related.map(\.importedAt).max(),
                         listened: related.compactMap { listenedByWork[$0.id] }.max(),
                         released: related.compactMap { information[$0.id]?.released }.max(),
                         purchased: related.compactMap { information[$0.id]?.purchased }.max(),
                         seconds: related.reduce(0) { $0 + (secondsByWork[$1.id] ?? 0) }, spending: spending)
        }.sorted { left, right in
            if sort == .random {
                let lhs = LibrarySort.randomRank(left.name, seed: randomSeed)
                let rhs = LibrarySort.randomRank(right.name, seed: randomSeed)
                return lhs == rhs ? left.name < right.name : lhs < rhs
            }
            if sort == .totalListening, left.seconds != right.seconds {
                return descending ? left.seconds > right.seconds : left.seconds < right.seconds
            }
            if sort == .totalSpending {
                let lhs = left.spending.amount, rhs = right.spending.amount
                if (lhs != nil) != (rhs != nil) { return lhs != nil }
                if let lhs, let rhs, lhs != rhs { return descending ? lhs > rhs : lhs < rhs }
            }
            if sort != .title {
                let lhs = date(left), rhs = date(right)
                if (lhs != nil) != (rhs != nil) { return lhs != nil }
                if let lhs, let rhs, lhs != rhs { return descending ? lhs > rhs : lhs < rhs }
            }
            let comparison = left.name.localizedStandardCompare(right.name)
            if comparison == .orderedSame { return left.name < right.name }
            return comparison == (descending ? .orderedDescending : .orderedAscending)
        }
    }

    private func date(_ entry: Entry) -> Date? {
        switch sort {
        case .imported: entry.imported
        case .listened: entry.listened
        case .released: entry.released
        case .purchased: entry.purchased
        default: nil
        }
    }

    var body: some View {
        // 读取偏好以便切换 free talk 后即时刷新累计收听。
        let results = entries
        let pageCount = max(1, (results.count + pageSize - 1) / pageSize)
        let page = min(max(1, currentPage), pageCount)
        let pageEntries = Array(results.dropFirst((page - 1) * pageSize).prefix(pageSize))
        VStack(alignment: .leading, spacing: 12) {
            if results.isEmpty {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView {
                        Label("暂无\(category.title)资料", systemImage: category == .actors ? "person.2" : "building.2")
                            .foregroundStyle(theme.palette.primaryText)
                    } description: {
                        Text("作品信息未填写\(category == .actors ? "声优" : "社团")")
                            .foregroundStyle(theme.palette.secondaryText)
                    }
                } else { ContentUnavailableView.search(text: query) }
            } else {
                if mode == .list {
                    LazyVStack(spacing: 12) {
                        ForEach(pageEntries, id: \.filter) { entry in entryLink(entry) }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: mode == .compact ? 3 : 2), spacing: 16) {
                        ForEach(pageEntries, id: \.filter) { entry in entryLink(entry) }
                    }
                }
                BrowsePager(page: $currentPage, count: pageCount, topSpacing: 0)
            }
        }
        .browsePageTransition(page: currentPage, returnToTop: onPageChange)
        .prepareListening(preparedListening, works: sort == .totalListening || sort == .listened ? works : [])
        .onChange(of: category) { currentPage = 1 }
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .onChange(of: query) { currentPage = 1 }
        .onChange(of: sort) { currentPage = 1 }
        .onChange(of: descending) { currentPage = 1 }
        .onChange(of: randomSeed) { currentPage = 1 }
        .onChange(of: works.map(\.id)) { currentPage = 1 }
    }

    private func entryLink(_ entry: Entry) -> some View {
        NavigationLink(value: LibraryRoute.category(entry.filter)) {
            Group {
                if mode == .list {
                    entryWords(entry)
                        .padding(.leading, 104).padding(.trailing, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .background {
                            GeometryReader { geometry in
                                LocalArtwork(url: entry.cover).frame(width: 100, height: geometry.size.height)
                                    .mask {
                                        LinearGradient(stops: [
                                            .init(color: .white, location: 0),
                                            .init(color: .white, location: 0.47),
                                            .init(color: .white.opacity(0.45), location: 0.70),
                                            .init(color: .clear, location: 0.90),
                                            .init(color: .clear, location: 1)
                                        ], startPoint: .leading, endPoint: .trailing)
                                    }.offset(x: -4).accessibilityHidden(true)
                            }
                        }
                        .homeGlass(radius: 18, showsFlowers: false)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                } else {
                    LibrarySeparatedCard(cover: entry.cover, title: entry.name,
                                         subtitle: "\(entry.count) 部作品", compact: mode == .compact,
                                         statistics: statistics(entry), spendingLine: spendingLine(entry))
                }
            }
        }.buttonStyle(.plain)
    }

    private func entryWords(_ entry: Entry) -> some View {
        VStack(alignment: mode == .list ? .leading : .center, spacing: mode == .compact ? 3 : 4) {
            if mode == .grid {
                Text(entry.name).font(.system(.subheadline, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText)
                    .lineLimit(1, reservesSpace: true).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else {
                singleLine(entry.name, font: .system(mode == .compact ? .caption : .subheadline, design: .serif).weight(.semibold))
            }
            Text("\(entry.count) 部作品").font(.caption2)
                .foregroundStyle(theme.palette.secondaryText).lineLimit(1)
            spendingLine(entry)?.font(.caption2).foregroundStyle(theme.palette.secondaryText)
            ForEach(statistics(entry), id: \.self) { text in
                Text(text).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: mode == .list ? .leading : .center)
    }

    private func spendingLine(_ entry: Entry) -> SingleLineNumber? {
        guard sort == .totalSpending else { return nil }
        return purchaseUnit.amountLine(entry.spending.amount, prefix: "消费 ")
    }

    private func statistics(_ entry: Entry) -> [String] {
        var lines: [String] = []
        if sort == .totalListening { lines.append("收听 \(ListeningStatistics.time(entry.seconds))") }
        if sort == .totalSpending && entry.spending.missingPrices > 0 {
            lines.append("\(entry.spending.missingPrices) 部未填价")
        }
        return lines
    }

    private func singleLine(_ text: String, font: Font) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(text).font(font).foregroundStyle(theme.palette.primaryText).lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: mode == .list ? .leading : .center)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(font).foregroundStyle(theme.palette.primaryText)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }.accessibilityElement(children: .ignore).accessibilityLabel(text)
        }
    }

}
