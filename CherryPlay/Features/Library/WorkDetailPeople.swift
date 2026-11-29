import SwiftUI
import SwiftData

/// 「相关」中的角色卡与社团/CV入口，复用花名册列表卡和既有导航。
struct WorkDetailPeople: View {
    let work: Work
    let overview: WorkOverview
    let preparedPeople: PreparedPeople
    @Environment(\.appTheme) private var theme
    @Environment(LibraryNavigation.self) private var navigation
    @State private var createdRole: PickEntry?
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var catalog: HomeGreetingCatalog.Result?
    private var entries: [PickEntry] { preparedPeople.entries }
    private var loading: Bool { !preparedPeople.ready }
    @State private var preparedListening = ObservedPreparation([Double]())
    @State private var selectingCharacter = false
    @State private var creatingCharacter = false

    private var actors: [String] { WorkCV.names(overview: overview, customCV: work.customCV, customCVAliases: work.customCVAliases) }
    private var circles: [String] { LibraryWorkInfo.circleNames(in: overview) }
    var body: some View {
        // 保持可见作品顺序，来回切换故事可以复用同一份人物来源索引。
        let visibleWorks = works.contains { $0.id == work.id } ? works : works + [work]
        let request = HomeGreetingCatalog.Snapshot.unique(visibleWorks)
        return cardContent
            .task(id: request) { await load(request) }
            .preparePeople(catalog == nil ? nil : preparedPeople,
                           automatic: catalog?.automatic ?? [], sources: catalog?.sources ?? [],
                           profiles: profiles, workID: work.id)
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { circleButton; actorButton }
                VStack(spacing: 6) { circleButton; actorButton }
            }
            if entries.count == 1, let entry = entries.first {
                PersonNavigationLink(entry: entry) {
                    RosterCharacterCard(entry: entry.usingSource(work.id), mode: .list)
                }.buttonStyle(.plain)
            } else if entries.count > 1 {
                Button { selectingCharacter = true } label: {
                    multipleCharacters
                }.buttonStyle(.plain)
            } else {
                Button { creatingCharacter = true } label: {
                    multipleCharacters
                }.buttonStyle(.plain).disabled(loading)
            }
            listeningSummary
            ListeningCheckInCalendar(works: [work])
            if let catalog, catalog.unreadableSources > 0 {
                Text("部分角色资料读取失败").font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }
        .sheet(isPresented: $creatingCharacter, onDismiss: {
            if let createdRole { navigation.openPerson(createdRole); self.createdRole = nil }
        }) { PickProfileCreateSheet(requiredWork: work) { createdRole = $0 } }
        .sheet(isPresented: $selectingCharacter) {
            LibraryNavigationStack {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(entries) { entry in
                            PersonNavigationLink(entry: entry) {
                                RosterCharacterCard(entry: entry.usingSource(work.id), mode: .list)
                            }.buttonStyle(.plain)
                        }
                    }.padding(20)
                }.background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText)
                    .navigationTitle("选择关联角色").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { selectingCharacter = false } } }
            }
        }
    }

    private var listeningSummary: some View {
        let calendar = ListeningHistory.calendar
        let today = calendar.startOfDay(for: Date())
        let start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? Date()
        let interval = DateInterval(start: start, end: end)
        let recent = preparedListening.value.first ?? 0
        return HStack(spacing: 16) {
            metric("近7日收听", seconds: recent)
            metric("累计收听", seconds: preparedListening.value.last ?? 0)
        }.prepareObserved(preparedListening, input: interval) { [work, interval] in
            [ListeningStatistics.seconds(work, during: interval), ListeningStatistics.seconds(work)]
        }
    }

    private func metric(_ title: String, seconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(theme.palette.secondaryText)
            Text(ListeningHistory.hoursMinutes(seconds)).font(.system(.title2, design: .rounded).weight(.medium)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 72, alignment: .leading).padding(16).appGlass()
    }

    private var circleButton: some View {
        Group {
            if circles.count == 1, let circle = circles.first {
                categoryLink(.circles, name: circle) { destinationLabel("社团作品", symbol: "building.2") }
            } else {
                Menu {
                    ForEach(circles, id: \.self) { circle in categoryLink(.circles, name: circle) { Text(circle) } }
                } label: { destinationLabel("社团作品", symbol: "building.2") }.disabled(circles.isEmpty)
            }
        }.buttonStyle(.plain)
    }
    private var actorButton: some View {
        Group {
            if actors.count == 1, let actor = actors.first {
                categoryLink(.actors, name: actor) { destinationLabel("CV 作品", symbol: "person.wave.2") }
            } else {
                Menu {
                    ForEach(actors, id: \.self) { actor in categoryLink(.actors, name: actor) { Text(actor) } }
                } label: { destinationLabel("CV 作品", symbol: "person.wave.2") }.disabled(actors.isEmpty)
            }
        }.buttonStyle(.plain)
    }
    private func categoryLink<Label: View>(_ category: LibraryCategory, name: String, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink(value: LibraryRoute.category(LibraryCategoryFilter(category: category, name: name))) { label() }
    }
    private var destinationInk: Color { theme == .day ? PickTagColor.rose.ink(for: theme) : theme.palette.accent }

    private func destinationLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.subheadline)
            .foregroundStyle(destinationInk)
            .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 12)
            .appGlass(radius: 16)
    }

    private var multipleCharacters: some View {
        RelatedItemsSummaryCard(title: "关联角色", countText: loading ? "正在读取角色" : "\(entries.count) 位角色",
                                hint: entries.isEmpty ? "添加或关联角色" : "打开关联角色列表")
    }

    private func load(_ request: [HomeGreetingCatalog.Snapshot]) async {
        let loaded = await HomeGreetingCatalog.shared.load(request)
        guard !Task.isCancelled else { return }
        catalog = loaded
    }
}
