import AVKit
import Observation
import SwiftUI
import UIKit

/// 只绘制字幕；所有播放操作仍交给共用播放器，避免创建第二份音频。
@MainActor @Observable
final class FloatingSubtitleController: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate, AVPictureInPictureControllerDelegate {
    let displayLayer: AVSampleBufferDisplayLayer = {
        let layer = AVSampleBufferDisplayLayer()
        // 字幕借用视频层呈现，但音声播放不应因此阻止系统自动锁屏。
        layer.preventsDisplaySleepDuringVideoPlayback = false
        return layer
    }()
    var possible: Bool { pip?.isPictureInPicturePossible == true }
    private(set) var active = false
    private(set) var requested = false
    var enabled: Bool { requested || active }
    var message: String?
    @ObservationIgnored private weak var player: PlaybackStore?
    @ObservationIgnored private var pip: AVPictureInPictureController?
    @ObservationIgnored private var lastFrameAt = Date.distantPast
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var timebase: CMTimebase?
    @ObservationIgnored private var lastText: String?
    @ObservationIgnored private var lastPosition = -1.0
    @ObservationIgnored private var starting = false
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
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        displayLayer.controlTimebase = timebase
        displayLayer.videoGravity = .resizeAspect
        displayLayer.isOpaque = true
        displayLayer.backgroundColor = UIColor(red: 0.12, green: 0.10, blue: 0.13, alpha: 1).cgColor
        pip = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self))
        pip?.delegate = self
        pip?.canStartPictureInPictureAutomaticallyFromInline = false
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
                    message = "悬浮字幕暂时无法启用播放会话：\(error.localizedDescription)"
                    return
                }
            }
            message = nil
            requested = true
            requestedAt = Date()
            update(forceFrame: true)
        }
    }

    private func startIfPossible() {
        // 内嵌图层在播放器背后。送帧后，以 AVKit 自己的画中画状态为准，避免等待内嵌画面可见。
        guard requested, !starting, !active, lastText != nil, let pip, pip.isPictureInPicturePossible else { return }
        starting = true
        pip.startPictureInPicture()
    }

    func stop() {
        requested = false
        requestedAt = nil
        if active {
            clearFrame()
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

    private func resetPictureInPicture() {
        pip?.delegate = nil
        pip?.stopPictureInPicture()
        timer?.invalidate()
        timer = nil
        pip = nil
        active = false
        requested = false
        starting = false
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
            let frameError = displayLayer.error?.localizedDescription
            let submittedFrame = lastText != nil
            let waitingForSystem = starting
            resetPictureInPicture()
            if let frameError { message = "悬浮字幕画面未能显示：\(frameError)" }
            else if !submittedFrame { message = "未能生成悬浮字幕画面，请重试。" }
            else if waitingForSystem { message = "系统未能完成画中画启动，请重试。" }
            else { message = "系统暂时无法开启画中画，请重试。" }
            return
        }
        let position = max(0, player.currentTime)
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMTime(seconds: position, preferredTimescale: 600))
            CMTimebaseSetRate(timebase, rate: player.isPlaying ? Double(player.playbackRate) : 0)
        }
        pip?.invalidatePlaybackState()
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
            let fontSize = selected == 0 ? CGFloat(38) : CGFloat(selected) * 38 / 20
            if let sample = Self.makeFrame(text: text, position: position, glows: player.currentSubtitle != nil, fontSize: fontSize) {
                displayLayer.enqueue(sample)
                lastText = text
                lastFrameAt = Date()
            }
        }
        startIfPossible()
    }

    static func makeFrame(text: String, position: Double, glows: Bool = true, fontSize: CGFloat = 38) -> CMSampleBuffer? {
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
        paragraph.alignment = .justified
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
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        resetPictureInPicture()
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        guard controller === pip else { return }
        resetPictureInPicture()
        message = "暂时无法开启悬浮字幕：\(error.localizedDescription)"
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        restore?()
        completion(true)
    }
}
