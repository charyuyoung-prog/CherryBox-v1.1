import SwiftUI
import SwiftData
import UIKit
import Photos
import ImageIO

struct MonthlyListeningSummary: View {
    private enum Kind: String {
        case listening = "收听总结"
        case purchase = "消费总结"
    }

    @State private var kind: Kind?
    @State private var purchase: PurchaseReport?
    @AppStorage(ReviewExclusions.purchaseKey) private var purchaseExclusions = ""
    @AppStorage(PurchaseUnit.storageKey) private var purchaseUnitCode = "pt"

    let onClose: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReviewExclusions.listeningKey) private var exclusions = ""
    @Environment(\.modelContext) private var modelContext
    @State private var posterWidth: CGFloat = 390
    @State private var posterHeight: CGFloat = 740
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @State private var page: Page = .overview
    @State private var prepared: PreparedSummary?
    @State private var loadFailed = false
    @State private var selectedMonth: Date?
    @State private var pickerYear = ListeningHistory.calendar.component(.year, from: Self.latestCompletedMonth)
    @State private var pickerMonth = ListeningHistory.calendar.component(.month, from: Self.latestCompletedMonth)
    @State private var shareImage: ShareImage?
    @State private var exportFailed = false
    @State private var showingExport = false
    @State private var savingPhoto = false
    @State private var photoMessage: String?

    private enum Page: Hashable {
        case overview, works, voices, circles, characters, unheard, deals, purchaseListening, budget
    }

    private nonisolated struct RankedItem: Identifiable, Sendable {
        let id: String
        let name: String
        let minutes: String
        var cover: CGImage?
        var listeningDetail: String?
        var barFraction: Double = 0
        var actor: String?
        var silhouette: String?
    }

    private struct SpendingGroup: Identifiable {
        let id: String
        let name: String
        var amount: Decimal = 0
        var count = 0
        var pricedCount = 0
        var ticketTotal: Decimal = 0
    }

    private struct PricedWork {
        let record: PurchaseRecord
        let price: Decimal
    }

    private struct DiscountedWork {
        let purchase: PricedWork
        let original: Decimal
        var savedRate: Decimal { (original - purchase.price) / original }
    }

    private struct PurchaseReport {
        let date: Date
        let summary: PurchaseDaySummary
        let comparison: String
        let bars: [Double]
        let voices: [SpendingGroup]
        let ranking: [RankedItem]
        let circleRanking: [RankedItem]
        let calendarPicks: [RankedItem]
        let budgetPicks: [RankedItem]
        let budgetCount: Int
        let biggestSavings: [RankedItem]
        let highestPrices: [RankedItem]
        let mostListened: [RankedItem]
        let leastListened: [RankedItem]
        let unheardCount: Int
        let savings: Decimal?
        let unit: PurchaseUnit
    }

    private var pages: [Page] { kind == .purchase ? [.overview, .voices, .circles, .budget, .deals, .purchaseListening] : [.overview, .works, .voices, .circles, .characters, .unheard] }

    private struct PreparedSummary {
        let date: Date
        let month: Month
        let covers: [String: CGImage]
        let grid: (days: [Date?], weekdays: [String])
        let bars: [Double]
        let duration: String
        let longest: String
        let average: String
        let workRanking: [RankedItem]
        let voiceRanking: [RankedItem]
        let circleRanking: [RankedItem]
        let characterRanking: [RankedItem]
        let unheard: [RankedItem]
        let unheardCount: Int
    }


    private struct ShareImage: Identifiable {
        let id = UUID()
        let images: [UIImage]
    }

    private struct Request: Equatable {
        let month: Date
        let exclusions: String
    }

    private nonisolated struct Month: Sendable {
        var seconds = 0.0
        var daily: [String: Double] = [:]
        var longestSeconds = 0.0

        static func duration(_ seconds: Double) -> String {
            if seconds == 0 { return "0 分钟" }
            if seconds < 60 { return "不到 1 分钟" }
            let minutes = Int(min(seconds / 60, Double(Int32.max)))
            return minutes < 60 ? "\(minutes) 分钟" : "\(minutes / 60) 小时 \(minutes % 60) 分钟"
        }
    }

    private var calendar: Calendar { ListeningHistory.calendar }
    private static var latestCompletedMonth: Date {
        let calendar = ListeningHistory.calendar
        let start = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
        return calendar.date(byAdding: .month, value: -1, to: start) ?? start
    }

    @ViewBuilder var body: some View {
        let request = selectedMonth.map {
            Request(month: $0, exclusions: kind == .purchase ? purchaseExclusions : exclusions)
        }
        let readyDate = kind == .purchase ? purchase?.date : prepared?.date
        let isReady = selectedMonth != nil && readyDate == selectedMonth
        ZStack {
            if !isReady {
                Color.black.opacity(theme == .day ? 0.20 : 0.42)
                    .ignoresSafeArea()
                    .onTapGesture { if selectedMonth == nil { onClose() } }
                    .accessibilityHidden(true)
                if kind == nil {
                    VStack(spacing: 12) {
                        Text("月度总结").font(.headline)
                        HStack(spacing: 12) {
                            summaryKindButton(.listening, icon: "headphones")
                            summaryKindButton(.purchase, icon: "bag")
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 320)
                    .background(panelTint, in: RoundedRectangle(cornerRadius: 24))
                    .padding(.horizontal, 24)
                } else if selectedMonth == nil {
                    monthPicker
                } else {
                    VStack(spacing: 16) {
                        if loadFailed {
                            Text("记录读取失败")
                        } else {
                            ProgressView("正在生成\(kind?.rawValue ?? "总结")")
                        }
                        Button(loadFailed ? "返回选月" : "取消并返回选月", action: returnToMonthPicker)
                    }
                    .padding(24)
                    .foregroundStyle(theme.palette.primaryText)
                    .background(panelTint, in: RoundedRectangle(cornerRadius: 24))
                    .padding(.horizontal, 24)
                }
            } else {
                Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(.isModal)
        .task(id: request) {
            guard let request, readyDate != request.month else { return }
            if kind == .purchase { await generatePurchase(request) }
            else { await generateMonth(request) }
        }
        .sheet(isPresented: Binding(get: { isReady }, set: { if !$0 { onClose() } })) {
            LibraryNavigationStack {
                Group {
                    if let month = selectedMonth, isReady {
                        GeometryReader { viewport in
                            let width = min(viewport.size.width, 540)
                            let height = viewport.size.height
                            TabView(selection: $page) {
                                ForEach(pages, id: \.self) { item in
                                    reportPage(item, date: month, exporting: false, height: height)
                                        .frame(width: width)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                        .clipped()
                                        .tag(item)
                                }
                            }
                            .tabViewStyle(.page(indexDisplayMode: .never))
                            .background { recordBackdrop(exporting: false) }
                            .overlay(alignment: .top) {
                                pageProgress(page)
                                    .padding(.horizontal, 20)
                                    .frame(width: width)
                                    .padding(.top, 17)
                                    .allowsHitTesting(false)
                            }
                            .onChange(of: CGSize(width: width, height: height), initial: true) { _, size in
                                if size.width > 0 && size.height > 0 {
                                    posterWidth = size.width
                                    posterHeight = size.height
                                }
                            }
                        }
                        .ignoresSafeArea(.container, edges: .bottom)
                        .background { MonthlySummaryAtmosphere(exporting: false).ignoresSafeArea() }
                    }
                }
                .foregroundStyle(theme.palette.primaryText)
                .navigationTitle(kind == .purchase ? "月度消费总结" : "月度收听总结")
                .navigationBarTitleDisplayMode(.inline)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .interactiveDismissDisabled()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", action: onClose)
                    }
                    if isReady {
                        ToolbarItemGroup(placement: .primaryAction) {
                            Button { showingExport = true } label: {
                                Label("导出全部页面", systemImage: "square.and.arrow.up")
                            }
                            .disabled(savingPhoto)
                        }
                    }
                }
                .sheet(item: $shareImage) { item in MonthlySummaryShareSheet(images: item.images) }
                .alert("图片生成失败", isPresented: $exportFailed) { Button("好", role: .cancel) {} }
                .confirmationDialog("导出全部页面", isPresented: $showingExport, titleVisibility: .visible) {
                    Button("全部保存到相册") { exportPosters(toPhotos: true) }
                    Button("分享全部图片") { exportPosters(toPhotos: false) }
                    Button("保存隐私版到相册") { exportPosters(toPhotos: true, privacyVersion: true) }
                    Button("分享隐私版") { exportPosters(toPhotos: false, privacyVersion: true) }
                }
                .alert("相册", isPresented: Binding(get: { photoMessage != nil }, set: { if !$0 { photoMessage = nil } })) {
                    Button("好", role: .cancel) {}
                } message: { Text(photoMessage ?? "") }

            }
        }
    }

    private func returnToMonthPicker() {
        selectedMonth = nil
        page = .overview
        prepared = nil
        purchase = nil
        loadFailed = false
    }

    private func summaryKindButton(_ option: Kind, icon: String) -> some View {
        Button {
            kind = option
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title3)
                Text(option.rawValue).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(theme.palette.primaryText)
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(rankingListTint, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var monthPicker: some View {
        let latestMonth = Self.latestCompletedMonth
        let latestYear = calendar.component(.year, from: latestMonth)
        let lastMonth = pickerYear == latestYear ? calendar.component(.month, from: latestMonth) : 12
        let date = calendar.date(from: DateComponents(year: pickerYear, month: pickerMonth))
        return VStack(spacing: 12) {
            Text("选择月份").font(.headline)

            HStack(spacing: 0) {
                Picker("年份", selection: $pickerYear) {
                    ForEach(1900...latestYear, id: \.self) { year in
                        Text(String(year) + " 年").tag(year)
                    }
                }
                Picker("月份", selection: $pickerMonth) {
                    ForEach(1...lastMonth, id: \.self) { month in
                        Text("\(month) 月").tag(month)
                    }
                }
            }
            .onChange(of: lastMonth) { _, limit in pickerMonth = min(pickerMonth, limit) }
            .pickerStyle(.wheel)
            .frame(height: 135)
            .clipped()
            Button {
                guard let date, date <= latestMonth else { return }
                loadFailed = false
                selectedMonth = date
            } label: {
                Text("查看总结").font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme == .day ? Color(red: 0.43, green: 0.18, blue: 0.30) : theme.palette.primaryText)
                    .padding(.horizontal, 17)
                    .frame(height: 32)
                    .background(theme == .day ? Color(red: 0.98, green: 0.87, blue: 0.92)
                                : Color(red: 0.30, green: 0.27, blue: 0.47), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(date.map { $0 > latestMonth } == true ? 0.52 : 1)
            .disabled(date.map { $0 > latestMonth } ?? true)
            Button("返回") { kind = nil }.font(.footnote)
        }
        .padding(20)
        .frame(maxWidth: 320)
        .background(panelTint, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 24)
    }

    private func poster(_ date: Date, exporting: Bool, minimumHeight: CGFloat = 0) -> some View {
        let summary = prepared?.date == date ? prepared : nil
        let selectedSummary = summary?.month
        let month = selectedSummary.flatMap { $0.daily.isEmpty ? nil : $0 }
        let title = "\(calendar.component(.year, from: date).formatted(.number.grouping(.never))) 年 \(calendar.component(.month, from: date)) 月"
        let headlineSize: CGFloat = exporting ? 18 : 19
        let monthText = highlightedMonth(title, size: headlineSize)
        let currentCovers = prepared?.date == date ? (prepared?.covers ?? [:]) : [:]
        let modules = VStack(alignment: .leading, spacing: 18) {
            if exporting {
                HStack(spacing: 8) {
                    Image("CherryBoxShareMark").resizable().scaledToFit()
                        .frame(width: 25, height: 25)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                    Text("CherryBox").font(.system(.subheadline, design: .rounded).weight(.semibold))
                }
            } else {
                Color.clear.frame(height: 14).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 19) {
                if let month {
                    let duration = Text(summary?.duration ?? "—").bold().foregroundColor(theme.palette.primaryText)
                    let days = Text("\(month.daily.count) 天").bold().foregroundColor(theme.palette.primaryText)
                    Text("\(monthText)\n你收听了 \(duration)\n有声陪伴了 \(days)")
                        .foregroundStyle(theme.palette.secondaryText)
                        .font(.system(size: headlineSize)).lineSpacing(10).fixedSize(horizontal: false, vertical: true)
                    dailyBars(summary?.bars ?? [])
                } else if loadFailed {
                    Text("记录读取失败").font(.system(size: 18)).fixedSize(horizontal: false, vertical: true)
                    dailyBars(summary?.bars ?? [])
                } else if selectedSummary == nil {
                    Text("正在读取收听记录").font(.system(size: 18)).fixedSize(horizontal: false, vertical: true)
                    dailyBars(summary?.bars ?? [])
                } else {
                    Text("\(monthText)\n这个月还没有收听记录").font(.system(size: headlineSize)).lineSpacing(10).fixedSize(horizontal: false, vertical: true)
                    dailyBars(summary?.bars ?? [])
                }
            }
            .modifier(MonthlyMarkerStyle(color: markerColor))
            .padding(.horizontal, 16)
            .padding(.vertical, theme == .day ? 23 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 20)
                    .fill(summaryTint)
                    .opacity(theme == .day ? 0.78 : 1)
                    .shadow(color: theme == .day ? Color(red: 0.68, green: 0.33, blue: 0.49).opacity(0.10) : .clear,
                            radius: 10, x: 0, y: 4)
            }
            .overlay {
                if theme != .day {
                    RoundedRectangle(cornerRadius: 20).strokeBorder(theme.palette.accent.opacity(0.22), lineWidth: 1)
                }
            }

            Group {
                HStack(alignment: .top, spacing: 14) {
                    metric("最长收听", value: summary?.longest ?? "—")
                    metric("平均每天", value: summary?.average ?? "—")
                }
                if let summary {
                    calendarCard(summary.grid, daily: summary.month.daily, covers: currentCovers)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 22)
                        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 20))
                }
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        return modules.frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func recordBackdrop(exporting: Bool) -> some View {
        GeometryReader { geometry in
            let diameter = min(geometry.size.width, 540)
            liquidRecord(exporting: exporting, diameter: diameter)
                .position(x: geometry.size.width / 2, y: geometry.size.height - (diameter / 2 + 32) / 2)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func reportPage(_ item: Page, date: Date, exporting: Bool, height: CGFloat) -> some View {
        Group {
            switch item {
            case .overview:
                if let purchase, kind == .purchase {
                    purchasePoster(purchase, exporting: exporting, height: height)
                } else {
                    poster(date, exporting: exporting, minimumHeight: height)
                }
            case .works, .voices, .circles, .characters: rankingPoster(item, date: date, exporting: exporting, height: height)
            case .deals, .purchaseListening:
                if let purchase { purchaseWorksPoster(item, report: purchase, exporting: exporting, height: height) }
            case .budget:
                if let purchase {
                    coverGalleryPoster("本月鸡蛋", subtitle: "\(purchase.budgetCount) 部 · <500 \(purchase.unit.code)",
                                       entries: purchase.budgetPicks, total: purchase.budgetCount,
                                       emptyText: "本月没有符合条件的作品", exporting: exporting)
                }
            case .unheard:
                let total = prepared?.unheardCount ?? 0
                coverGalleryPoster("待听故事", subtitle: "\(total) 部未听",
                                   entries: prepared?.unheard ?? [], total: total,
                                   emptyText: "本月购入且本月未听的作品为 0 部", exporting: exporting)
            }
        }
        .frame(height: height, alignment: .topLeading)
        .clipped()
        .background {
            if exporting {
                recordBackdrop(exporting: true)
                    .background { MonthlySummaryAtmosphere(exporting: true) }
            }
        }
    }

    private func pageProgress(_ item: Page) -> some View {
        HStack(spacing: 5) {
            ForEach(pages, id: \.self) { marker in
                Capsule().fill(theme.palette.accent.opacity(marker == item ? 0.86 : 0.24)).frame(height: 2)
            }
        }
        .padding(.bottom, 12)
        .accessibilityLabel("第 \((pages.firstIndex(of: item) ?? 0) + 1) 页，共 \(pages.count) 页")
    }

    private func rankingPoster(_ item: Page, date: Date, exporting: Bool, height: CGFloat) -> some View {
        let entries: [RankedItem]
        let title: String
        let missing: String
        switch item {
        case .works:
            entries = prepared?.workRanking ?? []; title = "陪伴你最久的作品"; missing = "这个月还没有收听记录"
        case .voices:
            entries = kind == .purchase ? (purchase?.ranking ?? []) : (prepared?.voiceRanking ?? [])
            title = kind == .purchase ? "花在这些声音上" : "最常听的声音"
            missing = kind == .purchase ? "本月暂无可归属到 CV 的消费" : "本月收听的作品还没有声优资料"
        case .circles:
            entries = kind == .purchase ? (purchase?.circleRanking ?? []) : (prepared?.circleRanking ?? [])
            title = kind == .purchase ? "花得最多的社团" : "最常听的社团"
            missing = kind == .purchase ? "本月暂无可归属到社团的消费" : "本月收听的作品还没有社团资料"
        case .characters:
            entries = prepared?.characterRanking ?? []; title = "最熟悉的角色"; missing = "本月收听的作品还没有关联角色"
        case .overview, .unheard, .deals, .purchaseListening, .budget:
            entries = []; title = ""; missing = ""
        }
        let dateTitle = "\(calendar.component(.year, from: date).formatted(.number.grouping(.never))) 年 \(calendar.component(.month, from: date)) 月"
        let sectionSpacing: CGFloat = 16
        let rowSpacing: CGFloat = 22
        return VStack(alignment: .leading, spacing: sectionSpacing) {
            if exporting {
                HStack(spacing: 8) {
                    Image("CherryBoxShareMark").resizable().scaledToFit().frame(width: 25, height: 25)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                    Text("CherryBox").font(.system(.subheadline, design: .rounded).weight(.semibold))
                }
            } else {
                Color.clear.frame(height: 14).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .minimumScaleFactor(0.80)
                Text(dateTitle).font(.subheadline.weight(.medium)).foregroundStyle(theme.palette.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)

            if let first = entries.first {
                if item == .circles {
                    VStack(spacing: 14) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            circleRow(entry, position: index + 1)
                        }
                    }
                } else {
                    Group {
                        if item == .characters {
                            characterChampion(first)
                        } else {
                            rankingRow(first, position: 1, isWork: item == .works, featured: true)
                                .padding(16)
                        }
                    }
                    .background(summaryTint, in: RoundedRectangle(cornerRadius: 20))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay(alignment: .topTrailing) { rankingCrown }
                    if entries.count > 1 {
                        if item == .characters {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 15) {
                                ForEach(Array(entries.dropFirst().enumerated()), id: \.element.id) { index, entry in
                                    characterTile(entry, position: index + 2)
                                }
                            }
                        } else {
                            VStack(spacing: rowSpacing) {
                                ForEach(Array(entries.dropFirst().enumerated()), id: \.element.id) { index, entry in
                                    rankingRow(entry, position: index + 2, isWork: item == .works, featured: false)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, rowSpacing - sectionSpacing)
                            .padding(.bottom, 14)
                        }
                    }
                }
            } else {
                Text(kind == .listening && prepared?.month.daily.isEmpty != false ? "这个月还没有收听记录" : missing)
                    .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(panelTint, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
    }

    private var rankingCrown: some View {
        Image(systemName: "crown.fill")
            .font(.system(size: 23, weight: .medium))
            .foregroundStyle(theme == .day ? Color(red: 0.66, green: 0.37, blue: 0.12)
                             : Color(red: 1, green: 0.86, blue: 0.55))
            .padding(7)
            .background(theme.palette.surface.opacity(0.56), in: Circle())
            .padding(10)
            .accessibilityLabel("第 1 名")
    }

    private func circleRow(_ entry: RankedItem, position: Int) -> some View {
        let featured = position == 1
        let height: CGFloat = featured ? 67 : 58
        return HStack(spacing: 7) {
            Text(String(position))
                .font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(theme.palette.secondaryText)
                .frame(width: 18, alignment: .leading)
                .accessibilityLabel("第 \(position) 名")
            GeometryReader { geometry in
                let width = geometry.size.width
                // 低排名保留可读的文字空间，剩余长度体现时长比例。
                let barWidth = width * (0.60 + 0.40 * entry.barFraction)
                RoundedRectangle(cornerRadius: 12)
                    .fill(featured ? summaryTint : circleBarTint(position))
                    .frame(width: barWidth, height: height)
                    .overlay {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: featured ? 18 : 15, weight: .semibold))
                                    .lineLimit(2)
                                Text(entry.minutes)
                                    .font(.system(size: featured ? 22 : 19, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(featured ? theme.palette.accent : theme.palette.secondaryText)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 12)
                            rankingArtwork(entry, icon: "building.2", width: height, height: height)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityElement(children: .combine)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .combine)
    }

    private func circleBarTint(_ position: Int) -> LinearGradient {
        let tint: Color
        switch position {
        case 2: tint = Color(red: 0.97, green: 0.76, blue: 0.77)
        case 3: tint = Color(red: 0.76, green: 0.71, blue: 0.92)
        case 4: tint = Color(red: 0.67, green: 0.81, blue: 0.94)
        default: tint = Color(red: 0.68, green: 0.85, blue: 0.78)
        }
        let opacity = theme == .day ? 0.59 : 0.29
        return LinearGradient(colors: [tint.opacity(opacity), tint.opacity(opacity * 0.75)],
                              startPoint: .leading, endPoint: .trailing)
    }

    private func characterChampion(_ entry: RankedItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.name).font(.system(.headline, design: .serif).weight(.semibold)).lineLimit(2)
            if let actor = entry.actor, !actor.isEmpty {
                Text(actor).font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
            }
            Text(entry.minutes).font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(theme.palette.accent)
            if let detail = entry.listeningDetail {
                Text(detail).font(.caption.weight(.medium)).foregroundStyle(theme.palette.secondaryText)
            }
        }
        .padding(.leading, 148)
        .padding(.trailing, 52)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .leading)
        .background(alignment: .leading) {
            GeometryReader { geometry in
                rankingArtwork(entry, icon: "person.fill", width: 171, height: geometry.size.height)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                  .init(color: .black, location: 0.64),
                                                  .init(color: .clear, location: 1)],
                                         startPoint: .leading, endPoint: .trailing))
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func characterTile(_ entry: RankedItem, position: Int) -> some View {
        VStack(alignment: .center, spacing: 4) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    GeometryReader { geometry in
                        rankingArtwork(entry, icon: "person.fill", width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    }
                }
                .background(theme.palette.accent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .overlay(alignment: .topLeading) {
                    Text(String(position)).font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(theme.palette.surface.opacity(0.76), in: Capsule()).padding(5)
                        .accessibilityLabel("第 \(position) 名")
                }
            Text(entry.name).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(1)
            Text(entry.minutes).font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(theme.palette.accent).lineLimit(1)
            if let detail = entry.listeningDetail {
                Text(detail).font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private func rankingArtwork(_ entry: RankedItem, icon: String, width: CGFloat, height: CGFloat) -> some View {
        Group {
            if let cover = entry.cover {
                Image(decorative: cover, scale: 1).resizable().scaledToFill()
            } else if let silhouette = entry.silhouette {
                Image(silhouette).resizable().scaledToFill()
            } else {
                Image(systemName: icon).foregroundStyle(theme.palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: width, height: height)
        .modifier(MonthlyCoverSticker(id: entry.cover == nil ? nil : entry.id))
    }

    private func rankingRow(_ entry: RankedItem, position: Int, isWork: Bool, featured: Bool) -> some View {
        let size: CGFloat = featured ? 98 : (isWork ? 64 : 66)
        let artworkWidth: CGFloat = isWork ? (featured ? 116 : 80) : size
        return HStack(spacing: 6) {
            if !featured {
                Text(String(position))
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.palette.secondaryText)
                    .frame(width: 17, alignment: .leading)
                    .accessibilityLabel("第 \(position) 名")
            }
            rankingArtwork(entry, icon: isWork ? "waveform" : "person.fill", width: artworkWidth, height: size)
            .background(theme.palette.accent.opacity(0.11))
            .clipShape(RoundedRectangle(cornerRadius: isWork ? 10 : size / 2))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(isWork && hideWorkNames ? "作品" : entry.name)
                    .font(.system(size: isWork ? (featured ? 15 : 13) : (featured ? 18 : 15),
                                  weight: isWork ? .regular : .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(entry.minutes).font(.system(size: featured ? 22 : 19, weight: .semibold, design: .rounded).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(featured ? theme.palette.accent : theme.palette.secondaryText)
                if let detail = entry.listeningDetail {
                    Text(detail)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, featured ? (isWork ? 59 : 44) : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var rankingListTint: LinearGradient {
        guard theme == .day else { return panelTint }
        return LinearGradient(colors: [Color(red: 1, green: 0.97, blue: 0.98).opacity(0.74),
                                       Color(red: 0.99, green: 0.94, blue: 0.96).opacity(0.74)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var summaryTint: LinearGradient {
        let colors = theme == .day
            ? [.white, Color(red: 1, green: 0.975, blue: 0.987), Color(red: 0.99, green: 0.925, blue: 0.955)]
            : [Color(red: 0.42, green: 0.39, blue: 0.65), Color(red: 0.31, green: 0.29, blue: 0.54)]
        return LinearGradient(colors: colors.map { $0.opacity(theme == .day ? 1 : 0.91) },
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var panelTint: LinearGradient {
        let colors = theme == .day
            ? [Color(red: 1, green: 0.97, blue: 0.98), Color(red: 0.99, green: 0.94, blue: 0.96)]
            : [Color(red: 0.25, green: 0.24, blue: 0.41), Color(red: 0.22, green: 0.21, blue: 0.38)]
        return LinearGradient(colors: colors.map { $0.opacity(0.86) },
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var markerColor: Color {
        theme == .day ? Color(red: 1, green: 0.68, blue: 0.80).opacity(0.48)
            : Color(red: 0.73, green: 0.59, blue: 0.92).opacity(0.25)
    }

    private func highlightedMonth(_ title: String, size: CGFloat) -> Text {
        if #available(iOS 18, *) {
            return Text(title).bold().foregroundColor(theme.palette.primaryText).customAttribute(MonthlyMarker())
        }
        var titleText = AttributedString(title)
        titleText.font = .system(size: size, weight: .semibold)
        titleText.backgroundColor = markerColor
        return Text(titleText)
    }

    private func liquidRecord(exporting: Bool, diameter: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: exporting || reduceMotion)) { timeline in
            let t = exporting || reduceMotion ? 4 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120)
            let turn = t / 120
            let clockwiseAngle = Angle.degrees(turn * 1440)
            let pink = theme == .day ? Color(red: 0.96, green: 0.56, blue: 0.66) : Color(red: 0.69, green: 0.55, blue: 0.84)
            let violet = theme == .day ? Color(red: 0.91, green: 0.63, blue: 0.74) : Color(red: 0.40, green: 0.43, blue: 0.72)
            ZStack {
                Circle().fill(.white.opacity(theme == .day ? 0.30 : 0.07))
                Canvas(rendersAsynchronously: !exporting) { context, size in
                    for band in 0..<3 {
                        let phase = turn * 2 * .pi * Double(9 + band) + Double(band) * 1.7
                        let level = size.height * (0.29 + Double(band) * 0.09)
                        var wave = Path()
                        wave.move(to: CGPoint(x: 0, y: level + 21 * sin(phase) + 8 * sin(-phase)))
                        for sample in 1...32 {
                            let x = Double(sample) / 32
                            let y = level + 21 * sin(x * 7 + phase) + 8 * sin(x * 13 - phase)
                            wave.addLine(to: CGPoint(x: size.width * x, y: y))
                        }
                        wave.addLine(to: CGPoint(x: size.width, y: size.height))
                        wave.addLine(to: CGPoint(x: 0, y: size.height))
                        wave.closeSubpath()
                        context.fill(wave, with: .linearGradient(
                            Gradient(colors: [pink.opacity(0.30), violet.opacity(0.22), violet.opacity(0.035)]),
                            startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                    }
                }.mask {
                    Canvas { context, size in
                        let outer = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
                        let inset = size.width * 0.30
                        var ring = Path(ellipseIn: outer)
                        ring.addEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset))
                        context.fill(ring, with: .color(.white), style: FillStyle(eoFill: true))
                    }
                }
                Circle().strokeBorder(.white.opacity(0.40), lineWidth: 1)
                Circle().fill((theme == .day ? theme.palette.surface.opacity(0.67) : violet.opacity(0.21))).frame(width: diameter * 0.40, height: diameter * 0.40)
                Circle().strokeBorder(pink.opacity(0.38), lineWidth: 1).frame(width: diameter * 0.40, height: diameter * 0.40)

                ForEach(1...5, id: \.self) { ring in
                    Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.6).padding(CGFloat(ring * 13))
                }
            }
            .frame(width: diameter, height: diameter)
            .overlay {
                Circle().strokeBorder(.white.opacity(0.48), lineWidth: 1.5)
                    .frame(width: diameter * 0.055, height: diameter * 0.055)
            }
            .overlay {
                Circle().fill(.black)
                    .frame(width: diameter * 0.043, height: diameter * 0.043)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .rotationEffect(clockwiseAngle)
            .offset(y: diameter / 4 - 14)
            .frame(width: diameter, height: diameter / 2 + 32).clipped()
            .opacity(theme == .day ? 0.68 : 0.79)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func dailyBars(_ heights: [Double], label: String = "本月每日收听时长") -> some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(heights.indices, id: \.self) { index in
                let height = heights[index]
                Capsule().fill(theme.palette.accent.opacity(height > 4 ? 0.84 : 0.16))
                    .frame(maxWidth: .infinity).frame(height: height)
            }
        }
        .frame(height: 45, alignment: .bottom).accessibilityLabel(label)
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.footnote).foregroundStyle(theme.palette.secondaryText)
            Text(value).font(.system(size: 19, weight: .semibold, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
    }

    private func calendarGrid(for date: Date) -> (days: [Date?], weekdays: [String]) {
        let monday = ListeningHistory.calendarDays(in: date)
        var sundayCalendar = calendar
        sundayCalendar.firstWeekday = 1
        let sunday = ListeningHistory.calendarDays(in: date, calendar: sundayCalendar)
        let loneEdge = monday.prefix(7).compactMap { $0 }.count == 1 || monday.suffix(7).compactMap { $0 }.count == 1
        let startsSunday = sunday.count < monday.count || (loneEdge && sunday.count == monday.count
            && sunday.prefix(7).compactMap { $0 }.count > 1 && sunday.suffix(7).compactMap { $0 }.count > 1)
        let activeDays = startsSunday ? sunday : monday
        let weekdays = startsSunday ? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            : ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return (activeDays, weekdays)
    }

    private func calendarCard(_ grid: (days: [Date?], weekdays: [String]), daily: [String: Double],
                              covers: [String: CGImage]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 7) {
            ForEach(grid.weekdays, id: \.self) { day in
                Text(day).font(.caption2.bold()).foregroundStyle(theme.palette.secondaryText)
            }
            ForEach(grid.days.indices, id: \.self) { index in
                if let day = grid.days[index] {
                let key = ListeningHistory.key(day)
                let cover = covers[key]
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .background {
                        if let cover {
                            GeometryReader { geometry in
                                Image(decorative: cover, scale: 1).resizable().scaledToFill()
                                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                                    .modifier(MonthlyCoverSticker(id: key))
                            }
                        } else {
                            theme.palette.accent.opacity(daily[key] == nil ? 0.065 : 0.21)
                        }
                    }
                    .overlay {
                        if cover == nil {
                            Text(String(calendar.component(.day, from: day)))
                                .font(.caption2.monospacedDigit()).foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("\(calendar.component(.day, from: day)) 日，\(daily[key] == nil ? "无收听" : "有收听")")
                } else {
                    Color.clear.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
                }
            }
        }
    }

    private func purchasePoster(_ report: PurchaseReport, exporting: Bool, height: CGFloat) -> some View {
        let year = calendar.component(.year, from: report.date).formatted(.number.grouping(.never))
        let month = calendar.component(.month, from: report.date)
        return VStack(alignment: .leading, spacing: 16) {
            if exporting {
                HStack(spacing: 8) {
                    Image("CherryBoxShareMark").resizable().scaledToFit().frame(width: 25, height: 25)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                    Text("CherryBox").font(.system(.subheadline, design: .rounded).weight(.semibold))
                }
            } else {
                Color.clear.frame(height: 14).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 12) {
                highlightedMonth("\(year) 年 \(month) 月", size: exporting ? 18 : 19)
                    .modifier(MonthlyMarkerStyle(color: markerColor))
                if report.summary.count == 0 {
                    Text("这个月还没有购入记录")
                } else {
                    Text("你购买了 ").foregroundColor(theme.palette.secondaryText) +
                    Text("\(report.summary.count) 部").fontWeight(.semibold)
                    Text("使用点数 ").foregroundColor(theme.palette.secondaryText) +
                    Text(report.unit.money(report.summary.amount)).fontWeight(.semibold)
                    if report.summary.missingPrices > 0 {
                        Text("\(report.summary.missingPrices) 部未填购入价")
                            .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    }
                    dailyBars(report.bars, label: "本月每日消费")
                }
            }
            .font(.system(size: exporting ? 18 : 19))
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(summaryTint, in: RoundedRectangle(cornerRadius: 20))
            if report.summary.count > 0 {
                HStack(alignment: .top, spacing: 14) {
                    metric("与上月相比", value: report.comparison)
                    metric("平均每部", value: report.unit.money(report.summary.average))
                }
                purchaseCoverGrid(report.calendarPicks, total: report.summary.count, columnCount: 7, aspectRatio: 1,
                                  overflowCoversTile: true)
                spendingPie(groups: report.voices, total: report.summary.spending)
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.top, 24)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
    }

    private func purchaseWorksPoster(_ page: Page, report: PurchaseReport, exporting: Bool, height: CGFloat) -> some View {
        let year = calendar.component(.year, from: report.date).formatted(.number.grouping(.never))
        let month = calendar.component(.month, from: report.date)
        return VStack(alignment: .leading, spacing: 16) {
            if exporting {
                HStack(spacing: 8) {
                    Image("CherryBoxShareMark").resizable().scaledToFit().frame(width: 25, height: 25)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                    Text("CherryBox").font(.system(.subheadline, design: .rounded).weight(.semibold))
                }
            } else {
                Color.clear.frame(height: 14).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(page == .deals ? "省在哪，花在哪" : "买回来，听了多久").font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text("\(year) 年 \(month) 月").font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.palette.secondaryText)
            }
            if page == .deals {
                VStack(alignment: .leading, spacing: 5) {
                    if let savings = report.savings {
                        Text(savings < 0 ? "实付比原价高 \(report.unit.money(abs(savings)))" : "本月共省 \(report.unit.money(savings))")
                            .font(.headline)
                    } else {
                        Text("本月暂无可对比的价格").font(.subheadline)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(summaryTint, in: RoundedRectangle(cornerRadius: 18))
                dealGroup("优惠最多", entries: report.biggestSavings, emptyText: "本月暂无可比较的优惠", horizontal: true)
                dealGroup("入手价最高", entries: report.highestPrices, emptyText: "本月暂无其他已填写购入价的作品", horizontal: true)
            } else {
                dealGroup("听得最多", entries: report.mostListened, emptyText: "本月购入的作品暂无收听记录")
                dealGroup("听得最少", entries: report.leastListened, emptyText: "本月暂无可统计的购入作品")
                if report.unheardCount > 0 {
                    Text("本月购入 · \(report.unheardCount) 部未听")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(theme.palette.accent.opacity(0.12), in: Capsule())
                }
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
    }

    private func dealGroup(_ title: String, entries: [RankedItem], emptyText: String, horizontal: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if entries.isEmpty {
                Text(emptyText).font(.footnote).foregroundStyle(theme.palette.secondaryText)
            } else if horizontal {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 9) {
                    ForEach(entries) { entry in
                        VStack(spacing: 3) {
                            dealCover(entry, height: nil)
                                .overlay(alignment: .bottom) {
                                    Text(entry.minutes)
                                        .font(.caption.weight(.semibold)).monospacedDigit()
                                        .lineLimit(1).minimumScaleFactor(0.65)
                                        .foregroundStyle(theme.palette.primaryText)
                                        .padding(.horizontal, 4).padding(.vertical, 4)
                                        .frame(maxWidth: .infinity)
                                        .background(purchasePriceTint, in: Rectangle())
                                }
                            dealDetail(entry, lines: 1)
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            } else {
                ForEach(entries) { entry in
                    HStack(spacing: 12) {
                        dealCover(entry, height: 49)
                            .frame(width: 71)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hideWorkNames ? "作品" : entry.name)
                                .font(.caption)
                                .lineLimit(2)
                            dealDetail(entry, lines: 1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Spacer(minLength: 4)
                        dealValue(entry)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
    }

    private func dealCover(_ entry: RankedItem, height: CGFloat?, cornerRadius: CGFloat = 8, aspectRatio: CGFloat = 1.24) -> some View {
        Color.clear
            .aspectRatio(height == nil ? aspectRatio : nil, contentMode: .fit)
            .frame(height: height)
            .overlay {
                GeometryReader { geometry in
                    rankingArtwork(entry, icon: "waveform", width: geometry.size.width, height: geometry.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .accessibilityLabel(hideWorkNames ? "作品封面" : entry.name)
    }

    @ViewBuilder private func dealDetail(_ entry: RankedItem, lines: Int) -> some View {
        if let detail = entry.listeningDetail {
            Text(detail)
                .font(.caption2)
                .foregroundStyle(theme.palette.secondaryText)
                .lineLimit(lines)
        }
    }

    private func dealValue(_ entry: RankedItem) -> some View {
        Text(entry.minutes)
            .font(.subheadline.weight(.semibold)).monospacedDigit()
            .foregroundStyle(theme.palette.accent)
            .lineLimit(1).minimumScaleFactor(0.75)
    }

    private var purchasePriceTint: Color {
        theme == .day ? Color(red: 0.99, green: 0.89, blue: 0.94).opacity(0.72)
            : Color(red: 0.32, green: 0.29, blue: 0.51).opacity(0.72)
    }

    private static let purchaseCalendarLimit = 35
    private static let coverGalleryLimit = 32

    private func purchaseCoverGrid(
        _ entries: [RankedItem], total: Int, columnCount: Int, aspectRatio: CGFloat, overflowCoversTile: Bool = false
    ) -> some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: columnCount)
        let overflow = total - entries.count
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                dealCover(entry, height: nil, cornerRadius: 0, aspectRatio: aspectRatio)
                    .overlay(alignment: overflowCoversTile ? .center : .bottomTrailing) {
                        if entry.id == entries.last?.id, overflow > 0 {
                            Text("+\(overflow)")
                                .font(.caption.weight(.semibold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.65)
                                .padding(4)
                                .frame(maxWidth: overflowCoversTile ? .infinity : nil,
                                       maxHeight: overflowCoversTile ? .infinity : nil)
                                .foregroundStyle(theme.palette.primaryText)
                                .background(purchasePriceTint)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(10)
        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
    }

    private func coverGalleryPoster(
        _ title: String, subtitle: String, entries: [RankedItem], total: Int, emptyText: String, exporting: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if exporting {
                HStack(spacing: 8) {
                    Image("CherryBoxShareMark").resizable().scaledToFit().frame(width: 25, height: 25)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                    Text("CherryBox").font(.system(.subheadline, design: .rounded).weight(.semibold))
                }
            } else {
                Color.clear.frame(height: 14).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text(subtitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.palette.secondaryText)
            }
            if entries.isEmpty {
                Text(emptyText)
                    .font(.subheadline)
                    .foregroundStyle(theme.palette.secondaryText)
            } else {
                purchaseCoverGrid(entries, total: total, columnCount: 4, aspectRatio: 1.24)
                    .frame(maxWidth: 420)
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func spendingPie(groups: [SpendingGroup], total: Decimal) -> some View {
        let colors: [Color] = theme == .day
            ? [Color(red: 0.94, green: 0.54, blue: 0.68), Color(red: 0.64, green: 0.79, blue: 0.49),
               Color(red: 0.73, green: 0.63, blue: 0.90), Color(red: 0.98, green: 0.74, blue: 0.50)]
            : [Color(red: 0.72, green: 0.69, blue: 0.96), Color(red: 0.87, green: 0.55, blue: 0.68),
               Color(red: 0.39, green: 0.73, blue: 0.72), Color(red: 0.86, green: 0.71, blue: 0.48)]
        let otherColor = theme == .day ? Color(red: 0.90, green: 0.80, blue: 0.86)
            : theme.palette.secondaryText.opacity(0.45)
        return VStack(alignment: .leading, spacing: 8) {
            if groups.isEmpty || total <= 0 {
                Text("暂无 CV 消费分布").font(.caption).foregroundStyle(theme.palette.secondaryText)
            } else {
                GeometryReader { geometry in
                    let chartWidth = geometry.size.width * 0.5
                    let diameter = min(chartWidth, geometry.size.height)
                    HStack(spacing: 12) {
                        Canvas { context, size in
                            let center = CGPoint(x: size.width / 2, y: size.height / 2)
                            var start = -90.0
                            for (index, group) in groups.enumerated() {
                                let end = start + 360 * fraction(group.amount, of: total)
                                var slice = Path()
                                slice.move(to: center)
                                slice.addArc(center: center, radius: min(size.width, size.height) / 2,
                                             startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
                                slice.closeSubpath()
                                let color = index < colors.count && !group.id.isEmpty ? colors[index] : otherColor
                                context.fill(slice, with: .color(color))
                                start = end
                            }
                        }
                        .frame(width: diameter, height: diameter)
                        .frame(width: chartWidth)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(groups.indices, id: \.self) { index in
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(index < colors.count && !groups[index].id.isEmpty ? colors[index] : otherColor)
                                        .frame(width: 6, height: 6)
                                    Text(groups[index].name).lineLimit(1)
                                    Text(fraction(groups[index].amount, of: total).formatted(.percent.precision(.fractionLength(0))))
                                        .monospacedDigit().fixedSize()
                                }
                                .font(.caption)
                                .foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: geometry.size.height)
                }
                .frame(height: 108)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
    }

    private func fraction(_ amount: Decimal, of total: Decimal) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, NSDecimalNumber(decimal: amount / total).doubleValue))
    }

    private func spendingGroups(_ records: [PurchaseRecord], category: LibraryCategory) -> [SpendingGroup] {
        var groups: [String: SpendingGroup] = [:]
        for record in records {
            var names: [String: String] = [:]
            for name in record.info.names(for: category) {
                names[name.precomposedStringWithCanonicalMapping] = name
            }
            if names.isEmpty { names[""] = "未填写" }
            for (key, name) in names {
                groups[key, default: SpendingGroup(id: key, name: name)].count += 1
                if let price = record.price {
                    groups[key, default: SpendingGroup(id: key, name: name)].amount += price / Decimal(names.count)
                    groups[key, default: SpendingGroup(id: key, name: name)].pricedCount += 1
                    groups[key, default: SpendingGroup(id: key, name: name)].ticketTotal += price
                }
            }
        }
        return groups.values.filter { $0.amount > 0 }.sorted {
            $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount
        }
    }

    private func ringGroups(_ groups: [SpendingGroup]) -> [SpendingGroup] {
        let named = groups.filter { !$0.id.isEmpty }
        var result = Array(named.prefix(4))
        let other = named.dropFirst(4).reduce(Decimal.zero) { $0 + $1.amount }
        if other > 0 { result.append(SpendingGroup(id: "", name: "其他", amount: other)) }
        result.append(contentsOf: groups.filter { $0.id.isEmpty })
        return result
    }

    private func generatePurchase(_ request: Request) async {
        do {
            let descriptor = FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil })
            let works = try modelContext.fetch(descriptor).sorted { $0.importedAt > $1.importedAt }
            let excluded = ReviewExclusions.decode(request.exclusions)
            let catalog = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(works), includingPeople: false)
            try Task.checkCancellation()
            guard let interval = calendar.dateInterval(of: .month, for: request.month),
                  let prior = calendar.date(byAdding: .month, value: -1, to: interval.start),
                  let priorInterval = calendar.dateInterval(of: .month, for: prior) else { return }
            let coverRecords = catalog.sources.map {
                PurchaseRecord(id: $0.id, overview: $0.overview, customCV: $0.customCV, customCVAliases: $0.customCVAliases)
            }
            let records = coverRecords.filter { !excluded.contains($0.id) }
            let current = PurchaseStatistics.records(records, during: interval)
            let summary = PurchaseStatistics.summary(current)
            let previous = PurchaseStatistics.summary(PurchaseStatistics.records(records, during: priorInterval))
            let unit = PurchaseUnit(code: purchaseUnitCode)
            let comparison: String
            if let currentAmount = summary.amount, let previousAmount = previous.amount {
                let change = currentAmount - previousAmount
                comparison = change == 0 ? "持平" : (change > 0 ? "+" : "−") + unit.money(abs(change))
            } else {
                comparison = "暂无可比金额"
            }
            let daily = PurchaseStatistics.dailyTotals(current)
            let peak = daily.values.map(\.spending).max() ?? 0
            let bars = ListeningHistory.calendarDays(in: request.month).compactMap { day -> Double? in
                guard let day else { return nil }
                let amount = daily[ListeningHistory.key(day)]?.spending ?? 0
                return amount > 0 ? 5 + 39 * fraction(amount, of: peak) : 4
            }
            let voices = spendingGroups(current, category: .actors)
            let top = voices.filter { !$0.id.isEmpty }.prefix(5)
            let preferences = CategoryCoverPreferences.read(UserDefaults.standard.string(forKey: CategoryCoverPreferences.key) ?? "")
            var urls: [String: URL] = [:]
            for voice in top {
                let preferred = preferences[CategoryCoverPreferences.identity(.actors, voice.name)]
                let matches = coverRecords.filter { record in
                    record.info.cover != nil &&
                        record.info.names(for: .actors).contains { $0.precomposedStringWithCanonicalMapping == voice.id }
                }
                urls[voice.id] = (matches.first { $0.id == preferred } ?? matches.first)?.info.cover
            }
            let circles = spendingGroups(current, category: .circles)
            let topCircles = circles.filter { !$0.id.isEmpty }.prefix(5)
            for circle in topCircles {
                let matches = coverRecords.filter {
                    $0.info.cover != nil &&
                        $0.info.names(for: .circles).contains { $0.precomposedStringWithCanonicalMapping == circle.id }
                }
                let preferred = preferences[CategoryCoverPreferences.identity(.circles, circle.name)]
                urls["circle:" + circle.id] = (matches.first { $0.id == preferred } ?? matches.first)?.info.cover
            }
            let sourceByID = Dictionary(uniqueKeysWithValues: catalog.sources.map { ($0.id, $0) })
            var priced: [PricedWork] = []
            var comparable: [DiscountedWork] = []
            let compatibleUnits = ["PT", "JPY", "日元", "円"].contains(unit.code.uppercased())
            for record in current {
                guard let price = record.price else { continue }
                let item = PricedWork(record: record, price: price)
                priced.append(item)
                if compatibleUnits, let fields = sourceByID[record.id]?.overview.effectiveFields {
                    let rawPrice = fields[DLsiteMetadataDraft.officialPriceField] ?? fields[DLsiteMetadataDraft.officialPriceLabel]
                    if let original = PurchaseStatistics.price(rawPrice) {
                        comparable.append(DiscountedWork(purchase: item, original: original))
                    }
                }
            }
            priced.sort {
                if $0.price != $1.price { return $0.price < $1.price }
                return $0.record.id.uuidString < $1.record.id.uuidString
            }
            let budgetItems = compatibleUnits ? priced.filter { $0.price < 500 } : []
            let budget = budgetItems.prefix(Self.coverGalleryLimit)
            let calendarRecords = current.sorted {
                if $0.date != $1.date { return ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
                return $0.id.uuidString < $1.id.uuidString
            }.prefix(Self.purchaseCalendarLimit)
            let discounted = comparable.filter { $0.original > $0.purchase.price }.sorted {
                let left = $0.original - $0.purchase.price
                let right = $1.original - $1.purchase.price
                if left != right { return left > right }
                return $0.purchase.record.id.uuidString < $1.purchase.record.id.uuidString
            }.prefix(6)
            let discountedIDs = Set(discounted.map { $0.purchase.record.id })
            let highest = priced.reversed().filter { !discountedIDs.contains($0.record.id) }.prefix(6)
            let originals = Dictionary(uniqueKeysWithValues: comparable.map { ($0.purchase.record.id, $0) })
            let listeningExcluded = ReviewExclusions.decode(exclusions)
            let listeningRecords = current.filter { !listeningExcluded.contains($0.id) }
            let listeningIDs = Set(listeningRecords.map(\.id))
            let listeningDays = Set(ListeningHistory.calendarDays(in: request.month).compactMap { $0 }.map { ListeningHistory.key($0) })
            let sources = try ListeningReviewData.monthlySources(in: modelContext, excluding: [], including: listeningIDs)
            let listening = try await ListeningReviewData.monthlyOverview(sources: sources, days: listeningDays, excluding: [])
            let listened = listeningRecords.filter { (listening.works[$0.id] ?? 0) > 0 }
            let most = listened.sorted {
                let left = listening.works[$0.id] ?? 0
                let right = listening.works[$1.id] ?? 0
                return left == right ? $0.id.uuidString < $1.id.uuidString : left > right
            }.prefix(4)
            let least = listeningRecords.sorted {
                let left = listening.works[$0.id] ?? 0
                let right = listening.works[$1.id] ?? 0
                if left != right { return left < right }
                if left == 0, $0.price != $1.price {
                    return ($0.price ?? -1) > ($1.price ?? -1)
                }
                return $0.id.uuidString < $1.id.uuidString
            }.prefix(4)
            var displayed = highest.map { $0.record }
            displayed.append(contentsOf: budget.map { $0.record })
            displayed.append(contentsOf: calendarRecords)
            displayed.append(contentsOf: discounted.map { $0.purchase.record })
            displayed.append(contentsOf: most)
            displayed.append(contentsOf: least)
            for record in displayed {
                urls[record.id.uuidString] = record.info.cover
            }
            let coverURLs = urls
            let decoder = Task.detached(priority: .utility) {
                coverURLs.compactMapValues { url in
                    guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 420
                    ] as CFDictionary)
                }
            }
            let covers = await withTaskCancellationHandler { await decoder.value } onCancel: { decoder.cancel() }
            try Task.checkCancellation()
            guard selectedMonth == request.month else { return }
            let ranking = top.map { voice in
                let average = unit.money(voice.ticketTotal / Decimal(voice.pricedCount))
                return RankedItem(id: voice.id, name: voice.name, minutes: unit.money(voice.amount),
                                  cover: covers[voice.id], listeningDetail: "购入 \(voice.count) 部 · 均价 \(average)")
            }
            let circleRanking = topCircles.map { circle in
                RankedItem(id: circle.id, name: circle.name, minutes: unit.money(circle.amount),
                           cover: covers["circle:" + circle.id],
                           barFraction: fraction(circle.amount, of: topCircles.first?.amount ?? 0))
            }
            let displayedIDs = Set(displayed.map(\.id))
            let titles = Dictionary(uniqueKeysWithValues: works.filter { displayedIDs.contains($0.id) }.map { work in
                (work.id, work.displayTitle(fallback: sourceByID[work.id]?.overview.importFallbackTitle ?? ""))
            })
            func rankedWork(_ record: PurchaseRecord, value: String, detail: String? = nil) -> RankedItem {
                RankedItem(id: record.id.uuidString, name: titles[record.id] ?? "作品", minutes: value,
                           cover: covers[record.id.uuidString], listeningDetail: detail)
            }
            func priceRow(_ item: PricedWork) -> RankedItem {
                rankedWork(item.record, value: unit.money(item.price))
            }
            func discountRow(_ item: DiscountedWork) -> RankedItem {
                let rate = item.savedRate
                let percent = NSDecimalNumber(decimal: abs(rate)).doubleValue.formatted(.percent.precision(.fractionLength(0...1)))
                let description = rate == 0 ? "原价购入" : rate > 0 ? "省 \(percent)" : "高于原价 \(percent)"
                return rankedWork(item.purchase.record, value: unit.money(item.purchase.price), detail: description)
            }
            func listeningRow(_ record: PurchaseRecord) -> RankedItem {
                let seconds = listening.works[record.id] ?? 0
                let minutes = Int(min(seconds / 60, Double(Int32.max)))
                let duration: String
                if seconds == 0 {
                    duration = "0m"
                } else if minutes == 0 {
                    duration = "<1m"
                } else if minutes < 60 {
                    duration = "\(minutes)m"
                } else if minutes.isMultiple(of: 60) {
                    duration = "\(minutes / 60)h"
                } else {
                    duration = "\(minutes / 60)h \(minutes % 60)m"
                }
                return rankedWork(record, value: duration,
                                  detail: "购入价 \(unit.money(record.price))")
            }
            let biggestSavings = discounted.map(discountRow)
            let highestPrices = highest.map { item in
                if let original = originals[item.record.id], original.original > 0 {
                    return discountRow(original)
                }
                return rankedWork(item.record, value: unit.money(item.price), detail: "暂无折扣资料")
            }
            let mostListened = most.map(listeningRow)
            let leastListened = least.map(listeningRow)
            let savings = comparable.isEmpty ? nil : comparable.reduce(Decimal.zero) { $0 + ($1.original - $1.purchase.price) }
            purchase = PurchaseReport(date: request.month, summary: summary, comparison: comparison,
                                      bars: bars, voices: ringGroups(voices),
                                      ranking: ranking, circleRanking: circleRanking,
                                      calendarPicks: calendarRecords.map { rankedWork($0, value: unit.money($0.price)) },
                                      budgetPicks: budget.map(priceRow),
                                      budgetCount: budgetItems.count,
                                      biggestSavings: biggestSavings, highestPrices: highestPrices,
                                      mostListened: mostListened,
                                      leastListened: leastListened,
                                      unheardCount: listeningRecords.count - listened.count,
                                      savings: savings, unit: unit)
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    private func generateMonth(_ request: Request) async {
        loadFailed = false
        prepared = nil
        let days = Set(ListeningHistory.calendarDays(in: request.month).compactMap { $0 }.map { ListeningHistory.key($0) })
        let excluded = ReviewExclusions.decode(request.exclusions)
        do {
            let result: (totals: [String: Double], winners: [String: UUID], works: [UUID: Double], workDays: [UUID: Set<String>])
            if modelContext.hasChanges {
                // 待保存的记录只在当前 context 中可见，不能用后台旧快照替代。
                let input = try ListeningReviewData.monthlySources(in: modelContext, excluding: excluded)
                result = try await ListeningReviewData.monthlyOverview(sources: input, days: days, excluding: [])
            } else {
                let container = modelContext.container
                let work = Task.detached(priority: .userInitiated) {
                    let context = ModelContext(container)
                    context.autosaveEnabled = false
                    let input = try ListeningReviewData.monthlySources(in: context, excluding: excluded)
                    return try await ListeningReviewData.monthlyOverview(sources: input, days: days, excluding: [])
                }
                result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            }
            guard !Task.isCancelled else { return }
            let month = Month(seconds: result.totals.values.reduce(0, +), daily: result.totals,
                              longestSeconds: result.totals.values.max() ?? 0)
            let media = try await prepareRankings(totals: result.works, winners: result.winners,
                                                  workDays: result.workDays, monthSeconds: month.seconds,
                                                  month: request.month, excluded: excluded)
            try Task.checkCancellation()
            guard selectedMonth == request.month else { return }
            let date = request.month
            let grid = calendarGrid(for: date)
            let bars = grid.days.compactMap { day -> Double? in
                guard let day else { return nil }
                let seconds = month.daily[ListeningHistory.key(day)] ?? 0
                return seconds > 0 ? 5 + 39 * seconds / max(1, month.longestSeconds) : 4
            }
            let elapsed = calendar.dateInterval(of: .month, for: date).map { ListeningHistory.elapsedDays($0) } ?? 0
            prepared = PreparedSummary(date: date, month: month, covers: media.covers, grid: grid,
                                       bars: bars, duration: Month.duration(month.seconds),
                                       longest: month.daily.isEmpty ? "—" : Month.duration(month.longestSeconds),
                                       average: month.daily.isEmpty ? "—" : Month.duration(month.seconds / Double(max(1, elapsed))),
                                       workRanking: media.works, voiceRanking: media.voices,
                                       circleRanking: media.circles, characterRanking: media.characters, unheard: media.unheard,
                                       unheardCount: media.unheardCount)
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    private func prepareRankings(totals: [UUID: Double], winners: [String: UUID],
                                 workDays: [UUID: Set<String>], monthSeconds: Double,
                                 month: Date, excluded: Set<UUID>) async throws
        -> (covers: [String: CGImage], works: [RankedItem], voices: [RankedItem],
            circles: [RankedItem], characters: [RankedItem], unheard: [RankedItem], unheardCount: Int) {
        // 花名册的声优封面来自所有可见关联作品，包含本月没有收听的作品。
        let descriptor = FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil })
        let visible = try modelContext.fetch(descriptor)
        let recent = visible.sorted {
            $0.importedAt == $1.importedAt ? $0.id.uuidString < $1.id.uuidString : $0.importedAt > $1.importedAt
        }
        let loaded = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(recent), includingPeople: !totals.isEmpty)
        try Task.checkCancellation()
        let sources = Dictionary(uniqueKeysWithValues: loaded.sources.map { ($0.id, $0) })
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let monthKey = ListeningHistory.key(month).prefix(7)
        let unheard = recent.compactMap { work -> (work: Work, date: Date)? in
            guard !excluded.contains(work.id), totals[work.id] == nil,
                  let overview = sources[work.id]?.overview,
                  let date = LibraryWorkInfo.purchaseDate(in: overview),
                  ListeningHistory.key(date, calendar: utc).prefix(7) == monthKey else { return nil }
            return (work, date)
        }.sorted {
            $0.date == $1.date ? $0.work.id.uuidString < $1.work.id.uuidString : $0.date > $1.date
        }.map(\.work)
        guard !totals.isEmpty || !unheard.isEmpty else { return ([:], [], [], [], [], [], 0) }
        let titles = Dictionary(uniqueKeysWithValues: recent.filter { totals[$0.id] != nil }.map { work in
            (work.id, work.displayTitle(fallback: sources[work.id]?.overview.importFallbackTitle ?? ""))
        })
        let bestWorks = totals.sorted {
            $0.value == $1.value ? $0.key.uuidString < $1.key.uuidString : $0.value > $1.value
        }.prefix(5)
        var voices: [String: (name: String, seconds: Double, days: Set<String>)] = [:]
        for (id, seconds) in totals {
            guard let source = sources[id] else { continue }
            let names = WorkCV.names(overview: source.overview, customCV: source.customCV, customCVAliases: source.customCVAliases)
            var seen = Set<String>()
            for name in names {
                let key = name.precomposedStringWithCanonicalMapping
                guard seen.insert(key).inserted else { continue }
                var voice = voices[key] ?? (name, 0, [])
                voice.seconds += seconds
                voice.days.formUnion(workDays[id] ?? [])
                voices[key] = voice
            }
        }
        let bestVoices = voices.sorted {
            $0.value.seconds == $1.value.seconds ? $0.key < $1.key : $0.value.seconds > $1.value.seconds
        }.prefix(5)
        var circles: [String: (name: String, seconds: Double)] = [:]
        for (id, seconds) in totals {
            guard let source = sources[id] else { continue }
            var seen = Set<String>()
            for name in LibraryWorkInfo.circleNames(in: source.overview) {
                let key = name.precomposedStringWithCanonicalMapping
                if seen.insert(key).inserted { circles[key, default: (name, 0)].seconds += seconds }
            }
        }
        let bestCircles = circles.sorted {
            $0.value.seconds == $1.value.seconds ? $0.key < $1.key : $0.value.seconds > $1.value.seconds
        }.prefix(5)
        let profiles = totals.isEmpty ? [] : try modelContext.fetch(FetchDescriptor<PickProfile>())
        let people = PickProfileStore.entries(automatic: loaded.automatic, sources: loaded.sources, profiles: profiles)
        let bestCharacters = people.compactMap { person -> (person: PickEntry, seconds: Double, days: Int)? in
            let ids = Set(person.workIDs)
            let seconds = ids.reduce(0.0) { $0 + (totals[$1] ?? 0) }
            guard seconds > 0 else { return nil }
            let dates = ids.reduce(into: Set<String>()) { $0.formUnion(workDays[$1] ?? []) }
            return (person, seconds, dates.count)
        }.sorted {
            $0.seconds == $1.seconds ? $0.person.id < $1.person.id : $0.seconds > $1.seconds
        }.prefix(7)
        let preferences = CategoryCoverPreferences.read(UserDefaults.standard.string(forKey: CategoryCoverPreferences.key) ?? "")
        let voiceKeys = Set(bestVoices.map(\.key))
        var defaultCovers: [String: UUID] = [:]
        var chosenCovers: [String: UUID] = [:]
        for work in recent {
            try Task.checkCancellation()
            guard let source = sources[work.id], source.overview.cover != nil else { continue }
            for name in WorkCV.names(overview: source.overview, customCV: source.customCV, customCVAliases: source.customCVAliases) {
                let key = name.precomposedStringWithCanonicalMapping
                guard voiceKeys.contains(key) else { continue }
                if defaultCovers[key] == nil { defaultCovers[key] = source.id }
                if preferences[CategoryCoverPreferences.identity(.actors, name)] == source.id {
                    chosenCovers[key] = source.id
                }
            }
        }
        let voiceCoverIDs = defaultCovers.merging(chosenCovers) { _, chosen in chosen }
        let circleKeys = Set(bestCircles.map(\.key))
        var circleCoverIDs: [String: UUID] = [:]
        for work in recent {
            guard let source = sources[work.id], source.overview.cover != nil else { continue }
            for name in LibraryWorkInfo.circleNames(in: source.overview) {
                let key = name.precomposedStringWithCanonicalMapping
                guard circleKeys.contains(key) else { continue }
                if circleCoverIDs[key] == nil || preferences[CategoryCoverPreferences.identity(.circles, name)] == source.id {
                    circleCoverIDs[key] = source.id
                }
            }
        }
        let displayedUnheard = unheard.prefix(Self.coverGalleryLimit)
        let unheardArtworkKeys = Set(displayedUnheard.map { $0.id.uuidString })
        let artworkIDs = Set(winners.values).union(bestWorks.map(\.key)).union(voiceCoverIDs.values).union(circleCoverIDs.values).union(displayedUnheard.map(\.id))
        var artworkURLs = Dictionary(uniqueKeysWithValues: loaded.sources.compactMap { source in
            guard artworkIDs.contains(source.id), let cover = source.overview.cover else { return nil as (String, URL)? }
            return (source.id.uuidString, cover)
        })
        for entry in bestCharacters {
            let person = entry.person
            if let url = person.photoURL ?? (person.silhouette == nil ? person.cover : nil) {
                artworkURLs["character:" + person.id] = url
            }
        }
        let urls = artworkURLs
        let decoder = Task.detached(priority: .utility) {
            var images: [String: CGImage] = [:]
            for (key, url) in urls {
                guard !Task.isCancelled else { break }
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
                let needsLargerThumbnail = key.hasPrefix("character:") || unheardArtworkKeys.contains(key)
                images[key] = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: needsLargerThumbnail ? 540 : 160
                ] as CFDictionary)
            }
            return images
        }
        let thumbnails = await withTaskCancellationHandler { await decoder.value } onCancel: { decoder.cancel() }
        try Task.checkCancellation()
        let workRanking = bestWorks.map { entry in
            RankedItem(id: entry.key.uuidString, name: titles[entry.key] ?? "作品", minutes: rankingMinutes(entry.value),
                       cover: thumbnails[entry.key.uuidString])
        }
        let voiceRanking = bestVoices.map { entry in
            let cover = voiceCoverIDs[entry.key].flatMap { thumbnails[$0.uuidString] }
            let detail: String?
            if monthSeconds > 0 {
                let ratio = min(1, entry.value.seconds / monthSeconds)
                let share = ratio.formatted(.percent.precision(.fractionLength(0...1)))
                detail = "占本月 \(share) · 收听 \(entry.value.days.count) 天"
            } else {
                detail = nil
            }
            return RankedItem(id: entry.key, name: entry.value.name, minutes: rankingMinutes(entry.value.seconds),
                              cover: cover, listeningDetail: detail)
        }
        let maxCircleSeconds = bestCircles.first?.value.seconds ?? 1
        let circleRanking = bestCircles.map { entry in
            RankedItem(id: entry.key, name: entry.value.name, minutes: rankingMinutes(entry.value.seconds),
                       cover: circleCoverIDs[entry.key].flatMap { thumbnails[$0.uuidString] },
                       barFraction: entry.value.seconds / maxCircleSeconds)
        }
        let characterRanking = bestCharacters.map { entry in
            RankedItem(id: entry.person.id, name: entry.person.name, minutes: rankingMinutes(entry.seconds),
                       cover: thumbnails["character:" + entry.person.id], listeningDetail: "收听 \(entry.days) 天",
                       actor: entry.person.actor, silhouette: entry.person.silhouette ?? PickSilhouette.short.rawValue)
        }
        let unheardEntries = displayedUnheard.map { work in
            RankedItem(id: work.id.uuidString,
                       name: work.displayTitle(fallback: sources[work.id]?.overview.importFallbackTitle ?? ""),
                       minutes: "", cover: thumbnails[work.id.uuidString])
        }
        return (winners.compactMapValues { thumbnails[$0.uuidString] }, workRanking, voiceRanking, circleRanking,
                characterRanking, unheardEntries, unheard.count)
    }

    private func rankingMinutes(_ seconds: Double) -> String {
        seconds < 60 ? "不到 1 分钟" : "\(Int(min(Double(Int32.max), seconds / 60))) 分钟"
    }

    private func exportPosters(toPhotos: Bool, privacyVersion: Bool = false) {
        guard let month = selectedMonth, (kind == .purchase ? purchase?.date : prepared?.date) == month, !savingPhoto else { return }
        savingPhoto = true
        Task {
            defer { savingPhoto = false }
            let size = CGSize(width: posterWidth, height: posterHeight)
            let exportStickerSeed = privacyVersion ? UUID() : nil
            var images: [UIImage] = []
            for item in pages {
                let renderer = ImageRenderer(content: reportPage(item, date: month, exporting: true, height: size.height)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .environment(\.appTheme, theme)
                    .environment(\.monthlyStickerSeed, exportStickerSeed)
                    .environment(\.dynamicTypeSize, typeSize))
                renderer.proposedSize = ProposedViewSize(size)
                renderer.scale = 3
                guard let image = renderer.uiImage else { exportFailed = true; return }
                images.append(image)
                await Task.yield()
            }
            guard toPhotos else { shareImage = ShareImage(images: images); return }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                photoMessage = "请在系统设置中允许 CherryBox 添加照片。"
                return
            }
            let files = images.compactMap { $0.pngData() }
            guard files.count == images.count else { exportFailed = true; return }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for file in files {
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: file, options: nil)
                    }
                }
                photoMessage = "已保存 \(files.count) 张图片到相册。"
            } catch {
                photoMessage = "保存失败，请重试。"
            }
        }
    }




}

private extension EnvironmentValues {
    @Entry var monthlyStickerSeed: UUID? = nil
}

private struct MonthlyCoverSticker: ViewModifier {
    let id: String?
    @Environment(\.monthlyStickerSeed) private var seed

    func body(content: Content) -> some View {
        content.overlay {
            if let id, let seed {
                let isDog = stickerIsDog(for: id, seed: seed)
                ArtworkPrivacySticker(isDog: isDog)
            }
        }
    }

    private func stickerIsDog(for id: String, seed: UUID) -> Bool {
        var hasher = Hasher()
        hasher.combine(seed)
        hasher.combine(id)
        return hasher.finalize().isMultiple(of: 2)
    }
}

private struct MonthlySummaryShareSheet: UIViewControllerRepresentable {
    let images: [UIImage]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: images, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct MonthlySummaryAtmosphere: View {
    let exporting: Bool
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: theme == .day
                ? [Color(red: 1, green: 0.96, blue: 0.95), Color(red: 0.99, green: 0.88, blue: 0.93), Color(red: 0.92, green: 0.87, blue: 0.98)]
                : [Color(red: 0.10, green: 0.13, blue: 0.28), Color(red: 0.17, green: 0.13, blue: 0.33), Color(red: 0.29, green: 0.14, blue: 0.38)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [theme.palette.accent.opacity(theme == .day ? 0.15 : 0.32), .clear],
                           center: .init(x: 0.95, y: 0.85), startRadius: 15, endRadius: 330)
            TimelineView(.animation(minimumInterval: 1.0 / 14, paused: reduceMotion || exporting)) { timeline in
                Canvas(rendersAsynchronously: !exporting) { context, size in
                    let time = (reduceMotion || exporting) ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 630)
                    for index in 0..<28 {
                        let seed = Double(index)
                        let phase = (time / 18 + seed * 0.173).truncatingRemainder(dividingBy: 1)
                        let x = size.width * ((seed * 0.381).truncatingRemainder(dividingBy: 1))
                        let y = Double(size.height) * ((seed * 0.273).truncatingRemainder(dividingBy: 1))
                        if theme == .day {
                            var petal = context
                            petal.translateBy(x: x + sin(time * 0.7 + seed) * (reduceMotion ? 0 : 17), y: phase * Double(size.height))
                            petal.rotate(by: .radians(seed + time * 0.36))
                            petal.fill(Path(ellipseIn: CGRect(x: -6, y: -3, width: 12, height: 6)),
                                       with: .color(Color(red: 0.95, green: 0.58, blue: 0.70).opacity(0.54 * sin(phase * .pi))))
                        } else {
                            let pulse = 0.5 + 0.5 * sin(time * (1.35 + seed.truncatingRemainder(dividingBy: 4) * 0.31) + seed * 2.4)
                            let radius = (index.isMultiple(of: 4) ? 5.0 : 2.7) * (0.72 + pulse * 0.40)
                            let center = CGPoint(x: x + sin(time * 0.22 + seed) * 5, y: y)
                            let glow = Path(ellipseIn: CGRect(x: center.x - radius * 2, y: y - radius * 2, width: radius * 4, height: radius * 4))
                            context.fill(glow, with: .radialGradient(
                                Gradient(colors: [Color(red: 0.77, green: 0.70, blue: 1).opacity(pulse * 0.48), .clear]),
                                center: center, startRadius: 0, endRadius: radius * 2))
                            var star = Path()
                            for point in 0..<8 {
                                let angle = Double(point) * .pi / 4 - .pi / 2
                                let length = point.isMultiple(of: 2) ? radius : radius * 0.24
                                let tip = CGPoint(x: center.x + cos(angle) * length, y: y + sin(angle) * length)
                                if point == 0 { star.move(to: tip) } else { star.addLine(to: tip) }
                            }
                            star.closeSubpath()
                            context.fill(star, with: .color(Color(red: 0.93, green: 0.87, blue: 1).opacity(0.17 + pulse * 0.77)))
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}


@available(iOS 18, *)
private struct MonthlyMarker: TextAttribute {}

@available(iOS 18, *)
private struct MonthlyMarkerRenderer: TextRenderer {
    let color: Color

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            let markerBounds = line.filter { $0[MonthlyMarker.self] != nil }
                .reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }
            if !markerBounds.isNull {
                let ink = CGRect(x: markerBounds.minX - 3, y: markerBounds.minY,
                                 width: markerBounds.width + 3, height: markerBounds.height)
                context.fill(Path(roundedRect: ink, cornerRadius: 7), with: .color(color))
            }
            for run in line { context.draw(run) }
        }
    }
}

private struct MonthlyMarkerStyle: ViewModifier {
    let color: Color

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.textRenderer(MonthlyMarkerRenderer(color: color))
        } else {
            content
        }
    }
}
