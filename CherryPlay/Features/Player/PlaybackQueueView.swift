import SwiftUI

/// 编辑当前播放快照；来源列表与稍后再听记录保持独立。
struct PlaybackQueueView: View {
    var openStory: ((UUID) -> Void)?
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var showingRepeatModes = false
    private var repeatModePresentation: Binding<Bool> { $showingRepeatModes.transaction(playerPopupTransaction) }
    @State private var originalIDs: [UUID] = []
    @State private var draft: [PlaybackQueueItem] = []
    @State private var saveError = false
    @State private var preparedWork: (id: UUID, contributors: String, cover: URL?)?
    private var items: [PlaybackQueueItem] { editing ? draft : player.queue }
    private var workRequest: HomeGreetingCatalog.Snapshot? {
        player.artworkSourceRequest ?? player.queue.first?.track.work.map(HomeGreetingCatalog.Snapshot.init)
    }

    var body: some View {
        let request = workRequest
        LibraryNavigationStack {
            List {
                    if let request { workCard(workID: request.id) }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Button {
                            if !editing, player.playQueueItem(id: item.id) { dismiss() }
                        } label: { row(item, position: index + 1) }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                    .onMove { draft.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { draft.remove(atOffsets: $0) }
                    .moveDisabled(!editing).deleteDisabled(!editing)
                    if items.isEmpty {
                        Text(editing ? "队列已清空，保存后生效。" : "当前没有排队音轨")
                            .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                    }

            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .contentMargins(.top, 8, for: .scrollContent)
            .background { HomeAtmosphere() }
            .environment(\.editMode, .constant(editing ? .active : .inactive))
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                ZStack {
                    Text("当前队列").font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 4) {
                        playbackModeButton
                        Spacer(minLength: 0)
                        if editing {
                            Button(action: cancelEditing) {
                                RosterToolIcon(symbol: "xmark", subdued: true, enlarged: true, pageAction: true)
                            }.accessibilityLabel("取消编辑")
                        }
                        editButton
                    }
                }
                .foregroundStyle(theme.palette.primaryText)
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.top, 20).padding(.bottom, 8)
            }
            .alert("队列已变化", isPresented: $saveError) {
                Button("重新编辑") {
                    originalIDs = player.queue.map(\.id); draft = player.queue
                }
                Button("取消编辑", role: .cancel) { editing = false; draft = [] }
            } message: { Text("当前队列在编辑期间发生变化，请重新读取后调整。") }
        }
        .tint(theme.palette.accent)
        .task(id: request) {
            preparedWork = nil
            guard let request else { return }
            let result = await HomeGreetingCatalog.shared.load([request], includingPeople: false, includingInformation: true)
            guard !Task.isCancelled, let info = result.information[request.id] else { return }
            let contributors = [info.actors, info.circle].filter { !$0.isEmpty }.joined(separator: " · ")
            preparedWork = (request.id, contributors, info.cover)
        }
    }

    private func workCard(workID: UUID) -> some View {
        let info = preparedWork?.id == workID ? preparedWork : nil
        let currentTrack = player.currentTrack
        let first = player.queue.first
        let title = currentTrack?.workTitle ?? first?.track.work?.displayTitle(fallback: "作品") ?? "作品"
        let cover = currentTrack == nil ? first?.cover : currentTrack?.coverURL
        return Button { openStory?(workID) } label: {
            LibraryListCard(cover: info?.cover ?? cover) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).workNamePrivacy().font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.palette.primaryText).lineLimit(2)
                    if let contributors = info?.contributors, !contributors.isEmpty {
                        Text(contributors).font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .disabled(editing || openStory == nil)
        .accessibilityHint("打开故事卡片")
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
    }

    private func cancelEditing() {
        editing = false
        draft = []
    }

    private var editButton: some View {
        Button {
            if editing {
                if player.editQueue(expectedIDs: originalIDs, orderedIDs: draft.map(\.id)) {
                    cancelEditing()
                } else { saveError = true }
            } else {
                originalIDs = player.queue.map(\.id)
                draft = player.queue
                editing = true
            }
        } label: {
            RosterToolIcon(symbol: editing ? "checkmark" : "square.and.pencil", active: editing,
                           subdued: true, enlarged: true, pageAction: true)
        }
        .accessibilityLabel(editing ? "保存队列" : "编辑顺序")
        .disabled(!editing && player.queue.isEmpty)
    }

    private var playbackModeTitle: String {
        if player.shufflesQueue { return "随机播放" }
        if player.repeatsCurrentTrack { return "单曲循环" }
        if player.repeatsQueue { return "列表循环" }
        return "顺序播放"
    }

    private var playbackModeButton: some View {
        Button { repeatModePresentation.wrappedValue.toggle() } label: {
            RosterToolIcon(symbol: "list.bullet", active: playbackModeTitle != "顺序播放",
                           subdued: true, enlarged: true)
        }
        .disabled(editing)
        .accessibilityLabel("播放方式")
        .accessibilityValue(playbackModeTitle)
        .popover(isPresented: repeatModePresentation, arrowEdge: .top) {
            CompactOptionPopover(rowCount: 4) {
                playbackModeOption("顺序播放", symbol: "arrow.down")
                playbackModeOption("单曲循环", symbol: "repeat.1", single: true)
                playbackModeOption("列表循环", symbol: "repeat", list: true)
                playbackModeOption("随机播放", symbol: "shuffle", shuffle: true)
            }
        }
    }

    private func playbackModeOption(_ title: String, symbol: String, single: Bool = false, list: Bool = false, shuffle: Bool = false) -> some View {
        CompactOptionRow(title: title, symbol: symbol, selected: playbackModeTitle == title) {
            player.setRepeatMode(single: single, list: list, shuffle: shuffle)
            repeatModePresentation.wrappedValue = false
        }
    }

    private func row(_ item: PlaybackQueueItem, position: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.id == player.currentTrack?.id ?
                (player.isPlaying ? "speaker.wave.2.fill" : "pause.fill") : "music.note")
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(position) · \(item.groupTitle) · \(item.track.duration.map(WorkPresentation.timeLabel) ?? "—")")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
            Spacer(minLength: 0)
            if item.id == player.currentTrack?.id {
                Image(systemName: "checkmark").accessibilityLabel("当前音轨")
            }
        }.foregroundStyle(item.id == player.currentTrack?.id ? theme.palette.accent : theme.palette.primaryText)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .appGlass(radius: 16).contentShape(Rectangle())
    }
}
