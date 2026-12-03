import SwiftUI
import UIKit
import CoreText

struct SubtitleLineLayout {
    let text: String
    var kerning: CGFloat = 0

    static func fitting(_ text: String, font: UIFont, width: CGFloat) -> Self {
        let original = Self(text: text)
        guard width > font.pointSize * 3 else { return original }
        let paragraphStart = text.lastIndex(where: \.isNewline).map { text.index(after: $0) } ?? text.startIndex
        let paragraph = String(text[paragraphStart...])
        let lines = lineStarts(in: paragraph, font: font, width: width)
        guard lines.count >= 2, let last = lines.last else { return original }
        let tail = (paragraph as NSString).substring(from: last).filter { !$0.isWhitespace }
        guard tail.count <= 3, tail.filter({ !$0.isPunctuation }).count == 1 else { return original }

        for amount in [0.012, 0.024, 0.036] {
            let kerning = -font.pointSize * amount
            if lineStarts(in: paragraph, font: font, width: width, kerning: kerning).count < lines.count {
                return Self(text: text, kerning: kerning)
            }
        }

        let previousStart = lines[lines.count - 2]
        let previous = (paragraph as NSString).substring(with: NSRange(location: previousStart, length: last - previousStart))
            .trimmingCharacters(in: .whitespaces)
        for count in 2...3 where previous.count >= count + 2 {
            let suffix = previous.suffix(count)
            guard let first = suffix.first, !first.isPunctuation, !first.isWhitespace,
                  let breakIndex = paragraph.range(of: suffix, options: .backwards,
                                                   range: paragraph.startIndex..<(String.Index(utf16Offset: last, in: paragraph)))?.lowerBound else { continue }
            guard lineStarts(in: String(paragraph[breakIndex...]), font: font, width: width).count == 1 else { continue }
            let adjusted = String(paragraph[..<breakIndex]) + "\u{2028}" + String(paragraph[breakIndex...])
            return Self(text: String(text[..<paragraphStart]) + adjusted)
        }
        return original
    }

    private static func lineStarts(in text: String, font: UIFont, width: CGFloat, kerning: CGFloat = 0) -> [Int] {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .kern: kerning])
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var starts: [Int] = []
        var index = 0
        while index < attributed.length {
            let length = CTTypesetterSuggestLineBreak(typesetter, index, Double(width))
            guard length > 0 else { break }
            starts.append(index)
            index += length
        }
        return starts
    }
}

extension AppTheme {
    var subtitleGlowColor: Color { self == .day ? .white : palette.primaryText }
    var subtitleOuterGlowColor: Color {
        self == .day ? .white : palette.bloomLeading
    }
    // 日间原正文色 #49323E，仅把红通道增加5，试色为 #4E323E。
    var subtitleForeground: Color {
        self == .day ? Color(.sRGB, red: 78.0 / 255, green: 50.0 / 255, blue: 62.0 / 255, opacity: 1) : palette.primaryText
    }
    var subtitleTextOpacity: Double { 0.9025 }
    var subtitleGlowOpacity: Double { self == .day ? 1 : 0.55 }
    var subtitleGlowRadius: CGFloat { self == .day ? 5 : 10 }
}

/// 固定每句真实高度，原生列表只复用可见行；播放高亮不参与行高计算。
struct SubtitleReadingList: UIViewRepresentable {
    static let transitionDuration: TimeInterval = 0.55
    private static let cueFadeDuration: TimeInterval = 0.55

    let cues: [SubtitleCue]
    let activeID: Int?
    let readingIndex: Int?
    let trackID: UUID?
    let seekRevision: UInt
    let size: CGSize
    let fontSize: CGFloat
    let leadingInset: CGFloat
    let anchor: CGFloat
    var inline = false
    var alignment: NSTextAlignment = .left
    var singleCaption = false
    var threeSegments = false
    var coveredBottom: CGFloat = 0
    var singleTopInset: CGFloat = 0
    var topAlignedFocus = false
    var usesSoftSubtitleGlow = false
    var stabilizesBrowseOpacity = false
    var inactiveTextOpacityScale: Double = 1
    var keepsReadingMaskWhileBrowsing = false
    var subtitleGlowScale: Float = 1
    var extendsSingleWindowPastBottom = false
    var singleCaptionBottomY: CGFloat? = nil
    var singleCaptionPadding: CGFloat = 30
    private var singleWindowHeight: CGFloat { min(size.height, max(72, fontSize * 4)) }
    private var trailingInset: CGFloat { inline ? leadingInset : 8 }
    private var cueSpacing: CGFloat { singleCaption ? 0 : (inline ? 24 : 28) }
    let followsPlayback: Bool
    let reduceMotion: Bool
    let theme: AppTheme
    let onBrowse: () -> Void
    let onSelect: (SubtitleCue) -> Void
    let onToggleControls: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView {
        let table = SubtitleTableView(frame: .zero, style: .plain)
        table.backgroundColor = .clear
        table.isOpaque = false
        table.clipsToBounds = true
        table.separatorStyle = .none
        table.showsVerticalScrollIndicator = false
        table.contentInsetAdjustmentBehavior = .never
        // 播放器已处理安全区。避免横屏时系统再次缩窄cell，造成实际换行比测量更多而截字。
        table.insetsContentViewsToSafeArea = false
        // 不使用估算高度：离屏字幕也有确定位置，不会滚到附近才重新占位。
        table.estimatedRowHeight = 0
        table.estimatedSectionHeaderHeight = 0
        table.estimatedSectionFooterHeight = 0
        table.sectionHeaderTopPadding = 0
        table.register(SubtitleReadingCell.self, forCellReuseIdentifier: "cue")
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        context.coordinator.installMask(on: table)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        tap.name = "subtitleInteraction"
        tap.cancelsTouchesInView = singleCaption
        table.addGestureRecognizer(tap)
        return SubtitleReadingSurface(table: table)
    }
    func updateUIView(_ surface: UIView, context: Context) {
        guard let surface = surface as? SubtitleReadingSurface else { return }
        context.coordinator.update(self, table: surface.table)
    }
    static func dismantleUIView(_ surface: UIView, coordinator: Coordinator) { coordinator.stopCueScroll() }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate {
        private struct CueScroll {
            let start: CGFloat
            let target: CGFloat
            let startedAt: CFTimeInterval
        }

        private var input: SubtitleReadingList
        private var captions: [NSAttributedString] = []
        private var heights: [CGFloat] = []
        private var textHeights: [CGFloat] = []
        private let edgeMask = CAGradientLayer()
        private let sideMask = CAGradientLayer()
        private struct SingleWindow {
            let center: CGFloat
            let height: CGFloat
        }
        private var browsedSingleRow: Int?
        private var singleBrowseCenter: CGFloat?
        private var frozenSingleWindow: SingleWindow?

        private func singleWindow(for row: Int, preferredCenter: CGFloat? = nil) -> SingleWindow {
            let base = input.singleWindowHeight
            let preferred = preferredCenter ?? input.size.height * input.anchor
            guard textHeights.indices.contains(row) else { return SingleWindow(center: preferred, height: base) }
            let needed = max(base, textHeights[row] + 2 * input.singleCaptionPadding)
            if let bottomY = input.singleCaptionBottomY {
                let bottom = min(input.size.height, bottomY)
                return SingleWindow(center: bottom - textHeights[row] / 2, height: needed)
            }
            if input.topAlignedFocus {
                let height = min(needed, max(1, input.size.height - input.coveredBottom))
                return SingleWindow(center: height / 2, height: height)
            }
            if input.extendsSingleWindowPastBottom {
                let top = min(input.singleTopInset, input.size.height * 0.35)
                let bottom = input.size.height - input.coveredBottom
                if needed <= bottom - top {
                    // 将底部留白量按正文边缘计算，允许光晕和渐隐区域延伸到屏幕底部。
                    let center = min(max(top + needed / 2, preferred), bottom - textHeights[row] / 2)
                    return SingleWindow(center: center, height: needed)
                }
            }
            if input.size.height <= base || needed <= base {
                return SingleWindow(center: min(max(base / 2, preferred), input.size.height - base / 2), height: base)
            }
            let top = min(input.singleTopInset, input.size.height * 0.35)
            let bottom = max(top + 44, input.size.height - input.coveredBottom)
            let height = min(needed, bottom - top)
            let center = min(max(top + height / 2, preferred), bottom - height / 2)
            return SingleWindow(center: center, height: height)
        }
        private func displayedSingleWindow(_ table: UITableView) -> SingleWindow {
            if let frozenSingleWindow { return frozenSingleWindow }
            let center = singleBrowseCenter ?? input.size.height * input.anchor
            let row = browsing
                ? (browsedSingleRow ?? table.indexPathForRow(at: CGPoint(x: 1, y: table.contentOffset.y + center))?.row ?? input.readingIndex ?? 0)
                : (input.readingIndex ?? 0)
            return singleWindow(for: row, preferredCenter: browsing ? singleBrowseCenter : nil)
        }
        private func singleOffset(for row: Int, table: UITableView, window: SingleWindow) -> CGFloat {
            let rect = table.rectForRow(at: IndexPath(row: row, section: 0))
            let desired: CGFloat
            if input.topAlignedFocus {
                // 默认竖屏只固定文字顶部；句子变长时向下展开，不移动首行。
                desired = rect.minY + (rect.height - textHeights[row]) / 2 - 12
            } else if textHeights[row] + 2 * input.singleCaptionPadding > window.height {
                // 超出整个可用画面的极长句从首行显示，后文仍可连续滑动读完。
                desired = rect.minY + (rect.height - textHeights[row]) / 2 - (window.center - window.height / 2 + input.singleCaptionPadding)
            } else {
                desired = rect.midY - window.center
            }
            return min(max(0, desired), max(0, table.contentSize.height - input.size.height))
        }

        func installMask(on table: UITableView) {
            edgeMask.startPoint = CGPoint(x: 0.5, y: 0)
            edgeMask.endPoint = CGPoint(x: 0.5, y: 1)
            sideMask.startPoint = CGPoint(x: 0, y: 0.5)
            sideMask.endPoint = CGPoint(x: 1, y: 0.5)
            edgeMask.mask = sideMask
            table.layer.mask = edgeMask
        }

        private func updateMask(_ table: UITableView) {
            if isBrowsingWithFixedOpacity && !input.keepsReadingMaskWhileBrowsing {
                table.layer.mask = nil
                return
            }
            if table.layer.mask == nil { table.layer.mask = edgeMask }
            let height = max(1, input.size.height)
            let width = max(1, input.size.width)
            let window = displayedSingleWindow(table)
            let center = input.singleCaption ? window.center : height * input.anchor
            let start: CGFloat = input.singleCaption ? max(0, center - window.height / 2) / height : 0
            let end: CGFloat = input.singleCaption ? min(height, center + window.height / 2) / height
                : max(0.2, 1 - input.coveredBottom / height)
            let feather = input.singleCaption ? min(min(22, input.singleCaptionPadding) / height, (end - start) * 0.25)
                : min(32 / height, (end - start) * 0.16)
            let topFeather = input.topAlignedFocus ? 0 : feather
            let bottomFeather = input.singleCaptionBottomY.map { min(feather, max(0, end - $0 / height)) } ?? feather
            let locations = [CGFloat(0), start, start + topFeather * 0.3, start + topFeather * 0.65, start + topFeather,
                end - bottomFeather, end - bottomFeather * 0.65, end - bottomFeather * 0.3, end, CGFloat(1)]
            let levels: [CGFloat] = [0, 0, 0.18, 0.7, 1, 1, 0.7, 0.18, 0, 0]
            CATransaction.begin(); CATransaction.setDisableActions(true)
            edgeMask.frame = table.bounds
            edgeMask.colors = levels.map { UIColor.white.withAlphaComponent($0).cgColor }
            edgeMask.locations = locations.map { NSNumber(value: Double($0)) }
            let side = min(24, max(0, input.leadingInset - 2)) / width
            sideMask.frame = edgeMask.bounds
            sideMask.colors = [UIColor.clear.cgColor, UIColor.white.cgColor, UIColor.white.cgColor, UIColor.clear.cgColor]
            sideMask.locations = [0, NSNumber(value: Double(side)), NSNumber(value: Double(1-side)), 1]
            CATransaction.commit()
        }
        private var previousSize: CGSize = .zero
        private var previousFont: CGFloat = 0
        private var previousInset: CGFloat = 0
        private var previousAnchor: CGFloat = -1
        private var positioned = false
        private var lastReadingIndex: Int?
        private var lastTrackID: UUID?
        private var lastSeekRevision: UInt = 0
        private var wasFollowing = true
        private var browsing = false
        private var activeIDAtBrowseStart: Int?
        private var isBrowsingWithFixedOpacity: Bool { input.stabilizesBrowseOpacity && !input.singleCaption && browsing }
        private var highlightedID: Int? { isBrowsingWithFixedOpacity ? activeIDAtBrowseStart : input.activeID }
        private weak var scrollingTable: UITableView?
        private var cueScroll: CueScroll?
        private var scrollLink: CADisplayLink?
        init(_ input: SubtitleReadingList) { self.input = input }

        func update(_ next: SubtitleReadingList, table: UITableView) {
            guard next.size.width > 0, next.size.height > 0 else { return }
            let documentChanged = !positioned || input.cues != next.cues
            let metricsChanged = documentChanged || previousSize.width != next.size.width
                || previousFont != next.fontSize || previousInset != next.leadingInset
                || input.inline != next.inline || input.alignment != next.alignment
                || input.singleCaption != next.singleCaption
                || input.singleCaptionPadding != next.singleCaptionPadding
                || (input.singleCaptionBottomY == nil) != (next.singleCaptionBottomY == nil)
                || (next.singleCaption && previousSize.height != next.size.height)
            let geometryChanged = metricsChanged || previousSize.height != next.size.height
                || previousAnchor != next.anchor || input.topAlignedFocus != next.topAlignedFocus
                || input.singleCaptionBottomY != next.singleCaptionBottomY
            let forced = documentChanged || lastTrackID != next.trackID || lastSeekRevision != next.seekRevision
            let resumed = next.followsPlayback && !wasFollowing
            let targetChanged = lastReadingIndex != next.readingIndex
            let previousHighlight = highlightedID
            let stylingChanged = input.theme != next.theme || input.usesSoftSubtitleGlow != next.usesSoftSubtitleGlow
                || input.subtitleGlowScale != next.subtitleGlowScale
            if next.singleCaption && next.followsPlayback && positioned && !geometryChanged && !next.reduceMotion,
               (!browsing || resumed || forced), (input.activeID != next.activeID || resumed) {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = SubtitleReadingList.cueFadeDuration
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                table.superview?.layer.add(fade, forKey: "transition")
            }
            if geometryChanged || forced || next.reduceMotion || !next.followsPlayback { stopCueScroll() }
            // 调整字号／方向时，手动浏览仍保留屏幕顶部的那一句及句内位置。
            let topRow = table.indexPathsForVisibleRows?.first
            let topOffset = topRow.map { table.contentOffset.y - table.rectForRow(at: $0).minY }
            input = next
            if forced || resumed {
                browsing = false
                activeIDAtBrowseStart = nil
                browsedSingleRow = nil
                frozenSingleWindow = nil
                singleBrowseCenter = nil
            }
            if metricsChanged {
                let startedFont = UIFont.systemFont(ofSize: next.fontSize, weight: next.singleCaption ? .medium : .semibold)
                let paragraph = NSMutableParagraphStyle()
                // 字幕文件内的换行仍属同一句；相邻时间段的留白由 cueSpacing 负责。
                paragraph.lineSpacing = 4
                paragraph.paragraphSpacing = 4
                paragraph.alignment = next.alignment
                let measure = UILabel(); measure.numberOfLines = 0
                let width = max(1, next.size.width - next.leadingInset - next.trailingInset)
                captions = next.cues.map {
                    let layout = SubtitleLineLayout.fitting($0.text, font: startedFont, width: width)
                    return NSAttributedString(string: layout.text, attributes: [
                        .font: startedFont, .paragraphStyle: paragraph, .kern: layout.kerning
                    ])
                }
                textHeights = captions.map { text in
                    measure.attributedText = text
                    let minimumHeight: CGFloat = next.singleCaptionBottomY == nil && next.singleCaptionPadding == 30 ? 44 : 1
                    return max(minimumHeight, ceil(measure.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
                }
                heights = textHeights.enumerated().map { index, height in
                    next.singleCaption ? max(next.singleWindowHeight, height + 2 * next.singleCaptionPadding)
                        : height + (index == captions.count - 1 ? 0 : next.cueSpacing)
                }
            }
            if geometryChanged {
                table.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: next.size.width, height: next.size.height * next.anchor))
                table.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: next.size.width, height: next.size.height * (1-next.anchor)))
                table.reloadData()
                table.layoutIfNeeded()
            } else if previousHighlight != highlightedID || stylingChanged {
                for cell in table.visibleCells {
                    if let cell = cell as? SubtitleReadingCell, let path = table.indexPath(for: cell) {
                        configure(cell, row: path.row, animated: positioned && !next.reduceMotion)
                    }
                }
            }
            if geometryChanged {
                frozenSingleWindow = nil
                singleBrowseCenter = nil
            }
            if forced || resumed {
                // 取消原生拖动／减速后再定位，避免回位动画和惯性争用 contentOffset。
                table.setContentOffset(table.contentOffset, animated: false)
                if table.isDragging || table.isDecelerating {
                    table.isScrollEnabled = false
                    table.isScrollEnabled = true
                }
            }
            let following = (next.followsPlayback && !browsing) || forced
            if following, (!positioned || geometryChanged || forced || resumed || targetChanged),
               let row = next.readingIndex, heights.indices.contains(row) {
                let rect = table.rectForRow(at: IndexPath(row: row, section: 0))
                // 默认样式将文字中心对齐阅读位置，留白不计入文字高度。
                let gap = row == heights.count - 1 ? 0 : next.cueSpacing
                let cueAnchor = next.inline || next.singleCaption ? 0.5 : next.anchor
                let desired = next.topAlignedFocus ? rect.minY - 12
                    : rect.minY + (rect.height - gap) * cueAnchor - next.size.height * next.anchor
                let maximum = max(0, table.contentSize.height-next.size.height)
                let target = next.singleCaption
                    ? singleOffset(for: row, table: table, window: singleWindow(for: row))
                    : min(max(0, desired), maximum)
                let animated = positioned && !geometryChanged && !forced && !next.reduceMotion
                if next.singleCaption {
                    // 自动播放只淡进淡出、原位换句；原生连续滚动只交给主动拖动。
                    stopCueScroll()
                    table.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                } else if animated && !resumed {
                    scrollToCue(table, to: target)
                } else {
                    table.setContentOffset(CGPoint(x: 0, y: target), animated: animated)
                }
            } else if geometryChanged, let topRow, heights.indices.contains(topRow.row), let topOffset {
                let maximum = max(0, table.contentSize.height-next.size.height)
                table.setContentOffset(CGPoint(x: 0, y: min(maximum, max(0, table.rectForRow(at: topRow).minY+topOffset))), animated: false)
            }
            let fadesCue = !next.singleCaption && following && positioned && !geometryChanged
                && !next.reduceMotion && (targetChanged || previousHighlight != highlightedID)
            updateVisibleSegments(table, animated: fadesCue)
            updateDistanceFade(table, animated: fadesCue)
            updateMask(table)
            previousSize = next.size; previousFont = next.fontSize; previousInset = next.leadingInset; previousAnchor = next.anchor
            lastTrackID = next.trackID; lastSeekRevision = next.seekRevision; lastReadingIndex = next.readingIndex
            wasFollowing = following; positioned = true
        }

        private func scrollToCue(_ table: UITableView, to target: CGFloat) {
            let start = table.contentOffset.y
            guard abs(target - start) > 0.5 else {
                stopCueScroll()
                table.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                return
            }
            scrollingTable = table
            cueScroll = CueScroll(start: start, target: target, startedAt: CACurrentMediaTime())
            if scrollLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(stepCueScroll(_:)))
                scrollLink = link
                link.add(to: .main, forMode: .common)
            }
        }

        @objc private func stepCueScroll(_ link: CADisplayLink) {
            guard let table = scrollingTable, let scroll = cueScroll else { stopCueScroll(); return }
            let elapsed = link.targetTimestamp - scroll.startedAt
            let progress = CGFloat(min(1, max(0, elapsed / 0.48)))
            let eased = progress * progress * (3 - 2 * progress)
            let offset = scroll.start + (scroll.target - scroll.start) * eased
            table.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            if progress == 1 { stopCueScroll() }
        }

        func stopCueScroll() {
            scrollLink?.invalidate()
            scrollLink = nil
            cueScroll = nil
            scrollingTable = nil
        }

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { heights.count }
        func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { heights[indexPath.row] }
        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: "cue", for: indexPath) as! SubtitleReadingCell
            configure(cell, row: indexPath.row, animated: false)
            return cell
        }
        private func configure(_ cell: SubtitleReadingCell, row: Int, animated: Bool) {
            let cue = input.cues[row]
            let theme = input.theme
            let color = UIColor(theme.subtitleForeground)
            let layer = cell.caption.layer
            if !animated {
                layer.removeAnimation(forKey: "subtitleHighlight")
                layer.removeAnimation(forKey: "subtitleOpacity")
                cell.contentView.layer.removeAnimation(forKey: "subtitleOpacity")
            } else if cell.caption.textColor != color {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = SubtitleReadingList.transitionDuration
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(fade, forKey: "subtitleHighlight")
            }
            cell.caption.textAlignment = input.alignment
            cell.caption.attributedText = captions[row]
            cell.caption.textColor = color
            if theme == .day {
                let bloomText = NSMutableAttributedString(attributedString: captions[row])
                let range = NSRange(location: 0, length: bloomText.length)
                bloomText.addAttribute(.foregroundColor, value: UIColor(theme.subtitleOuterGlowColor), range: range)
                if !input.usesSoftSubtitleGlow {
                    bloomText.addAttributes([.strokeColor: UIColor.white, .strokeWidth: -8], range: range)
                }
                cell.bloom.attributedText = bloomText
                cell.bloom.textAlignment = input.alignment
            } else {
                cell.bloom.attributedText = nil
            }
            cell.bloom.layer.shadowColor = UIColor(input.theme.subtitleOuterGlowColor).cgColor
            cell.bloom.layer.shadowRadius = 10
            cell.bloom.layer.shadowOpacity = 1
            cell.leadingInset = input.leadingInset
            cell.trailingInset = input.trailingInset
            cell.centersCaption = input.inline || input.singleCaption
            cell.captionHeight = textHeights[row]
            cell.captionOriginY = input.singleCaption ? (heights[row] - textHeights[row]) / 2 : 0
            cell.accessibilityLabel = "\(WorkPresentation.timeLabel(cue.start))，\(cue.text)"
            cell.setNeedsLayout(); cell.layoutIfNeeded()
            cell.contentView.layer.mask = nil
            cell.keepGlowTransparent()
        }

        private func updateGlow(_ cell: SubtitleReadingCell, highlighted: Bool, animated: Bool) {
            let theme = input.theme
            let layer = cell.caption.layer
            let dayGlowStrength = min(1, (input.usesSoftSubtitleGlow ? 0.25 : 1) * input.subtitleGlowScale)
            let bloomOpacity: Float = theme == .day && highlighted ? dayGlowStrength : 0
            if animated && cell.bloom.layer.opacity != bloomOpacity {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = cell.bloom.layer.presentation()?.opacity ?? cell.bloom.layer.opacity
                fade.toValue = bloomOpacity
                fade.duration = SubtitleReadingList.cueFadeDuration
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                cell.bloom.layer.add(fade, forKey: "subtitleBloom")
            } else if !animated && cell.bloom.layer.opacity != bloomOpacity {
                cell.bloom.layer.removeAnimation(forKey: "subtitleBloom")
            }
            cell.bloom.layer.opacity = bloomOpacity
            let glowStrength = theme == .day ? Float(theme.subtitleGlowOpacity) * dayGlowStrength
                : min(1, (input.usesSoftSubtitleGlow ? 0.40 : Float(theme.subtitleGlowOpacity)) * input.subtitleGlowScale)
            let glowOpacity = highlighted ? glowStrength : 0
            layer.shadowColor = UIColor(theme.subtitleGlowColor).cgColor
            layer.shadowRadius = theme.subtitleGlowRadius
            if !animated && layer.shadowOpacity != glowOpacity {
                layer.removeAnimation(forKey: "subtitleGlow")
            } else if animated && layer.shadowOpacity != glowOpacity {
                let glow = CABasicAnimation(keyPath: "shadowOpacity")
                glow.fromValue = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
                glow.toValue = glowOpacity
                glow.duration = SubtitleReadingList.cueFadeDuration
                glow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(glow, forKey: "subtitleGlow")
            }
            layer.shadowOpacity = glowOpacity
            cell.keepGlowTransparent()
        }
        private func setSubtitleOpacity(_ opacity: Float, on layer: CALayer, animated: Bool) {
            guard abs(layer.opacity - opacity) > 0.001 else { return }
            if animated {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
                fade.toValue = opacity
                fade.duration = SubtitleReadingList.cueFadeDuration
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(fade, forKey: "subtitleOpacity")
            } else {
                layer.removeAnimation(forKey: "subtitleOpacity")
            }
            layer.opacity = opacity
        }

        private func updateDistanceFade(_ table: UITableView, incomingCell: SubtitleReadingCell? = nil,
                                        incomingRow: Int? = nil, animated: Bool = false) {
            var focusRow = input.readingIndex ?? 0
            if !input.stabilizesBrowseOpacity, (browsing || !input.followsPlayback), textHeights.indices.contains(focusRow) {
                let rect = table.rectForRow(at: IndexPath(row: focusRow, section: 0))
                if !rect.intersects(table.bounds) {
                    let y = table.contentOffset.y + input.size.height * input.anchor
                    focusRow = table.indexPathForRow(at: CGPoint(x: input.leadingInset + 1, y: y))?.row
                        ?? table.indexPathsForVisibleRows?.min(by: {
                            abs(table.rectForRow(at: $0).midY - y) < abs(table.rectForRow(at: $1).midY - y)
                        })?.row ?? focusRow
                }
            }
            var cells = table.visibleCells
            if let incomingCell, !cells.contains(where: { $0 === incomingCell }) { cells.append(incomingCell) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for case let cell as SubtitleReadingCell in cells {
                let row = cell === incomingCell ? incomingRow : table.indexPath(for: cell)?.row
                guard let row, input.cues.indices.contains(row) else { continue }
                // 手动翻阅时保留上一次高亮，其余字幕采用同一透明度。
                let distance = abs(row - focusRow)
                let isHighlighted: Bool
                let inactiveOpacity: Double
                if isBrowsingWithFixedOpacity {
                    isHighlighted = input.cues[row].id == highlightedID
                    inactiveOpacity = 0.4275
                } else {
                    isHighlighted = input.singleCaption || distance == 0
                    inactiveOpacity = 0.855 * pow(0.5, Double(distance))
                }
                let opacity = Float(isHighlighted ? input.theme.subtitleTextOpacity
                    : inactiveOpacity * input.inactiveTextOpacityScale)
                cell.contentView.layer.mask = nil
                setSubtitleOpacity(opacity, on: cell.caption.layer, animated: animated)
                // 正文和光晕共用重点判定，字幕空档及手动翻阅时也保持同步。
                updateGlow(cell, highlighted: isHighlighted, animated: animated)
                cell.accessibilityTraits = isHighlighted ? [.button, .selected] : [.button]
            }
            CATransaction.commit()
        }

        private func updateVisibleSegments(_ table: UITableView, animated: Bool = false) {
            let visible = table.indexPathsForVisibleRows ?? []
            guard input.threeSegments, !input.singleCaption else {
                let visible = !input.singleCaption || browsing || !input.followsPlayback || input.activeID != nil
                for cell in table.visibleCells {
                    cell.contentView.alpha = visible ? 1 : 0
                }
                return
            }
            let focus = table.contentOffset.y + input.size.height * input.anchor
            let row = visible.min { a, b in
                abs(table.rectForRow(at: a).midY - focus) < abs(table.rectForRow(at: b).midY - focus)
            }?.row ?? input.readingIndex ?? 0
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for path in visible {
                guard let layer = table.cellForRow(at: path)?.contentView.layer else { continue }
                setSubtitleOpacity(abs(path.row - row) <= 1 ? 1 : 0, on: layer, animated: animated)
            }
            CATransaction.commit()
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if let table = scrollView as? UITableView {
                updateVisibleSegments(table, animated: cueScroll != nil && !input.reduceMotion)
                if !input.stabilizesBrowseOpacity { updateDistanceFade(table) }
                CATransaction.begin(); CATransaction.setDisableActions(true)
                edgeMask.frame = table.bounds
                sideMask.frame = edgeMask.bounds
                CATransaction.commit()
            }
        }
        func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            if input.singleCaption {
                cell.contentView.alpha = browsing || !input.followsPlayback || input.activeID != nil ? 1 : 0
            }
            updateVisibleSegments(tableView, animated: cueScroll != nil && !input.reduceMotion)
            updateDistanceFade(tableView, incomingCell: cell as? SubtitleReadingCell, incomingRow: indexPath.row)
        }
        private func selectCue(at path: IndexPath, table: UITableView) {
            guard input.cues.indices.contains(path.row) else { return }
            table.deselectRow(at: path, animated: false)
            stopCueScroll()
            input.onSelect(input.cues[path.row])
        }
        func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
            selectCue(at: indexPath, table: tableView)
        }
        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                      targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            guard input.singleCaption, let table = scrollView as? UITableView, !heights.isEmpty else { return }
            let oldWindow = displayedSingleWindow(table)
            let focus = targetContentOffset.pointee.y + oldWindow.center
            let path = table.indexPathForRow(at: CGPoint(x: 1, y: focus))
                ?? IndexPath(row: focus < table.rectForRow(at: IndexPath(row: 0, section: 0)).minY ? 0 : heights.count - 1, section: 0)
            browsedSingleRow = path.row
            let window = singleWindow(for: path.row, preferredCenter: singleBrowseCenter ?? oldWindow.center)
            singleBrowseCenter = window.center
            frozenSingleWindow = window
            updateMask(table)
            guard textHeights[path.row] + 2 * input.singleCaptionPadding <= window.height else { return }
            targetContentOffset.pointee.y = singleOffset(for: path.row, table: table, window: window)
        }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            stopCueScroll()
            scrollView.superview?.layer.removeAnimation(forKey: "transition")
            if input.singleCaption, let table = scrollView as? UITableView {
                let window = displayedSingleWindow(table)
                singleBrowseCenter = window.center
                frozenSingleWindow = window
                browsedSingleRow = nil
            }
            if !browsing {
                activeIDAtBrowseStart = input.readingIndex.flatMap { index in
                    input.cues.indices.contains(index) ? input.cues[index].id : nil
                }
            }
            browsing = true; wasFollowing = false
            if let table = scrollView as? UITableView {
                for case let cell as SubtitleReadingCell in table.visibleCells {
                    cell.caption.layer.removeAnimation(forKey: "subtitleOpacity")
                    cell.contentView.layer.removeAnimation(forKey: "subtitleOpacity")
                }
                updateVisibleSegments(table)
                if isBrowsingWithFixedOpacity {
                    updateDistanceFade(table)
                    updateMask(table)
                }
            }
            input.onBrowse()
        }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard input.singleCaption && !decelerate, let table = scrollView as? UITableView else { return }
            frozenSingleWindow = nil
            let window = displayedSingleWindow(table)
            if let row = browsedSingleRow, textHeights.indices.contains(row), textHeights[row] + 2 * input.singleCaptionPadding <= window.height {
                let target = singleOffset(for: row, table: table, window: window)
                if abs(target - table.contentOffset.y) > 0.5 {
                    table.setContentOffset(CGPoint(x: 0, y: target), animated: true)
                }
            }
            updateMask(table)
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            guard input.singleCaption, let table = scrollView as? UITableView else { return }
            frozenSingleWindow = nil
            updateMask(table)
        }
        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            guard input.singleCaption && browsing, let table = scrollView as? UITableView else { return }
            frozenSingleWindow = nil
            updateMask(table)
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let table = gestureRecognizer.view as? UITableView else { return true }
            if input.singleCaption { return true }
            return table.indexPathForRow(at: touch.location(in: table)) == nil
        }
        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard input.singleCaption, let table = gesture.view as? UITableView else {
                input.onToggleControls(); return
            }
            let point = gesture.location(in: table)
            let window = displayedSingleWindow(table)
            let focus = table.contentOffset.y + window.center
            if abs(point.y - focus) <= window.height / 2,
               let path = table.indexPathForRow(at: point),
               let cell = table.cellForRow(at: path) as? SubtitleReadingCell,
               cell.contentView.alpha > 0.01,
               cell.caption.convert(cell.caption.bounds, to: table).insetBy(dx: -8, dy: -8).contains(point) {
                selectCue(at: path, table: table)
            } else {
                input.onToggleControls()
            }
        }
    }
}

/// 淡入淡出放在稳定的显示层，避免UIScrollView更新偏移时取消动画。
private final class SubtitleReadingSurface: UIView {
    let table: UITableView
    private let transitionHost = UIView()
    init(table: UITableView) {
        self.table = table
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        transitionHost.backgroundColor = .clear
        transitionHost.isOpaque = false
        addSubview(transitionHost)
        transitionHost.addSubview(table)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        transitionHost.frame = bounds
        table.frame = transitionHost.bounds
    }
}

/// SwiftUI初次更新可早于原生视图最终尺寸；遮罩在原生布局后同步，不能保留零尺寸。
private final class SubtitleTableView: UITableView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let mask = layer.mask else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        mask.frame = bounds
        mask.mask?.frame = mask.bounds
        CATransaction.commit()
    }
}

private final class SubtitleReadingCell: UITableViewCell {
    let caption = UILabel()
    let bloom = UILabel()
    var leadingInset: CGFloat = 8
    var trailingInset: CGFloat = 8
    var centersCaption = false
    var captionHeight: CGFloat = 44
    var captionOriginY: CGFloat = 0
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear; contentView.backgroundColor = .clear; selectionStyle = .none
        backgroundConfiguration = .clear()
        isOpaque = false
        clipsToBounds = false
        contentView.isOpaque = false
        contentView.clipsToBounds = false
        caption.backgroundColor = .clear
        caption.isOpaque = false
        caption.clipsToBounds = false
        bloom.backgroundColor = .clear
        bloom.isOpaque = false
        bloom.clipsToBounds = false
        caption.numberOfLines = 0; caption.textAlignment = .left
        caption.layer.anchorPoint = .zero; caption.layer.shadowOffset = .zero
        caption.layer.shouldRasterize = true
        caption.layer.rasterizationScale = traitCollection.displayScale
        bloom.isAccessibilityElement = false
        bloom.numberOfLines = 0
        bloom.layer.anchorPoint = .zero
        bloom.layer.shadowOffset = .zero
        bloom.layer.shouldRasterize = true
        bloom.layer.rasterizationScale = traitCollection.displayScale
        contentView.addSubview(bloom)
        contentView.addSubview(caption)
        isAccessibilityElement = true; caption.isAccessibilityElement = false
    }
    func keepGlowTransparent() {
        contentView.isOpaque = false
        contentView.clipsToBounds = false
        for label in [caption, bloom] {
            let dirty = label.isOpaque || label.layer.isOpaque || label.clipsToBounds || label.layer.masksToBounds
            label.backgroundColor = .clear
            label.isOpaque = false
            label.layer.isOpaque = false
            label.clipsToBounds = false
            label.layer.masksToBounds = false
            if dirty { label.setNeedsDisplay() }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        keepGlowTransparent()
        let scale = window?.screen.scale ?? traitCollection.displayScale
        if caption.layer.rasterizationScale != scale { caption.layer.rasterizationScale = scale }
        if bloom.layer.rasterizationScale != scale { bloom.layer.rasterizationScale = scale }
        // 用bounds与position排版，避免上一句的视觉缩放影响复用后的换行宽度。
        let width = max(1, contentView.bounds.width - leadingInset - trailingInset)
        let anchor: CGFloat = centersCaption ? 0.5 : 0
        caption.bounds = CGRect(x: 0, y: 0, width: width, height: captionHeight)
        caption.layer.anchorPoint = CGPoint(x: anchor, y: anchor)
        caption.layer.position = CGPoint(x: leadingInset + width * anchor, y: captionOriginY + captionHeight * anchor)
        bloom.bounds = caption.bounds
        bloom.layer.anchorPoint = caption.layer.anchorPoint
        bloom.layer.position = caption.layer.position
    }
}
