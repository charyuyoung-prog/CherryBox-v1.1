import SwiftUI
import SwiftData

/// 导航仅携带UUID；进入后按身份查一部作品，不捕获来源页和整库模型图。
struct WorkDetailDestination: View {
    let workID: UUID
    var showsMiniPlayer = false
    @Query private var works: [Work]
    @Environment(\.showPlayer) private var showPlayer
    init(workID: UUID, showsMiniPlayer: Bool = false) {
        self.workID = workID; self.showsMiniPlayer = showsMiniPlayer
        _works = Query(filter: #Predicate<Work> { $0.id == workID })
    }
    var body: some View {
        Group {
            if let work = works.first, !work.isDeleted {
                WorkDetailView(work: work)
            } else {
                ContentUnavailableView("作品已不可用", systemImage: "doc.questionmark")
            }
        }.safeAreaInset(edge: .bottom) {
            if showsMiniPlayer { MiniPlayerView { showPlayer() } }
        }
    }
}
