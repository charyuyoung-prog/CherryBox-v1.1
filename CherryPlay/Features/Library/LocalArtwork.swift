import SwiftUI

/// 只解码显示尺寸需要的缩略图，避免大幅立绘占满内存。
struct LocalArtwork: View {
    let url: URL?
    var fit = false
    var maximumPixels = 1200
    var placement: PlayerArtworkPlacement? = nil
    var hidesPlaceholderWhileLoading = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.appTheme) private var theme
    @State private var thumbnail: DecodedArtworkThumbnail?
    @State private var loadedRequest: ArtworkThumbnailRequest?
    @State private var loadedInput: Input?

    private struct Input: Equatable {
        let url: URL?
        let pixels: Int?
        let version: ArtworkContentVersion
    }
    var body: some View {
        GeometryReader { geometry in
            let input = Input(url: url, pixels: ArtworkThumbnailRequest.pixels(for: geometry.size, scale: displayScale, maximum: maximumPixels),
                              version: url.map { MediaContentChanges.shared.artworkVersion(for: $0) } ?? ArtworkContentVersion())
            // 请求会解析符号链接；显示身份必须比较原始输入，不能拿规范路径与原始URL比较。
            let displayed = loadedInput.flatMap { previous in
                previous.url == input.url && previous.version == input.version ? thumbnail : nil
            }
            ZStack {
                if placement == nil { theme.palette.surface }
                if let displayed {
                    let image = UIImage(cgImage: displayed.image)
                    if let placement {
                        let value = placement.normalized
                        let swapsAxes = value.quarterTurns % 2 != 0
                        let imageWidth = swapsAxes ? image.size.height : image.size.width
                        let imageHeight = swapsAxes ? image.size.width : image.size.height
                        let factor = max(geometry.size.width / max(imageWidth, 1), geometry.size.height / max(imageHeight, 1))
                        Image(uiImage: image).resizable()
                            .frame(width: image.size.width * factor, height: image.size.height * factor)
                            .rotationEffect(.degrees(Double(value.quarterTurns) * 90))
                            .scaleEffect(value.scale)
                            .offset(x: value.x * geometry.size.width, y: value.y * geometry.size.height)
                    } else {
                    Image(uiImage: image).resizable()
                        .aspectRatio(contentMode: fit ? .fit : .fill)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                } else if !hidesPlaceholderWhileLoading || input.url == nil || loadedInput == input {
                    Image(systemName: "photo").font(.largeTitle)
                        .foregroundStyle(theme.palette.accent.opacity(0.5))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .artworkPrivacy()
            .clipped()
            .task(id: input) {
                guard let url = input.url, let pixels = input.pixels else {
                    thumbnail = nil; loadedRequest = nil; loadedInput = nil
                    return
                }
                let maker = Task.detached(priority: .userInitiated) {
                    ArtworkThumbnailRequest(url: url, maximumPixels: pixels, crop: nil, version: input.version)
                }
                let preparedRequest = await maker.value
                guard !Task.isCancelled else { return }
                guard let request = preparedRequest else {
                    thumbnail = nil; loadedRequest = nil; loadedInput = input
                    return
                }
                if loadedRequest == request, thumbnail != nil { loadedInput = input; return }
                if let hit = ArtworkThumbnailCache.displayed(request) { thumbnail = hit; loadedRequest = request; loadedInput = input }
                let decoded = await ArtworkThumbnailCache.load(request)
                guard !Task.isCancelled else { return }
                thumbnail = decoded; loadedRequest = request; loadedInput = input
            }
        }
    }
}
