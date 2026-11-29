import SwiftUI
import Observation
import SwiftData

/// 栈中只放轻量身份，不放View、SwiftData模型、查询结果或整份人物摘录。
enum LibraryRoute: Hashable {
    case story(UUID, showsMiniPlayer: Bool)
    case profile(PersonTarget)
    case category(LibraryCategoryFilter)
    case workList(UUID)
    case trackCollection(UUID)
    case tag(TagTarget)

    struct PersonTarget: Hashable {
        let token: UUID
        let personID: String
    }
    struct TagTarget: Hashable {
        let token: UUID
        let tag: PickTag
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.token == rhs.token && lhs.tag == rhs.tag }
        func hash(into hasher: inout Hasher) { hasher.combine(token); hasher.combine(tag.id) }
    }
    static func work(_ id: UUID, showsMiniPlayer: Bool = false) -> Self { .story(id, showsMiniPlayer: showsMiniPlayer) }
}

/// 每个标签页／弹窗独占一个返回栈；人物纯值摘录只在点击时暂存，返回后释放。
@MainActor @Observable final class LibraryNavigation {
    var path: [LibraryRoute] = [] { didSet { releasePoppedSeeds() } }
    struct PersonSeed {
        let entry: PickEntry
        let showsMiniPlayer: Bool
        let tagSuggestions: [PickTag]
    }
    @ObservationIgnored private var people: [UUID: PersonSeed] = [:]
    @ObservationIgnored private var tagCatalogs: [UUID: PreparedPickCatalog] = [:]
    var retainedPersonCount: Int { people.count }
    var retainedTagCatalogCount: Int { tagCatalogs.count }

    func openPerson(_ entry: PickEntry, showsMiniPlayer: Bool = false, tagSuggestions: [PickTag] = []) {
        if case .profile(let current) = path.last, current.personID == entry.id { return }
        let target = LibraryRoute.PersonTarget(token: UUID(), personID: entry.id)
        people[target.token] = PersonSeed(entry: entry, showsMiniPlayer: showsMiniPlayer, tagSuggestions: tagSuggestions)
        path.append(.profile(target))
    }
    func person(for target: LibraryRoute.PersonTarget) -> PersonSeed? {
        guard let seed = people[target.token], seed.entry.id == target.personID else { return nil }
        return seed
    }
    func openTag(_ tag: PickTag, catalog: PreparedPickCatalog? = nil) {
        if case .tag(let current) = path.last, current.tag.id == tag.id { return }
        let target = LibraryRoute.TagTarget(token: UUID(), tag: tag)
        if let catalog { tagCatalogs[target.token] = catalog }
        path.append(.tag(target))
    }
    func catalog(for target: LibraryRoute.TagTarget) -> PreparedPickCatalog? { tagCatalogs[target.token] }
    func popToRoot() { path.removeAll() }
    private func releasePoppedSeeds() {
        let active = Set(path.compactMap { route -> UUID? in
            if case .profile(let target) = route { return target.token }
            return nil
        })
        people = people.filter { active.contains($0.key) }
        let tags = Set(path.compactMap { route -> UUID? in
            if case .tag(let target) = route { return target.token }
            return nil
        })
        tagCatalogs = tagCatalogs.filter { tags.contains($0.key) }
    }
}

/// 所有独立导航栈在非懒加载根内容注册同一套路由，来源页不负责构造浏览目标。
struct LibraryNavigationStack<Content: View>: View {
    private let navigation: LibraryNavigation?
    private let content: Content
    @State private var localNavigation = LibraryNavigation()

    init(navigation: LibraryNavigation? = nil, @ViewBuilder content: () -> Content) {
        self.navigation = navigation
        self.content = content()
    }
    var body: some View {
        @Bindable var navigation = navigation ?? localNavigation
        NavigationStack(path: $navigation.path) {
            content.navigationDestination(for: LibraryRoute.self) { route in
                LibraryRouteDestination(route: route)
            }
        }.environment(navigation)
    }
}

private struct LibraryRouteDestination: View {
    let route: LibraryRoute
    @Environment(LibraryNavigation.self) private var navigation
    var body: some View {
        switch route {
        case .story(let id, let mini): WorkDetailDestination(workID: id, showsMiniPlayer: mini)
        case .profile(let target):
            if let person = navigation.person(for: target) {
                PickDetailView(entry: person.entry, showsMiniPlayer: person.showsMiniPlayer, tagSuggestions: person.tagSuggestions)
            } else {
                ContentUnavailableView("人物已不可用", systemImage: "person.crop.circle.badge.questionmark")
            }
        case .category(let filter): LibraryView(importedWork: .constant(nil), categoryFilter: filter)
        case .workList(let id): WorkListDestination(id: id)
        case .trackCollection(let id): TrackCollectionDestination(id: id)
        case .tag(let target): PickTagCollectionView(tag: target.tag, preparedCatalog: navigation.catalog(for: target))
        }
    }
}

private struct WorkListDestination: View {
    @Query private var lists: [WorkList]
    init(id: UUID) { _lists = Query(filter: #Predicate<WorkList> { $0.id == id }) }
    var body: some View {
        if let list = lists.first, !list.isDeleted { WorkListDetailView(list: list) }
        else { ContentUnavailableView("收藏夹已不可用", systemImage: "folder.badge.questionmark") }
    }
}

private struct TrackCollectionDestination: View {
    @Query private var lists: [TrackCollection]
    init(id: UUID) { _lists = Query(filter: #Predicate<TrackCollection> { $0.id == id }) }
    var body: some View {
        if let list = lists.first, !list.isDeleted { TrackCollectionDetailView(list: list) }
        else { ContentUnavailableView("播放列表已不可用", systemImage: "folder.badge.questionmark") }
    }
}

/// 标签与视觉仍由调用方提供；只在点击事件提交人物导航，不在绘制中登记摘录。
struct PersonNavigationLink<Label: View>: View {
    let entry: PickEntry
    var showsMiniPlayer = false
    var tagSuggestions: [PickTag] = []
    @ViewBuilder let label: () -> Label
    @Environment(LibraryNavigation.self) private var navigation

    var body: some View {
        Button { [navigation, entry, showsMiniPlayer, tagSuggestions] in
            navigation.openPerson(entry, showsMiniPlayer: showsMiniPlayer, tagSuggestions: tagSuggestions)
        } label: { label() }
    }
}

struct TagNavigationLink<Label: View>: View {
    let tag: PickTag
    var catalog: PreparedPickCatalog? = nil
    @ViewBuilder let label: () -> Label
    @Environment(LibraryNavigation.self) private var navigation
    var body: some View {
        Button { [navigation, tag, catalog] in navigation.openTag(tag, catalog: catalog) } label: { label() }
    }
}
