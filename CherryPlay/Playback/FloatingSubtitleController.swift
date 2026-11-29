import AVKit
import Observation
import SwiftUI
import UIKit

/// 只绘制字幕；所有播放操作仍交给共用播放器，避免创建第二份音频。
@MainActor @Observable
final class FloatingSubtitleController: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate, AVPictureInPictureControllerDelegate {
    private(set) var displayLayer = FloatingSubtitleController.makeDisplayLayer()

    private static func makeDisplayLayer() -> AVSampleBufferDisplayLayer {
        let layer = AVSampleBufferDisplayLayer()
        // 字幕借用视频层呈现，但音声播放不应因此阻止系统自动锁屏。
        layer.preventsDisplaySleepDuringVideoPlayback = false
        return layer
    }
    var possible: Bool { pip?.isPictureInPicturePossible == true }
    private(set) var active = false
    private(set) var requested = false
    var enabled: Bool { requested || active }
    var message: String?
    @ObservationIgnored private weak var player: PlaybackStore?
    @ObservationIgnored private var pip: AVPictureInPictureController?
    @ObservationIgnored private var possibilityObservation: NSKeyValueObservation?
    @ObservationIgnored private var frameReadinessObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastFrameAt = Date.distantPast
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var timebase: CMTimebase?
    @ObservationIgnored private var lastText: String?
    @ObservationIgnored private var lastPosition = -1.0
    @ObservationIgnored private var starting = false
    @ObservationIgnored private var lastReportedPlaying: Bool?
    @ObservationIgnored private var activatedSessionWhilePaused = false
    @ObservationIgnored private var requestedAt: Date?
    @ObservationIgnored private var restore: (() -> Void)?

    func prepare(player: PlaybackStore, restore: @escaping () -> Void) {
        self.player = player
        self.restore = restore
    }

    /// 仅在用户主动开启时创建视频时钟与画中画，普通音声播放不启用视频链路。
    private func preparePictureInPicture() {
        guard pip == nil else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        displayLayer = Self.makeDisplayLayer()
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        displayLayer.controlTimebase = timebase
        displayLayer.videoGravity = .resizeAspect
        displayLayer.isOpaque = true
        displayLayer.backgroundColor = UIColor(red: 0.12, green: 0.10, blue: 0.13, alpha: 1).cgColor
        pip = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self))
        pip?.delegate = self
        pip?.canStartPictureInPictureAutomaticallyFromInline = false
        possibilityObservation = pip?.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.startIfPossible() }
        }
        if #available(iOS 17.4, *) {
            frameReadinessObservation = displayLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.startIfPossible() }
            }
        }
        let refreshTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.enabled else { return }
                self.update()
            }
        }
        timer = refreshTimer
        RunLoop.main.add(refreshTimer, forMode: .common)
    }

    func toggle() {
        if active && !requested { return }
        if enabled { stop() } else {
            guard let player, player.currentTrack != nil else { message = "请先选择带字幕的音轨。"; return }
            preparePictureInPicture()
            guard pip != nil else { message = "当前设备不支持画中画，请在真机上检查。"; return }
            if !player.isPlaying {
                do {
                    try player.activateSession()
                    activatedSessionWhilePaused = true
                } catch {
                    resetPictureInPicture()
                    message = "播放会话启用失败。\(Self.errorDetails(error))"
                    return
                }
            }
            message = nil
            requested = true
            requestedAt = Date()
            update(forceFrame: true)
        }
    }

    private var firstFrameReady: Bool {
        if #available(iOS 17.4, *) { return displayLayer.isReadyForDisplay }
        return displayLayer.status == .rendering
    }

    private func startIfPossible() {
        guard requested, !starting, !active, displayLayer.superlayer != nil, firstFrameReady,
              let pip, pip.isPictureInPicturePossible else { return }
        starting = true
        pip.startPictureInPicture()
    }

    func stop() {
        requested = false
        requestedAt = nil
        if active {
            pip?.stopPictureInPicture()
        } else {
            resetPictureInPicture()
        }
    }

    private func clearFrame() {
        if let timebase { CMTimebaseSetRate(timebase, rate: 0) }
        displayLayer.flushAndRemoveImage()
        lastText = nil
        lastPosition = -1
        lastFrameAt = .distantPast
    }

    private func resetPictureInPicture(stopSession: Bool = true) {
        possibilityObservation = nil
        frameReadinessObservation = nil
        pip?.delegate = nil
        if stopSession, let pip, pip.isPictureInPictureActive || starting {
            pip.stopPictureInPicture()
        }
        timer?.invalidate()
        timer = nil
        pip = nil
        active = false
        requested = false
        starting = false
        lastReportedPlaying = nil
        requestedAt = nil
        clearFrame()
        displayLayer.controlTimebase = nil
        timebase = nil
        if activatedSessionWhilePaused, player?.isPlaying != true {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        activatedSessionWhilePaused = false
    }

    func close() {
        resetPictureInPicture()
        player = nil
        restore = nil
    }

    func update(forceFrame: Bool = false) {
        guard requested, let player else { return }
        // 未开启悬浮字幕时不向常驻图层送帧；停止音轨后立即清除视频画面与时钟。
        // 必须在后面的“字幕未变化”提前返回之前处理停止。
        guard player.currentTrack != nil else { stop(); return }
        if !active, let requestedAt, Date().timeIntervalSince(requestedAt) > 8 {
            let stage: String
            if let error = displayLayer.error {
                stage = "字幕显示层报错。\(Self.errorDetails(error))"
            } else if starting {
                stage = "已请求开启画中画，但系统未返回启动结果。"
            } else if lastText == nil {
                stage = "未能生成字幕首帧。"
            } else if !firstFrameReady {
                stage = "字幕帧已提交，但显示层未确认首帧就绪。"
            } else {
                stage = "字幕首帧已就绪，但系统未允许开启画中画。"
            }
            failToStart(stage)
            return
        }
        let position = max(0, player.currentTime)
        if let timebase {
            // 暂停时仅让字幕渲染时钟在启动阶段向前走，避免在 AVKit 接管期间反复重设时钟。
            if !starting || player.isPlaying {
                CMTimebaseSetTime(timebase, time: CMTime(seconds: position, preferredTimescale: 600))
            }
            let rate = player.isPlaying ? Double(player.playbackRate) : (active ? 0 : 1)
            if CMTimebaseGetRate(timebase) != rate {
                CMTimebaseSetRate(timebase, rate: rate)
            }
        }
        if lastReportedPlaying != player.isPlaying {
            lastReportedPlaying = player.isPlaying
            pip?.invalidatePlaybackState()
        }
        let text = player.currentSubtitle?.text ?? player.subtitleMessage ?? "…"
        // 定位后清除已排队的旧画面，暂停时也能立即显示新句子。
        if lastPosition >= 0, position < lastPosition || position - lastPosition > 2 {
            displayLayer.flushAndRemoveImage()
            lastText = nil
        }
        lastPosition = position
        // 画中画切换／恢复可能丢失静态画面，同句也以低频补送，暂停时同样有效。
        let needsRefresh = Date().timeIntervalSince(lastFrameAt) >= 1
        if forceFrame || needsRefresh || text != lastText || displayLayer.status == .failed {
            if displayLayer.status == .failed { displayLayer.flush(); lastText = nil }
            let style = player.videoPlayer == nil ? player.sessionPlayerStyle ?? .normal : .normal
            let selected = PlaybackDefaultPreferences.normalizedSubtitleFontSize(
                UserDefaults.standard.integer(forKey: style.subtitleFontSizeKey))
            let fontSize = selected == 0 ? CGFloat(46) : CGFloat(selected) * 46 / 20
            let framePosition = starting && !player.isPlaying ? (timebase.map { CMTimebaseGetTime($0).seconds } ?? position) : position
            if let sample = Self.makeFrame(text: text, position: framePosition, glows: player.currentSubtitle != nil, fontSize: fontSize) {
                displayLayer.enqueue(sample)
                lastText = text
                lastFrameAt = Date()
            }
        }
        startIfPossible()
    }

    private func failToStart(_ reason: String) {
        let elapsed = requestedAt.map { Int(Date().timeIntervalSince($0) * 1_000) } ?? 0
        let frame = firstFrameReady ? "就绪" : "未就绪"
        let availability = possible ? "可用" : "不可用"
        let playback = player?.isPlaying == true ? "播放中" : "暂停"
        resetPictureInPicture(stopSession: starting)
        message = "\(reason)\n首帧 \(frame) · 画中画 \(availability) · \(playback) · \(elapsed) ms"
    }

    private static func errorDetails(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.localizedDescription)（\(error.domain) \(error.code)）"
    }

    static func makeFrame(text: String, position: Double, glows: Bool = true, fontSize: CGFloat = 46) -> CMSampleBuffer? {
        let width = 640, height = 360
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey: true,
             kCVPixelBufferCGBitmapContextCompatibilityKey: true,
             // 原生显示层要求未压缩帧使用IOSurface，普通内存帧在设备上可能无法显示。
             kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary,
            &buffer) == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setFillColor(UIColor(red: 0.12, green: 0.10, blue: 0.13, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        var size = fontSize
        let area = CGSize(width: 580, height: 272)
        var attributes: [NSAttributedString.Key: Any] = [:]
        var measured: CGRect = .zero
        var layout = SubtitleLineLayout(text: text)
        repeat {
            let font = UIFont.systemFont(ofSize: size, weight: .medium)
            layout = SubtitleLineLayout.fitting(text, font: font, width: area.width)
            attributes = [.font: font, .foregroundColor: UIColor.white,
                          .paragraphStyle: paragraph, .kern: layout.kerning]
            measured = (layout.text as NSString).boundingRect(with: CGSize(width: area.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
            if measured.height <= area.height || size <= 18 { break }
            size -= 2
        } while true
        let textHeight = min(area.height, ceil(measured.height))
        if glows {
            let glow = NSShadow()
            glow.shadowColor = UIColor(AppTheme.night.subtitleGlowColor.opacity(AppTheme.night.subtitleGlowOpacity))
            glow.shadowBlurRadius = AppTheme.night.subtitleGlowRadius * 1.5
            attributes[.shadow] = glow
        }
        (layout.text as NSString).draw(with: CGRect(x: 30, y: (CGFloat(height) - textHeight) / 2, width: area.width, height: textHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: attributes, context: nil)
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
            presentationTimeStamp: CMTime(seconds: position, preferredTimescale: 600), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
            let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        if playing { _ = player?.resume() } else { player?.pause() }
        update()
    }
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        guard let player, player.duration > 0 else { return .invalid }
        return CMTimeRange(start: .zero, duration: CMTime(seconds: player.duration, preferredTimescale: 600))
    }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { player?.isPlaying != true }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {
        update(forceFrame: true)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion: @escaping () -> Void) {
        if let player { player.seek(to: player.currentTime + interval.seconds) }
        update()
        completion()
    }
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        starting = false
        active = true
        requestedAt = nil
        update(forceFrame: true)
        if !requested { controller.stopPictureInPicture() }
    }
    func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        requested = false
        requestedAt = nil
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        resetPictureInPicture(stopSession: false)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        guard controller === pip else { return }
        starting = false
        failToStart("系统拒绝启动画中画。\(Self.errorDetails(error))")
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        restore?()
        completion(true)
    }
}
