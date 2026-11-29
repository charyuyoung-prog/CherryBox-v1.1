import Foundation
import MediaPlayer
import UIKit

nonisolated enum NowPlayingAction: Sendable {
    case play, pause, toggle, previous, next
    case seek(Double), skip(Double)
}

/// 系统锁屏/控制中心信息与操作共用现有播放器，不另建播放队列。
@MainActor
final class NowPlayingController {
    static let artworkPrivacyKey = "privacy.lockScreenArtwork"
    private weak var player: PlaybackStore?
    private var targets: [(MPRemoteCommand, Any)] = []
    private var hasPublished = false
    private var artworkTrackID: UUID?
    private var artworkFileRevision: UInt64?
    private var artworkURL: URL?
    private var artworkIsPrivate: Bool?
    private var artwork: MPMediaItemArtwork?

    init(player: PlaybackStore) {
        self.player = player
        let commands = MPRemoteCommandCenter.shared()
        register(commands.playCommand) { _ in .play }
        register(commands.pauseCommand) { _ in .pause }
        register(commands.togglePlayPauseCommand) { _ in .toggle }
        register(commands.previousTrackCommand) { _ in .previous }
        register(commands.nextTrackCommand) { _ in .next }
        register(commands.changePlaybackPositionCommand) { event in
            (event as? MPChangePlaybackPositionCommandEvent).map { .seek($0.positionTime) }
        }
        Self.updateSeekIntervals()
        register(commands.skipBackwardCommand) { event in
            (event as? MPSkipIntervalCommandEvent).map { .skip(-$0.interval) }
        }
        register(commands.skipForwardCommand) { event in
            (event as? MPSkipIntervalCommandEvent).map { .skip($0.interval) }
        }
    }

    isolated deinit {
        for (command, target) in targets { command.removeTarget(target) }
        if hasPublished { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
    }

    private func register(_ command: MPRemoteCommand,
                          action: @escaping @Sendable (MPRemoteCommandEvent) -> NowPlayingAction?) {
        command.isEnabled = false
        let target = command.addTarget { [weak self] event in
            guard let action = action(event) else { return .commandFailed }
            return Self.onMain { self?.handle(action) ?? .noSuchContent }
        }
        targets.append((command, target))
    }

    /// 系统命令可能来自后台线程；返回真实执行结果，不提前报告成功。
    private nonisolated static func onMain(_ action: @MainActor @Sendable () -> MPRemoteCommandHandlerStatus) -> MPRemoteCommandHandlerStatus {
        if Thread.isMainThread { return MainActor.assumeIsolated { action() } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { action() } }
    }

    func handle(_ action: NowPlayingAction) -> MPRemoteCommandHandlerStatus {
        guard hasPublished, let player, player.currentTrack != nil else { return .noSuchContent }
        switch action {
        case .play: return player.resume() ? .success : .commandFailed
        case .pause: player.pause()
        case .toggle:
            if player.isPlaying { player.pause() }
            else { return player.resume() ? .success : .commandFailed }
        case .previous, .next:
            let previousID = player.currentTrack?.id
            if case .previous = action {
                guard player.canPlayPrevious else { return .noSuchContent }
                player.playPrevious()
            } else {
                guard player.canPlayNext else { return .noSuchContent }
                player.playNext()
            }
            return player.currentTrack?.id != previousID ? .success : .commandFailed
        case .seek(let seconds):
            guard seconds.isFinite else { return .commandFailed }
            player.seek(to: seconds)
        case .skip(let seconds):
            guard seconds.isFinite else { return .commandFailed }
            player.seek(to: player.currentTime + seconds)
        }
        return .success
    }

    static func updateSeekIntervals() {
        let commands = MPRemoteCommandCenter.shared()
        commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: PlaybackSeekPreferences.seconds(for: PlaybackSeekPreferences.backwardKey))]
        commands.skipForwardCommand.preferredIntervals = [NSNumber(value: PlaybackSeekPreferences.seconds(for: PlaybackSeekPreferences.forwardKey))]
    }

    func update(hasStarted: Bool, isAvailable: Bool) {
        let commands = MPRemoteCommandCenter.shared()
        Self.updateSeekIntervals()
        guard let player, isAvailable, let track = player.currentTrack else { clear(); return }
        // 冷启动只准备，不抢占系统正在播放信息；首次实际播放后才发布。
        guard hasStarted || hasPublished else { return }
        let isPrivate = UserDefaults.standard.object(forKey: Self.artworkPrivacyKey) as? Bool ?? true
        let fileRevision = isPrivate ? 0 : MediaContentChanges.shared.version(for: track.workID).artwork
        if artworkTrackID != track.id || artworkIsPrivate != isPrivate || artworkURL != track.coverURL || artworkFileRevision != fileRevision {
            artworkTrackID = track.id
            artworkFileRevision = fileRevision
            artworkIsPrivate = isPrivate
            artworkURL = track.coverURL
            let image = isPrivate ? LockScreenArtwork.randomCat() : LockScreenArtwork.cover(at: track.coverURL)
            artwork = image.map { image in MPMediaItemArtwork(boundsSize: image.size) { _ in image } }
        }
        let hidesTitle = isPrivate
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: hidesTitle ? "CherryBox" : track.title,
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? Double(player.playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(player.playbackRate)
        ]
        if !hidesTitle && !UserDefaults.standard.bool(forKey: WorkNamePrivacy.key) { info[MPMediaItemPropertyAlbumTitle] = track.workTitle }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        hasPublished = true
        for (command, _) in targets { command.isEnabled = true }
        commands.previousTrackCommand.isEnabled = player.canPlayPrevious
        commands.nextTrackCommand.isEnabled = player.canPlayNext
    }

    private func clear() {
        if hasPublished { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        hasPublished = false
        artwork = nil
        artworkTrackID = nil
        artworkFileRevision = nil
        artworkIsPrivate = nil
        artworkURL = nil
        for (command, _) in targets { command.isEnabled = false }
    }
}
