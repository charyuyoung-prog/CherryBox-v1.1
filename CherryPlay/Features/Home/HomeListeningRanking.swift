import SwiftUI

/// 首页收听榜只观察自己的记录；日期解析在后台完成，分钟刷新和外观变化复用汇总。
struct HomeListeningRanking<Row: View, Spending: View>: View {
    let works: [Work]
    let information: [UUID: LibraryWorkInfo]
    let interval: DateInterval?
    let showsSpending: Bool
    @ViewBuilder let spending: () -> Spending
    @ViewBuilder let row: (Int, ListeningRank, Work) -> Row
    @Environment(\.appTheme) private var theme
    @State private var sources = ListeningReviewSources()
    @State private var review: ListeningReviewData?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsSpending { spending() }
            else { listening }
        }
        // 榜单切换只替换展示内容，继续保留已经汇总的本周收听数据。
        .task(id: ListeningReviewSources.Request(ids: works.map(\.id), revision: sources.revision)) {
            let trace = PerformanceTrace.begin(.homeListeningSummary, count: works.count)
            defer { trace.end() }
            let expected = sources.revision
            guard let input = await sources.snapshot(works), !Task.isCancelled,
                  sources.revision == expected else { return }
            guard let loaded = try? await ListeningReviewCache.shared.load(input),
                  !Task.isCancelled, sources.revision == expected else { return }
            review = loaded.review
        }
    }

    private var listening: some View {
        let values = review?.secondsByWork(during: interval) ?? [:]
        let ranks = Array(ListeningStatistics.ranking(works, information: information, kind: .works,
                                                     during: interval, secondsByWork: values).prefix(3))
        return VStack(alignment: .leading, spacing: 12) {
            if review == nil {
                ProgressView("汇总收听记录…").frame(maxWidth: .infinity)
            } else if ranks.isEmpty {
                Text("本周的陪伴，会在这里留下记录。")
                    .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            }
            ForEach(Array(ranks.enumerated()), id: \.element.id) { index, rank in
                if let work = works.first(where: { rank.workIDs.contains($0.id) }) {
                    row(index + 1, rank, work)
                }
            }
        }
    }
}
