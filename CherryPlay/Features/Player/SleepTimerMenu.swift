import SwiftUI

/// 三种播放器样式共用倒计时入口；只显示状态，计时和暂停由 PlaybackStore 处理。
struct SleepTimerMenu: View {
    var showsTitle = false
    var usesPopover = false
    var popoverArrowEdge: Edge = .bottom
    @Environment(PlaybackStore.self) private var player
    @State private var showingOptions = false
    private var presentation: Binding<Bool> { $showingOptions.transaction(playerPopupTransaction) }
    private var hasTimer: Bool { player.sleepTimerRemaining != nil || player.stopsAtTrackEnd }

    var body: some View {
        Group {
            if usesPopover {
                Button { presentation.wrappedValue.toggle() } label: { SleepTimerIndicator() }
                    .popover(isPresented: presentation, arrowEdge: popoverArrowEdge) {
                        CompactOptionPopover(rowCount: PlaybackStore.sleepTimerMinutes.count + (hasTimer ? 3 : 1), width: 192) {
                            if hasTimer {
                                Text(SleepTimerIndicator.status(for: player))
                                    .font(.caption)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .padding(.horizontal, 8)
                                CompactOptionRow(title: "取消定时停止", symbol: "xmark.circle") {
                                    player.cancelSleepTimer()
                                    presentation.wrappedValue = false
                                }
                            }
                            ForEach(PlaybackStore.sleepTimerMinutes, id: \.self) { minutes in
                                CompactOptionRow(title: "\(minutes) 分钟后暂停", symbol: "timer") {
                                    player.setSleepTimer(seconds: Double(minutes * 60))
                                    presentation.wrappedValue = false
                                }
                            }
                            CompactOptionRow(title: "曲末停止", symbol: "stop.circle", selected: player.stopsAtTrackEnd) {
                                player.stopAfterCurrentTrack()
                                presentation.wrappedValue = false
                            }
                        }
                    }
            } else {
                nativeMenu
            }
        }
        .accessibilityLabel("睡眠倒计时")
        .accessibilityValue(SleepTimerIndicator.status(for: player))
        .disabled(player.currentTrack == nil)
    }

    private var nativeMenu: some View {
        Menu {
            if let remaining = player.sleepTimerRemaining {
                Text("剩余 \(SleepTimerIndicator.timeLabel(remaining))，到时暂停")
            } else if player.stopsAtTrackEnd {
                Text("当前曲目结束后暂停")
            }
            if hasTimer {
                Button("取消定时停止", systemImage: "xmark.circle", role: .destructive) { player.cancelSleepTimer() }
            }
            Section("睡眠倒计时") {
                ForEach(PlaybackStore.sleepTimerMinutes, id: \.self) { minutes in
                    Button("\(minutes) 分钟后暂停", systemImage: "timer") {
                        player.setSleepTimer(seconds: Double(minutes * 60))
                    }
                }
                Button("曲末停止", systemImage: player.stopsAtTrackEnd ? "checkmark" : "stop.circle") {
                    player.stopAfterCurrentTrack()
                }
            }
        } label: {
            if showsTitle {
                Label("定时关闭", systemImage: "timer")
            } else {
                SleepTimerIndicator()
            }
        }
    }
}

struct PlayerSleepTimerButton: View {
    var toolHitWidth: CGFloat? = nil
    let action: () -> Void
    @Environment(PlaybackStore.self) private var player

    var body: some View {
        Button(action: action) {
            if let toolHitWidth {
                RosterToolIcon(symbol: "timer", active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth)
            } else {
                SleepTimerIndicator()
            }
        }
            .disabled(player.currentTrack == nil)
            .accessibilityLabel("睡眠倒计时")
            .accessibilityValue(SleepTimerIndicator.status(for: player))
    }
}

struct SleepTimerIndicator: View {
    @Environment(PlaybackStore.self) private var player

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: "timer")
            if let remaining = player.sleepTimerRemaining {
                Text(Self.timeLabel(remaining)).font(.system(size: 10, weight: .medium)).monospacedDigit()
            } else if player.stopsAtTrackEnd {
                Text("曲末").font(.system(size: 10, weight: .medium))
            }
        }.frame(width: 44, height: 44).contentShape(Rectangle())
    }

    static func status(for player: PlaybackStore) -> String {
        player.sleepTimerRemaining.map { "剩余 \(timeLabel($0))" }
            ?? (player.stopsAtTrackEnd ? "当前曲目结束后暂停" : "未开启")
    }

    static func timeLabel(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
