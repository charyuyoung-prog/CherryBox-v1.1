import SwiftUI

/// 仅操作临时草稿，点击保存后才交给播放器写入作品。
struct PlayerArtworkEditor: View {
    @Binding var placement: PlayerArtworkPlacement
    let onCancel: () -> Void
    let onSave: () -> Void
    var hasCoverImage = false
    var characters: [PlayerArtworkCharacter] = []
    var imageDisplaySize: CGSize? = nil
    var imageWidthFraction: CGFloat = 1
    var imageHeightFraction: CGFloat = 1
    var imageHeightExtra: CGFloat = 0
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var landscape: Bool { verticalSizeClass == .compact }
    @Environment(\.appTheme) private var theme
    @State private var dragStart: CGSize?
    @State private var scaleStart: Double?

    var body: some View {
        GeometryReader { geometry in
            let imageWidth = imageDisplaySize?.width ?? (geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing) * imageWidthFraction
            let imageHeight = imageDisplaySize?.height ?? (geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom + imageHeightExtra) * imageHeightFraction
            ZStack {
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture().onChanged { value in
                        if dragStart == nil { dragStart = CGSize(width: placement.x, height: placement.y) }
                        guard let dragStart else { return }
                        placement.x = Double(dragStart.width + value.translation.width / max(imageWidth, 1))
                        placement.y = Double(dragStart.height + value.translation.height / max(imageHeight, 1))
                        placement = placement.normalized
                    }.onEnded { _ in dragStart = nil })
                    .simultaneousGesture(MagnifyGesture().onChanged { value in
                        if scaleStart == nil { scaleStart = placement.scale }
                        placement.scale = min(3, max(0.5, (scaleStart ?? 1) * value.magnification))
                    }.onEnded { _ in scaleStart = nil })
                    .accessibilityLabel("封面调整区域，拖动移动，双指缩放")
                VStack(spacing: 12) {
                    HStack {
                        Button(action: onCancel) {
                            PageActionSymbol(symbol: "xmark")
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("取消")
                        Spacer()
                        Text("调整封面").font(.headline)
                        Spacer()
                        Button(action: onSave) {
                            PageActionSymbol(symbol: "checkmark")
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("保存")
                    }.font(.subheadline.weight(.semibold)).frame(height: 52)
                        .padding(.horizontal, 14)
                        .modifier(MiniPlayerGlass(radius: 26, backingOpacity: 0.08))
                    Spacer(minLength: 0)
                    if landscape { landscapeTools } else {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            imageSourceButton(.character, title: selectedCharacterName, icon: "person.crop.rectangle")
                            imageSourceButton(.cover, title: "封面图", icon: "photo")
                                .disabled(!hasCoverImage)
                        }
                        HStack(spacing: 12) {
                            Image(systemName: "minus.magnifyingglass")
                            Slider(value: $placement.scale, in: 0.5...3)
                                .accessibilityLabel("封面缩放")
                            Text(placement.scale.formatted(.percent.precision(.fractionLength(0))))
                                .font(.caption.monospacedDigit()).frame(width: 44)
                            Image(systemName: "plus.magnifyingglass")
                        }.frame(height: 36)
                        HStack(spacing: 0) {
                            Button { placement.quarterTurns = (placement.quarterTurns + 3) % 4 } label: {
                                Label("左转", systemImage: "rotate.left")
                                    .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                            }
                            Button { placement = PlayerArtworkPlacement(source: placement.selectedSource, characterID: placement.characterID) } label: {
                                Text("恢复默认")
                                    .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                            }
                            Button { placement.quarterTurns = (placement.quarterTurns + 1) % 4 } label: {
                                Label("右转", systemImage: "rotate.right")
                                    .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                            }
                        }.font(.subheadline)
                    }.padding(14).modifier(MiniPlayerGlass(radius: 26, backingOpacity: 0.16))
                    }
                }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
            }.foregroundStyle(theme.palette.accent).tint(theme.palette.accent).buttonStyle(.plain)
        }
    }

    private var selectedCharacterName: String {
        (characters.first { $0.id == placement.characterID } ?? characters.first)?.name ?? "角色图"
    }

    private var landscapeTools: some View {
        HStack(spacing: 12) {
            Button {
                placement = placement.cyclingImage(characters: characters, hasCover: hasCoverImage)
            } label: {
                Label(placement.selectedSource == .character ? selectedCharacterName : "封面图",
                      systemImage: placement.selectedSource == .character ? "person.crop.rectangle" : "photo")
                    .font(.subheadline).lineLimit(1).frame(width: 110, height: 44)
            }.accessibilityLabel("切换下一张图片")
            Slider(value: $placement.scale, in: 0.5...3).accessibilityLabel("封面缩放")
            Text(placement.scale.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit()).frame(width: 40)
            Button { placement.quarterTurns = (placement.quarterTurns + 3) % 4 } label: {
                Image(systemName: "rotate.left").frame(width: 44, height: 44)
            }.accessibilityLabel("左转九十度")
            Button { placement = PlayerArtworkPlacement(source: placement.selectedSource, characterID: placement.characterID) } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
            }.accessibilityLabel("恢复默认")
            Button { placement.quarterTurns = (placement.quarterTurns + 1) % 4 } label: {
                Image(systemName: "rotate.right").frame(width: 44, height: 44)
            }.accessibilityLabel("右转九十度")
        }.padding(.horizontal, 12).frame(height: 52)
            .modifier(MiniPlayerGlass(radius: 26, backingOpacity: 0.16))
    }

    private func imageSourceButton(_ source: PlayerArtworkSource, title: String, icon: String) -> some View {
        Button {
            if source == .character {
                placement = placement.cyclingImage(characters: characters, hasCover: hasCoverImage)
            } else if placement.selectedSource != source {
                placement = PlayerArtworkPlacement(source: source)
            }
        } label: {
            HStack(spacing: 6) {
                Label(title, systemImage: icon)
                if placement.selectedSource == source { Image(systemName: "checkmark") }
            }.font(.subheadline).frame(maxWidth: .infinity).frame(height: 36)
                .background(theme.palette.accent.opacity(placement.selectedSource == source ? 0.16 : 0.04), in: Capsule())
        }.accessibilityAddTraits(placement.selectedSource == source ? [.isSelected] : [])
    }
}
