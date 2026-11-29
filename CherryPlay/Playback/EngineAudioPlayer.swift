import AVFoundation
import Darwin

/// 原生音频链路：流式解码和倍速；不读写资料库。
/// 定位和结束回调使用同一代调度身份，避免旧回调结束新播放。
@MainActor
final class EngineAudioPlayer {
    let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let speed = AVAudioUnitTimePitch()
    private var remote: AVPlayer?
    private var presentsVideo = false
    var videoPlayer: AVPlayer? { presentsVideo ? remote : nil }
    private var resource: OpenListAudioResource?
    private var remoteDuration = 0.0
    private var remoteSeekID = UUID()
    private var remoteSeekingTime: Double?
    private var remoteEnd: NSObjectProtocol?
    private var remoteStatus: NSKeyValueObservation?
    var onFailure: ((Error) -> Void)?
    var streamReceivedBytes: Int64 { resource?.receivedBytes ?? 0 }
    var hasFailed: Bool { remote?.currentItem?.status == .failed }
    var isBuffering: Bool { remote != nil && (remoteSeekingTime != nil || remote?.timeControlStatus == .waitingToPlayAtSpecifiedRate) }
    var isRendering: Bool { remote.map { remoteSeekingTime == nil && $0.timeControlStatus == .playing } ?? isPlaying }
    private var file: AVAudioFile?
    private var startFrame: AVAudioFramePosition = 0
    private var generation = UUID()
    private var scheduled = false
    private var pausedTime = 0.0
    private var clockAnchor: Double?
    private var pendingPlaybackHostTime: UInt64?
    private(set) var isPlaying = false
    var onFinished: (() -> Void)?
    var onConfigurationChange: (() -> Void)?
    private var configurationObserver: NSObjectProtocol?
    private var lastRenderedTime = 0.0
    var duration: Double { if remote != nil { return remoteDuration }; return file.map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0 }
    var channelCount: AVAudioChannelCount { file?.processingFormat.channelCount ?? 0 }
    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set {
            let value = newValue.isFinite ? min(1, max(0, newValue)) : 0
            engine.mainMixerNode.outputVolume = value; remote?.volume = value
        }
    }
    var rate: Float {
        get { speed.rate }
        set {
            guard newValue.isFinite, (0.5...2.0).contains(newValue) else { return }
            pausedTime = currentTime
            clockAnchor = renderClock
            speed.rate = newValue
            speed.bypass = newValue == 1
            if isPlaying { remote?.playImmediately(atRate: newValue) }
        }
    }
    /// 输出渲染时钟比 playerTime 更适合字幕：倍速节点会预读取一段输入。
    /// 暂停、定位和变速后重设基准；实时输出用帧的主机时间，离线输出用样本帧。
    var currentTime: Double {
        if let remote {
            if let remoteSeekingTime { return remoteSeekingTime }
            let seconds = remote.currentTime().seconds
            return seconds.isFinite ? min(duration, max(0, seconds)) : 0
        }
        guard isPlaying, let clock = renderClock else { return pausedTime }
        guard engine.isRunning else { return lastRenderedTime }
        guard let clockAnchor else { self.clockAnchor = clock; return pausedTime }
        guard clock >= clockAnchor else { return lastRenderedTime }
        lastRenderedTime = min(duration, max(0, pausedTime + (clock - clockAnchor) * Double(rate)))
        return lastRenderedTime
    }
    private var renderClock: Double? {
        if engine.isInManualRenderingMode {
            return Double(engine.manualRenderingSampleTime) / engine.manualRenderingFormat.sampleRate
        }
        guard let time = engine.outputNode.lastRenderTime, time.isHostTimeValid else { return nil }
        // 实时输出可提前渲染，样本帧时间也可能因定位跳变；字幕按该帧的主机时间对齐，
        // 已排到未来的输出帧最多显示到当前实际时间。离线渲染仍使用上方的样本帧时钟。
        let clock = AVAudioTime.seconds(forHostTime: min(time.hostTime, mach_absolute_time()))
        if let started = pendingPlaybackHostTime {
            // engine.start 后 lastRenderTime 可能还是暂停前的旧帧，不能拿它作续播基准。
            guard time.hostTime >= started else { return nil }
            clockAnchor = AVAudioTime.seconds(forHostTime: started)
            pendingPlaybackHostTime = nil
        }
        return clock
    }

    /// 由现有系统播放信息刷新节奏采样，不增加定时器或调整时钟。
    func tracePlaybackClock() {
        #if DEBUG
        guard PerformanceTrace.isEnabled, isPlaying else { return }
        let input = node.lastRenderTime.flatMap { node.playerTime(forNodeTime: $0) }
        let inputPosition = input.map { Double(startFrame) / ($0.sampleRate) + Double($0.sampleTime) / $0.sampleRate } ?? -1
        PerformanceTrace.playbackClock(position: currentTime, render: renderClock ?? -1,
                                       input: inputPosition, latency: node.outputPresentationLatency, rate: rate)
        #endif
    }

    init() {
        engine.attach(node)
        engine.attach(speed)
        volume = 0
        speed.pitch = 0
        speed.bypass = true
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                         object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.remote == nil else { return }
                self.onConfigurationChange?()
            }
        }
    }

    isolated deinit {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        resource?.invalidate(); remote?.pause()
        if let remoteEnd { NotificationCenter.default.removeObserver(remoteEnd) }
        node.stop(); engine.stop()
    }

    func prepare(url: URL, presentsVideo: Bool = false) throws {
        if presentsVideo {
            let asset = AVURLAsset(url: url)
            let duration = asset.duration.seconds
            guard duration.isFinite, duration > 0, asset.isPlayable else {
                throw CocoaError(.fileReadCorruptFile)
            }
            stop()
            prepareAsset(asset, duration: duration, presentsVideo: true)
            return
        }
        let candidate = try AVAudioFile(forReading: url)
        guard candidate.length > 0, candidate.processingFormat.sampleRate > 0,
              (1...2).contains(candidate.processingFormat.channelCount) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        stop()
        file = candidate
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(speed)
        let format = candidate.processingFormat
        try connect(node, to: speed, format: format)
        try connect(speed, to: engine.mainMixerNode, format: format)
    }

    func prepareRemote(url: URL, entry: OpenListEntry, connection: OpenListConnection, presentsVideo: Bool = false) async throws {
        let resource = try OpenListAudioResource(url: url, entry: entry, connection: connection)
        self.resource = resource
        do {
            let time = try await resource.asset.load(.duration)
            try Task.checkCancellation()
            guard time.seconds.isFinite, time.seconds > 0,
                  try await resource.asset.load(.isPlayable) else { throw CocoaError(.fileReadCorruptFile) }
            prepareAsset(resource.asset, duration: time.seconds, presentsVideo: presentsVideo)
            resource.bind(duration: time.seconds) { [weak self] in self?.currentTime ?? 0 }
        } catch { resource.invalidate(); self.resource = nil; throw error }
    }

    private func prepareAsset(_ asset: AVURLAsset, duration: Double, presentsVideo: Bool) {
        remoteDuration = duration
        self.presentsVideo = presentsVideo
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5
        let player = AVPlayer(playerItem: item)
        player.volume = volume
        player.automaticallyWaitsToMinimizeStalling = true
        remote = player
        remoteStatus = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let error = item.error ?? CocoaError(.fileReadUnknown)
            Task { @MainActor [weak self] in self?.onFailure?(error) }
        }
        remoteEnd = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
            object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPlaying, self.remoteSeekingTime == nil else { return }
                self.isPlaying = false
                self.onFinished?()
            }
        }
    }

    func play() throws {
        guard !isPlaying else { return }
        if let remote {
            if remote.currentItem?.status == .failed { throw remote.currentItem?.error ?? CocoaError(.fileReadUnknown) }
            if currentTime >= duration { try seek(to: 0) }
            remote.playImmediately(atRate: rate); isPlaying = true; return
        }
        guard file != nil else { throw CocoaError(.fileReadNoSuchFile) }
        if pausedTime >= duration { try seek(to: 0) }
        if !scheduled { schedule() }
        if !engine.isRunning { engine.prepare(); try engine.start() }
        lastRenderedTime = pausedTime
        pendingPlaybackHostTime = engine.isInManualRenderingMode ? nil : mach_absolute_time()
        clockAnchor = engine.isInManualRenderingMode ? renderClock : nil
        try startNode()
        isPlaying = true
    }

    func pause() {
        if let remote { remote.pause(); isPlaying = false; return }
        pausedTime = currentTime
        node.pause()
        engine.pause()
        isPlaying = false
        clockAnchor = nil
        pendingPlaybackHostTime = nil
    }

    func stop() {
        remoteSeekID = UUID(); remoteSeekingTime = nil
        presentsVideo = false
        remote?.pause(); remote?.replaceCurrentItem(with: nil); remote = nil
        resource?.invalidate(); resource = nil; remoteStatus = nil
        if let remoteEnd { NotificationCenter.default.removeObserver(remoteEnd) }; remoteEnd = nil
        generation = UUID()
        isPlaying = false
        scheduled = false
        node.stop()
        engine.stop()
        startFrame = 0
        pausedTime = 0
        lastRenderedTime = 0
        clockAnchor = nil
        pendingPlaybackHostTime = nil
    }

    func seek(to seconds: Double) throws {
        if let remote, seconds.isFinite {
            let identity = UUID(); remoteSeekID = identity
            let target = min(duration, max(0, seconds)); remoteSeekingTime = target
            remote.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                Task { @MainActor [weak self] in
                    guard let self, self.remoteSeekID == identity else { return }
                    self.remoteSeekingTime = nil
                    if !finished { self.onFailure?(CocoaError(.fileReadUnknown)) }
                }
            }
            return
        }
        guard let file, seconds.isFinite else { return }
        let wasPlaying = isPlaying
        generation = UUID()
        pendingPlaybackHostTime = nil
        node.stop()
        // 停止输入节点不会清掉后续节点的旧处理缓冲，定位时一并清理。
        speed.reset()
        engine.mainMixerNode.reset()
        scheduled = false
        pausedTime = min(duration, max(0, seconds))
        lastRenderedTime = pausedTime
        startFrame = min(file.length, AVAudioFramePosition(pausedTime * file.processingFormat.sampleRate))
        isPlaying = false
        if wasPlaying, startFrame < file.length {
            schedule()
            // 清缓冲后输出节点可能暂时仍报告旧帧；定位续播采用新的起播时间。
            pendingPlaybackHostTime = engine.isInManualRenderingMode ? nil : mach_absolute_time()
            clockAnchor = engine.isInManualRenderingMode ? renderClock : nil
            try startNode()
            isPlaying = true
        }
    }

    func resetAfterConfigurationChange() throws {
        let position = currentTime
        pause()
        generation = UUID()
        node.stop()
        scheduled = false
        try seek(to: position)
    }

    private func connect(_ source: AVAudioNode, to destination: AVAudioNode, format: AVAudioFormat) throws {
        if #available(iOS 27, macOS 27, *) {
            try engine.connectNode(source, to: destination, fromBus: 0, toBus: 0, format: format)
        } else {
            engine.connect(source, to: destination, fromBus: 0, toBus: 0, format: format)
        }
    }

    private func startNode() throws {
        if #available(iOS 27, macOS 27, *) { try node.playAudio(at: nil) }
        else { node.play(at: nil) }
    }

    private func schedule() {
        guard let file, startFrame < file.length else { return }
        let identity = generation
        var frame = startFrame
        // 分段只排解码任务，不把长作品整体读入内存；支持超过 UInt32 帧的尾段。
        while frame < file.length {
            let count = AVAudioFrameCount(min(Int64(UInt32.max), file.length - frame))
            let isLast = frame + AVAudioFramePosition(count) == file.length
            node.scheduleSegment(file, startingFrame: frame, frameCount: count, at: nil,
                                 completionCallbackType: engine.isInManualRenderingMode ? .dataRendered : .dataPlayedBack) { [weak self] _ in
                guard isLast else { return }
                // Apple 禁止在音频完成回调里直接 stop；返回主线程后再处理。
                Task { @MainActor [weak self] in
                    guard let self, self.generation == identity, self.isPlaying else { return }
                    self.pausedTime = self.duration
                    self.lastRenderedTime = self.duration
                    self.isPlaying = false
                    self.scheduled = false
                    self.startFrame = file.length
                    self.onFinished?()
                }
            }
            frame += AVAudioFramePosition(count)
        }
        scheduled = true
    }
}
