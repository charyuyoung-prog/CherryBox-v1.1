import UIKit
import ImageIO

/// 封面仅在本机读取，不写入资料库，也不访问网络。
@MainActor
enum LockScreenArtwork {
    static func cover(at url: URL?) -> UIImage? {
        guard let url,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private static var remainingCats: [Int] = []
    private static var lastCat: Int?

    /// 十张图片一轮内不重复，跨轮也不连续抽中同一张。
    static func randomCat() -> UIImage {
        if remainingCats.isEmpty {
            remainingCats = Array(1...10).shuffled()
            if remainingCats.last == lastCat { remainingCats.swapAt(0, 9) }
        }
        let number = remainingCats.removeLast()
        lastCat = number
        return UIImage(named: String(format: "PrivacyCat%02d", number)) ?? fallbackCat()
    }

    // 资源意外缺失仍显示猫头像，不回退到私人封面。
    private static func fallbackCat() -> UIImage {
        let coats: [UIColor] = [UIColor(red: 0.91, green: 0.70, blue: 0.45, alpha: 1),
            UIColor(red: 0.66, green: 0.71, blue: 0.75, alpha: 1),
            UIColor(red: 0.96, green: 0.91, blue: 0.79, alpha: 1),
            UIColor(red: 0.45, green: 0.40, blue: 0.38, alpha: 1)]
        let backgrounds: [UIColor] = [UIColor(red: 0.82, green: 0.90, blue: 0.86, alpha: 1),
            UIColor(red: 0.94, green: 0.84, blue: 0.84, alpha: 1),
            UIColor(red: 0.85, green: 0.86, blue: 0.95, alpha: 1)]
        let coat = coats.randomElement()!
        let background = backgrounds.randomElement()!
        let closedEyes = Bool.random()
        let stripes = Bool.random()
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { _ in
            background.setFill(); UIBezierPath(rect: CGRect(x: 0, y: 0, width: 512, height: 512)).fill()
            coat.setFill()
            for x: CGFloat in [110, 310] {
                let ear = UIBezierPath(); ear.move(to: CGPoint(x: x, y: 220))
                ear.addLine(to: CGPoint(x: x + 12, y: 104)); ear.addLine(to: CGPoint(x: x + 106, y: 205)); ear.close(); ear.fill()
                UIColor(red: 0.91, green: 0.63, blue: 0.63, alpha: 1).setFill()
                let inner = UIBezierPath(); inner.move(to: CGPoint(x: x + 27, y: 186))
                inner.addLine(to: CGPoint(x: x + 30, y: 135)); inner.addLine(to: CGPoint(x: x + 76, y: 182)); inner.close(); inner.fill()
                coat.setFill()
            }
            UIBezierPath(ovalIn: CGRect(x: 86, y: 160, width: 340, height: 276)).fill()
            if stripes {
                UIColor(white: 0.20, alpha: 0.28).setStroke()
                for x: CGFloat in [230, 256, 282] {
                    let stripe = UIBezierPath(); stripe.move(to: CGPoint(x: x, y: 176)); stripe.addLine(to: CGPoint(x: x, y: 213))
                    stripe.lineWidth = 10; stripe.lineCapStyle = .round; stripe.stroke()
                }
            }
            UIColor(white: 0.17, alpha: 1).setFill(); UIColor(white: 0.17, alpha: 1).setStroke()
            for x: CGFloat in [183, 329] {
                if closedEyes {
                    let eye = UIBezierPath(); eye.move(to: CGPoint(x: x - 18, y: 286))
                    eye.addQuadCurve(to: CGPoint(x: x + 18, y: 286), controlPoint: CGPoint(x: x, y: 263))
                    eye.lineWidth = 7; eye.lineCapStyle = .round; eye.stroke()
                } else {
                    UIBezierPath(ovalIn: CGRect(x: x - 10, y: 266, width: 20, height: 31)).fill()
                }
            }
            UIColor(red: 0.88, green: 0.53, blue: 0.57, alpha: 1).setFill()
            let nose = UIBezierPath(); nose.move(to: CGPoint(x: 242, y: 315)); nose.addLine(to: CGPoint(x: 270, y: 315))
            nose.addQuadCurve(to: CGPoint(x: 256, y: 333), controlPoint: CGPoint(x: 269, y: 328)); nose.close(); nose.fill()
            UIColor(white: 0.17, alpha: 1).setStroke()
            let mouth = UIBezierPath(); mouth.move(to: CGPoint(x: 256, y: 330)); mouth.addLine(to: CGPoint(x: 256, y: 344))
            mouth.addQuadCurve(to: CGPoint(x: 231, y: 351), controlPoint: CGPoint(x: 241, y: 362))
            mouth.move(to: CGPoint(x: 256, y: 344)); mouth.addQuadCurve(to: CGPoint(x: 281, y: 351), controlPoint: CGPoint(x: 271, y: 362))
            mouth.lineWidth = 5; mouth.lineCapStyle = .round; mouth.stroke()
            for side: CGFloat in [-1, 1] {
                for offset: CGFloat in [-14, 8, 30] {
                    let whisker = UIBezierPath(); whisker.move(to: CGPoint(x: 256 + side * 104, y: 320 + offset))
                    whisker.addLine(to: CGPoint(x: 256 + side * 147, y: 316 + offset))
                    whisker.lineWidth = 4; whisker.lineCapStyle = .round; whisker.stroke()
                }
            }
        }
    }
}
