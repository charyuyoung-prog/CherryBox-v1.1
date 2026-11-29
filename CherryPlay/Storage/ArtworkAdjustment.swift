import Foundation
import CoreGraphics

/// 新编辑仅保存可选构图参数；缺少此字段的旧图片继续使用原裁剪规则。
nonisolated struct ArtworkAdjustment: Codable, Hashable, Sendable {
    private static let offsetLimit = 10_000.0
    var zoom = 1.0
    var rotation = 0.0
    var x = 0.0
    var y = 0.0
    var valid: Bool {
        zoom.isFinite && (0.25...8).contains(zoom) && rotation.isFinite && (-180...180).contains(rotation)
        && x.isFinite && (-Self.offsetLimit...Self.offsetLimit).contains(x) && y.isFinite && (-Self.offsetLimit...Self.offsetLimit).contains(y)
    }
    static func angle(_ value: Double) -> Double {
        let result = (value + 180).truncatingRemainder(dividingBy: 360)
        return (result < 0 ? result + 360 : result) - 180
    }
    /// 手势靠近直角时吸附；只在用户旋转时调用，不改旧图或单独平移的角度。
    static func rightAngleSnap(_ rotation: Double) -> Double? {
        guard rotation.isFinite else { return nil }
        let nearest = (rotation / 90).rounded() * 90
        return abs(rotation - nearest) <= 4 ? angle(nearest) : nil
    }
    func snappingRotation() -> Self {
        var result = self
        if let angle = Self.rightAngleSnap(rotation) { result.rotation = angle }
        return result
    }
    func rotatedSize(_ original: CGSize) -> CGSize {
        let radians = rotation * .pi / 180
        return CGSize(width: abs(cos(radians)) * original.width + abs(sin(radians)) * original.height,
                      height: abs(sin(radians)) * original.width + abs(cos(radians)) * original.height)
    }
    func scale(original: CGSize, viewport: CGSize) -> Double {
        let size = rotatedSize(original)
        return max(viewport.width / max(1, size.width), viewport.height / max(1, size.height)) * zoom
    }
    static func legacy(turns: Int, zoom: Double, horizontal: Double, vertical: Double,
                       original: CGSize, viewport: CGSize) -> Self {
        var result = Self(zoom: zoom, rotation: angle(Double(turns) * 90))
        let size = result.rotatedSize(original)
        let scale = result.scale(original: original, viewport: viewport)
        result.x = (0.5 - horizontal) * max(0, size.width * scale - viewport.width) / max(1, viewport.width)
        result.y = (0.5 - vertical) * max(0, size.height * scale - viewport.height) / max(1, viewport.height)
        return result
    }
    func applying(translation: CGSize, magnification: Double, rotation degrees: Double, viewport: CGSize) -> Self {
        Self(zoom: min(8, max(0.25, zoom * magnification)), rotation: Self.angle(rotation + degrees),
             x: min(Self.offsetLimit, max(-Self.offsetLimit, x + translation.width / max(1, viewport.width))),
             y: min(Self.offsetLimit, max(-Self.offsetLimit, y + translation.height / max(1, viewport.height))))
    }
}
