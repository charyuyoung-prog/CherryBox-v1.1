import SwiftUI
import Observation

/// 将音轨观察限制在统计卡片内，播放记录变化不重建整页筛选、排序和加载签名。
struct LibraryAuthorStatistics: View {
    let works: [Work]
    let information: [UUID: LibraryWorkInfo]
    @Environment(\.appTheme) private var theme
    @Binding var showingAuthorStatistics: Bool
    @Binding var showingAuthorSpending: Bool

    @State private var totals = AuthorListeningTotals()
    @State private var listeningSummary: ListeningSummary?
    @State private var completedRequest: ListeningRequest?

    private struct ListeningRequest: Equatable {
        let ids: [UUID]
        let revision: Int
    }

    private var purchaseSummary: PurchaseDaySummary {
        var summary = PurchaseDaySummary()
        var seen = Set<UUID>()
        // 搜索、分页和最爱筛选不改变当前作者的统计口径。
        for work in works where seen.insert(work.id).inserted {
            guard let info = information[work.id], info.purchased != nil || info.price != nil else { continue }
            summary.count += 1
            if let price = info.price {
                summary.pricedCount += 1
                summary.spending += price
            }
        }
        return summary
    }

    var body: some View {
        let request = showingAuthorStatistics && !showingAuthorSpending
            ? ListeningRequest(ids: works.map(\.id), revision: totals.revision) : nil
        VStack(alignment: .leading, spacing: 10) {
            Button { showingAuthorStatistics.toggle() } label: {
                HStack {
                    Text(showingAuthorSpending ? "消费统计" : "收听统计").font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: showingAuthorStatistics ? "chevron.up" : "chevron.down")
                        .font(.caption)
                }.foregroundStyle(theme.palette.primaryText).frame(minHeight: 44)
                    .contentShape(Rectangle()).padding(.vertical, -10)
            }.buttonStyle(.plain)
                .accessibilityLabel(showingAuthorStatistics ? "收起作者统计" : "展开作者统计")
            if showingAuthorStatistics {
                Picker("作者统计类型", selection: $showingAuthorSpending) {
                    Text("收听统计").tag(false)
                    Text("消费统计").tag(true)
                }.pickerStyle(.segmented)
                if showingAuthorSpending {
                    PurchaseSummaryCards(summary: purchaseSummary, usesGlass: false)
                } else if let listeningSummary, completedRequest?.ids == request?.ids {
                    ListeningSummaryCards(summary: listeningSummary, usesGlass: false)
                } else {
                    ProgressView("汇总收听记录…").frame(maxWidth: .infinity)
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .homeGlass(radius: 20, showsFlowers: false)
            // 顶层卡片保留收听结果，切换统计类型时不会销毁摘要或重读音轨。
            .task(id: request) {
                guard let request, request != completedRequest else { return }
                await loadListeningSummary(request)
            }
    }

    /// SwiftData 仍在主线程读取，每部作品之间让出执行。
    private func loadListeningSummary(_ request: ListeningRequest) async {
        let trace = PerformanceTrace.begin(.authorSummary, count: works.count)
        defer { trace.end() }
        totals.retain(Set(request.ids))
        var seen = Set<UUID>()
        var seconds = 0.0, workCount = 0, trackCount = 0, recordedWorks = 0, recordedTracks = 0
        for work in works where seen.insert(work.id).inserted {
            guard !Task.isCancelled else { return }
            let part = totals.summary(for: work)
            seconds += part.seconds; workCount += part.workCount; trackCount += part.trackCount
            recordedWorks += part.recordedWorks; recordedTracks += part.recordedTracks
            await Task.yield()
        }
        guard !Task.isCancelled, totals.revision == request.revision else { return }
        listeningSummary = ListeningSummary(seconds: seconds, workCount: workCount, trackCount: trackCount,
                                            recordedWorks: recordedWorks, recordedTracks: recordedTracks)
        completedRequest = request
    }
}

/// 每部作品保留一份统计和一次观察；未失效的作品复用结果，失效后仍分批重读。
@MainActor @Observable private final class AuthorListeningTotals {
    private(set) var revision = 0
    @ObservationIgnored private var parts: [UUID: ListeningSummary] = [:]

    func retain(_ ids: Set<UUID>) {
        parts = parts.filter { ids.contains($0.key) }
    }

    func summary(for work: Work) -> ListeningSummary {
        let id = work.id
        if let cached = parts[id] { return cached }
        let result = withObservationTracking {
            ListeningStatistics.summary([work])
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.parts.removeValue(forKey: id) != nil else { return }
                self.revision += 1
            }
        }
        parts[id] = result
        return result
    }
}
