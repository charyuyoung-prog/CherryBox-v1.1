import Foundation
import CoreGraphics

/// 与原人物／问候裁剪规则一致；只在图片后台队列运行，不传递 UIKit 对象。
nonisolated struct ArtworkCrop: Hashable, Sendable {
    enum Layout: Hashable, Sendable { case square, portrait(Double), greeting(Double) }
    let turns: Int
    let zoom: Double
    let horizontal: Double
    let vertical: Double
    let layout: Layout
    var adjustment: ArtworkAdjustment? = nil

    var valid: Bool {
        let ratio: Double
        switch layout {
        case .square: ratio = 1
        case .portrait(let value), .greeting(let value): ratio = value
        }
        return adjustment?.valid != false && (0...3).contains(turns) && zoom.isFinite && (1...4).contains(zoom)
            && horizontal.isFinite && (0...1).contains(horizontal)
            && vertical.isFinite && (0...1).contains(vertical) && ratio.isFinite && ratio > 0
    }
    var cacheKey: String {
        let kind: String
        switch layout {
        case .square: kind = "square"
        case .portrait(let ratio): kind = "portrait:\(ratio.bitPattern)"
        case .greeting(let ratio): kind = "greeting:\(ratio.bitPattern)"
        }
        return "\(turns):\(zoom.bitPattern):\(horizontal.bitPattern):\(vertical.bitPattern):\(kind):\(adjustment.map { "\($0.zoom.bitPattern):\($0.rotation.bitPattern):\($0.x.bitPattern):\($0.y.bitPattern)" } ?? "legacy")"
    }

    func render(_ source: CGImage) -> CGImage? {
        guard valid else { return nil }
        if let adjustment { return render(source, adjustment: adjustment) }
        let width = turns % 2 == 0 ? source.width : source.height
        let height = turns % 2 == 0 ? source.height : source.width
        let size = CGSize(width: width, height: height)
        let rotated: CGImage
        if turns == 0 { rotated = source }
        else {
            guard let context = Self.context(width: width, height: height) else { return nil }
            context.translateBy(x: size.width / 2, y: size.height / 2)
            // Core Graphics 的底部原点与 UIKit 顶部原点方向相反。
            context.rotate(by: -CGFloat(turns) * .pi / 2)
            context.draw(source, in: CGRect(x: -CGFloat(source.width) / 2, y: -CGFloat(source.height) / 2,
                                           width: CGFloat(source.width), height: CGFloat(source.height)))
            guard let image = context.makeImage() else { return nil }
            rotated = image
        }
        let side = min(size.width, size.height) / zoom
        let square = CGRect(x: (size.width - side) * horizontal, y: (size.height - side) * vertical,
                            width: side, height: side).integral
        switch layout {
        case .square:
            return rotated.cropping(to: square)
        case .greeting(let value):
            let ratio = max(0.1, value)
            let cropWidth = min(size.width, size.height * ratio) / zoom
            let cropHeight = cropWidth / ratio
            return rotated.cropping(to: CGRect(x: max(0, size.width - cropWidth) * horizontal,
                y: max(0, size.height - cropHeight) * vertical, width: cropWidth, height: cropHeight).integral)
        case .portrait(let ratio):
            let cropWidth = side * 0.9
            let cropHeight = cropWidth / ratio
            let top = min(square.minY, max(0, size.height - cropHeight))
            let window = CGRect(x: square.minX + side * 0.05, y: top,
                                width: cropWidth, height: cropHeight).integral
            // 防止极端外部参数生成超大画布；正常页面比率远低于此限制。
            guard window.width <= 8192, window.height <= 8192,
                  let context = Self.context(width: Int(window.width), height: Int(window.height)) else { return nil }
            context.draw(rotated, in: CGRect(x: -window.minX, y: window.height - size.height + window.minY,
                                            width: size.width, height: size.height))
            let available = size.height - window.minY
            if available < window.height,
               let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                   colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)] as CFArray,
                   locations: [0, 1]) {
                context.setBlendMode(.destinationIn)
                context.drawLinearGradient(fade,
                    start: CGPoint(x: 0, y: window.height - max(0, available - 64)),
                    end: CGPoint(x: 0, y: window.height - available),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            return context.makeImage()
        }
    }

    private func render(_ source: CGImage, adjustment: ArtworkAdjustment) -> CGImage? {
        let ratio: Double
        switch layout {
        case .square: ratio = 1
        case .portrait(let value), .greeting(let value): ratio = value
        }
        let original = CGSize(width: source.width, height: source.height)
        let rotated = adjustment.rotatedSize(original)
        let width = min(rotated.width, rotated.height * ratio)
        let height = width / ratio
        guard width.isFinite, height.isFinite, width >= 1, height >= 1, width <= 8192, height <= 8192,
              let context = Self.context(width: Int(width.rounded()), height: Int(height.rounded())) else { return nil }
        let viewport = CGSize(width: context.width, height: context.height)
        let scale = adjustment.scale(original: original, viewport: viewport)
        context.translateBy(x: viewport.width * (0.5 + adjustment.x), y: viewport.height * (0.5 - adjustment.y))
        context.rotate(by: -adjustment.rotation * .pi / 180)
        context.scaleBy(x: scale, y: scale)
        context.draw(source, in: CGRect(x: -original.width / 2, y: -original.height / 2,
                                       width: original.width, height: original.height))
        return context.makeImage()
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0 else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
