import SwiftUI

/// 三处图片编辑共用手势；同一次手势从原草稿计算，结束后一次写回。
struct ArtworkGestureEditor: View {
    let url: URL?
    var builtinAsset: String? = nil
    let turns: Int
    let zoom: Double
    let horizontal: Double
    let vertical: Double
    @Binding var adjustment: ArtworkAdjustment?
    var preparedThumbnail: DecodedArtworkThumbnail? = nil
    var onBaseChange: ((ArtworkAdjustment?) -> Void)? = nil
    @State private var original: CGSize?
    @GestureState private var delta = Delta()
    private struct Delta {
        var translation = CGSize.zero
        var magnification = 1.0
        var rotation = 0.0
    }
    var body: some View {
        GeometryReader { geometry in
            let imageSize = preparedThumbnail.map { CGSize(width: $0.image.width, height: $0.image.height) } ?? original
            let base = adjustment ?? imageSize.map {
                ArtworkAdjustment.legacy(turns: turns, zoom: zoom, horizontal: horizontal, vertical: vertical,
                                         original: $0, viewport: geometry.size)
            }
            let changed = delta.translation != .zero || delta.magnification != 1 || delta.rotation != 0
            let transformed = base?.applying(translation: delta.translation, magnification: delta.magnification,
                                            rotation: delta.rotation, viewport: geometry.size)
            let snappedAngle = delta.rotation == 0 ? nil : transformed.flatMap { ArtworkAdjustment.rightAngleSnap($0.rotation) }
            let preview = (adjustment != nil || changed)
                ? (delta.rotation == 0 ? transformed : transformed?.snappingRotation()) : nil
            LiveArtworkPreview(url: url, turns: turns, zoom: zoom, horizontal: horizontal, vertical: vertical,
                               adjustment: preview, builtinAsset: builtinAsset, preparedThumbnail: preparedThumbnail, onImageSize: { original = $0 })
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .simultaneously(with: MagnifyGesture())
                    .simultaneously(with: RotateGesture())
                    .updating($delta) { value, state, _ in
                        state.translation = value.first?.first?.translation ?? .zero
                        state.magnification = Double(value.first?.second?.magnification ?? 1)
                        state.rotation = value.second?.rotation.degrees ?? 0
                    }
                    .onEnded { value in
                        guard let base else { return }
                        let translation = value.first?.first?.translation ?? .zero
                        let magnification = Double(value.first?.second?.magnification ?? 1)
                        let rotation = value.second?.rotation.degrees ?? 0
                        guard translation != .zero || magnification != 1 || rotation != 0 else { return }
                        let result = base.applying(translation: translation, magnification: magnification,
                                                   rotation: rotation, viewport: geometry.size)
                        adjustment = rotation == 0 ? result : result.snappingRotation()
                    })
                .sensoryFeedback(.alignment, trigger: snappedAngle) { _, newValue in newValue != nil }
                .accessibilityLabel("图片构图，拖动移动，双指缩放和旋转")
                .accessibilityActions {
                    Button("放大图片") { change(base, zoom: 1.25) }
                    Button("缩小图片") { change(base, zoom: 0.8) }
                    Button("图片右转90度") { change(base, rotation: 90) }
                    Button("图片左移") { change(base, translation: CGSize(width: -20, height: 0), viewport: geometry.size) }
                    Button("图片右移") { change(base, translation: CGSize(width: 20, height: 0), viewport: geometry.size) }
                    Button("图片上移") { change(base, translation: CGSize(width: 0, height: -20), viewport: geometry.size) }
                    Button("图片下移") { change(base, translation: CGSize(width: 0, height: 20), viewport: geometry.size) }
                    Button("重置图片") { adjustment = ArtworkAdjustment() }
                }
                .onChange(of: base, initial: true) { _, value in onBaseChange?(value) }
        }
        .onChange(of: url) { original = nil }
        .onChange(of: builtinAsset) { original = nil }
    }
    private func change(_ base: ArtworkAdjustment?, zoom: Double = 1, rotation: Double = 0,
                        translation: CGSize = .zero, viewport: CGSize = CGSize(width: 1, height: 1)) {
        guard let base else { return }
        adjustment = base.applying(translation: translation, magnification: zoom, rotation: rotation, viewport: viewport)
    }
}

/// 可见操作放在图片外；沿用预览解析出的草稿基准，不移动或遮挡图片窗口。
struct ArtworkAdjustmentControls: View {
    @Binding var adjustment: ArtworkAdjustment?
    let base: ArtworkAdjustment?
    @Environment(\.appTheme) private var theme
    var body: some View {
        HStack(spacing: 16) {
            control("minus.magnifyingglass", label: "缩小图片") { change(zoom: 0.8) }
            control("plus.magnifyingglass", label: "放大图片") { change(zoom: 1.25) }
            control("rotate.right", label: "图片右转90度") { change(rotation: 90) }
            control("arrow.counterclockwise", label: "重置图片调整") { adjustment = ArtworkAdjustment() }
        }
        .frame(maxWidth: .infinity)
        .disabled(base == nil)
    }
    private func control(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .foregroundStyle(theme.palette.accent)
                .background(theme.palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
    private func change(zoom: Double = 1, rotation: Double = 0) {
        guard let base else { return }
        adjustment = base.applying(translation: .zero, magnification: zoom, rotation: rotation,
                                   viewport: CGSize(width: 1, height: 1))
    }
}
