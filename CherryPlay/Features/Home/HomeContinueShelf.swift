import SwiftUI
import SwiftData

/// 进度与字幕的频繁刷新只作用于播放区域，不触发首页全体人物／标签整理。
struct HomeContinueShelf: View {
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    let entries: [PickEntry]
    let peopleLoaded: Bool
    @Environment(PlaybackStore.self) private var player
    @Environment(\.showPlayer) private var showPlayer
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var modelContext
    var body: some View {
        HomeSection(title: "继续指名", accessory: {
            if let workID = player.currentTrack?.workID {
                NavigationLink(value: LibraryRoute.work(workID)) {
                    sectionActionLabel("查看作品")
                }.buttonStyle(.plain)
                    .accessibilityHint("打开当前音轨所属的故事详情")
            }
        }) {
            if let track = player.currentTrack {
                HomeArtworkCard(cover: track.coverURL, minimumHeight: 132, leadingFraction: 0.40, contentPadding: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button { showPlayer() } label: {
                            Group {
                                if let title = HomeContinueTitle.resolve(workID: track.workID, workTitle: track.workTitle,
                                                                        entries: entries, peopleLoaded: peopleLoaded, hidesWorkName: hideWorkNames) {
                                    Text(title).font(.headline).lineLimit(2)
                                } else if !peopleLoaded {
                                    Color.clear.frame(height: 24).accessibilityHidden(true)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).accessibilityHint("打开播放器")
                            .padding(.top, 4)
                        Text(player.currentSubtitle?.text ?? "暂无字幕台词")
                            .font(.caption).lineLimit(3, reservesSpace: true)
                            .foregroundStyle(theme.palette.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(theme.palette.surface.opacity(0.24), in: RoundedRectangle(cornerRadius: 10))
                        continuePlaybackControls
                    }
                }
            } else if !player.isRestoring && player.restorationMessage == nil {
                emptyShelf("从花名册里的资料库选一条音轨，开始今天的陪伴。")
            }
            if player.isRestoring { ProgressView("正在恢复收听位置…") }
            else if let message = player.restorationMessage {
                Text(message).font(.footnote).foregroundStyle(theme.palette.secondaryText)
                Button("重试恢复收听位置") { Task { await player.restoreLastTrack(context: modelContext) } }
            }
        }
    }

    /// 时间不参与按钮对齐：以进度条自身的中心作为共同对齐线。
    private var continuePlaybackControls: some View {
        HStack(alignment: .continueProgressCenter, spacing: 8) {
            VStack(spacing: 6) {
                ProgressView(value: min(max(player.currentTime, 0), max(player.duration, 1)),
                             total: max(player.duration, 1))
                    .tint(theme.palette.accent)
                    .frame(maxWidth: .infinity)
                    .alignmentGuide(.continueProgressCenter) { $0[VerticalAlignment.center] }
                HStack {
                    Text(playbackTime(player.currentTime))
                    Spacer(minLength: 0)
                    Text(playbackTime(player.duration))
                }
                .font(.caption2).monospacedDigit().foregroundStyle(theme.palette.secondaryText)
            }
            Button { player.togglePlayback() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .foregroundStyle(theme.palette.surface)
                    .background(theme.palette.accent, in: Circle())
                    .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            .alignmentGuide(.continueProgressCenter) { $0[VerticalAlignment.center] }
        }
        .padding(.top, 4)
    }

    private func sectionActionLabel(_ title: String) -> some View {
        Text(title).font(.caption2.weight(.medium))
            .foregroundStyle(theme.palette.secondaryText)
            .padding(.horizontal, 10).frame(minHeight: 26)
            .homeGlass(radius: 13, showsFlowers: false, softEdges: true)
            // 扩大点击范围后抵消布局留白，角标不会把题头撑成44点高。
            .padding(.vertical, (AppLayout.interactionHeight - 26) / 2)
            .contentShape(Rectangle())
            .padding(.vertical, -(AppLayout.interactionHeight - 26) / 2)
    }

    private func emptyShelf(_ message: String) -> some View {
        Text(message).font(.footnote).foregroundStyle(theme.palette.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
    }
    private func playbackTime(_ seconds: Double) -> String {
        let value = seconds.isFinite ? Int(min(max(0, seconds), Double(Int.max / 2))) : 0
        return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
            : String(format: "%02d:%02d", value / 60, value % 60)
    }
}

private enum ContinueProgressCenter: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
}

private extension VerticalAlignment {
    static let continueProgressCenter = VerticalAlignment(ContinueProgressCenter.self)
}

/// 来源尚未整理时不把作品名当成人物名；确定没有关联人物后才使用作品标题。
enum HomeContinueTitle {
    static func resolve(workID: UUID, workTitle: String, entries: [PickEntry], peopleLoaded: Bool, hidesWorkName: Bool = false) -> String? {
        if let person = entries.first(where: { $0.workIDs.contains(workID) }) { return person.name }
        return peopleLoaded && !hidesWorkName ? workTitle : nil
    }
}
