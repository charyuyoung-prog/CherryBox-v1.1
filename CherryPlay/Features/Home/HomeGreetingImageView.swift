import SwiftUI

struct HomeGreetingImageView: View {
    let image: HomeGreetingImage
    var livePreview = false
    @State private var imageURL: URL?
    var editingAdjustment: Binding<ArtworkAdjustment?>? = nil
    var body: some View {
        GeometryReader { geometry in
            if let editingAdjustment {
                ArtworkGestureEditor(url: imageURL, turns: image.turns, zoom: image.zoom,
                                     horizontal: image.horizontal, vertical: image.vertical,
                                     adjustment: editingAdjustment)
            } else if livePreview {
                LiveArtworkPreview(url: imageURL, turns: image.turns, zoom: image.zoom, horizontal: image.horizontal, vertical: image.vertical, adjustment: image.adjustment)
            } else {
                let ratio = Double(geometry.size.width / max(1, geometry.size.height))
                let crop = ArtworkCrop(turns: image.turns, zoom: image.zoom, horizontal: image.horizontal,
                                       vertical: image.vertical, layout: .greeting(ratio), adjustment: image.adjustment)
                CroppedArtwork(url: imageURL, maximumPixels: 1200, crop: crop)
            }
        }.task(id: image.filename) {
            let image = image
            let file = await Task.detached { try? image.url() }.value
            guard !Task.isCancelled else { return }
            imageURL = file
        }
    }
}


/// 编辑时只解码原图一次，拖动和缩放直接改变显示变换，不逐帧排队生成裁剪图。
struct LiveArtworkPreview: View {
    let url: URL?
    let turns: Int
    let zoom: Double
    let horizontal: Double
    let vertical: Double
    var adjustment: ArtworkAdjustment? = nil
    var builtinAsset: String? = nil
    var preparedThumbnail: DecodedArtworkThumbnail? = nil
    var onImageSize: ((CGSize) -> Void)? = nil
    @State private var builtinThumbnail: DecodedArtworkThumbnail?
    @State private var loadedBuiltinAsset: String?
    @State private var thumbnail: DecodedArtworkThumbnail?
    @State private var loadedInput: ArtworkLoadInput?
    @State private var finished = false
    @Environment(\.appTheme) private var theme
    private var displayedBuiltin: DecodedArtworkThumbnail? {
        guard let builtinAsset, PickSilhouette(rawValue: builtinAsset) != nil else { return nil }
        if loadedBuiltinAsset == builtinAsset, let builtinThumbnail { return builtinThumbnail }
        // UIKit复用内置素材缓存；首帧直接显示当前素材，不闪错误占位或上一张头像。
        return UIImage(named: builtinAsset)?.cgImage.map(DecodedArtworkThumbnail.init)
    }
    var body: some View {
        let input = ArtworkLoadInput(url: url, pixels: 1600)
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                theme.palette.surface
                if let thumbnail = builtinAsset != nil ? displayedBuiltin : (preparedThumbnail ?? (loadedInput == input ? thumbnail : nil)) {
                    let original = CGSize(width: thumbnail.image.width, height: thumbnail.image.height)
                    if let adjustment {
                        let scale = adjustment.scale(original: original, viewport: geometry.size)
                        Image(uiImage: UIImage(cgImage: thumbnail.image)).resizable()
                            .frame(width: original.width * scale, height: original.height * scale)
                            .rotationEffect(.degrees(adjustment.rotation))
                            .position(x: geometry.size.width * (0.5 + adjustment.x),
                                      y: geometry.size.height * (0.5 + adjustment.y))
                    } else {
                        let rotated = turns % 2 == 0 ? original : CGSize(width: original.height, height: original.width)
                        let scale = max(geometry.size.width / rotated.width, geometry.size.height / rotated.height) * zoom
                        Image(uiImage: UIImage(cgImage: thumbnail.image))
                            .resizable().frame(width: original.width * scale, height: original.height * scale)
                            .rotationEffect(.degrees(Double(turns) * 90))
                            .frame(width: rotated.width * scale, height: rotated.height * scale)
                            .offset(x: -max(0, rotated.width * scale - geometry.size.width) * horizontal,
                                    y: -max(0, rotated.height * scale - geometry.size.height) * vertical)
                    }
                } else if finished || url == nil {
                    Text("图片暂时无法显示").font(.caption).foregroundStyle(theme.palette.secondaryText)
                } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(width: geometry.size.width, height: geometry.size.height).artworkPrivacy().clipped()
        }
        .task(id: builtinAsset) {
            builtinThumbnail = nil; loadedBuiltinAsset = nil
            guard let builtinAsset, PickSilhouette(rawValue: builtinAsset) != nil else { return }
            await Task.yield()
            guard !Task.isCancelled, let image = UIImage(named: builtinAsset)?.cgImage else { return }
            builtinThumbnail = DecodedArtworkThumbnail(image); loadedBuiltinAsset = builtinAsset
            onImageSize?(CGSize(width: image.width, height: image.height))
        }
        .task(id: input) {
            thumbnail = nil; loadedInput = nil
            guard preparedThumbnail == nil else { return }
            finished = false
            let request = await input.request()
            guard !Task.isCancelled else { return }
            guard let request else {
                thumbnail = nil; loadedInput = nil; finished = true
                return
            }
            let result = await ArtworkThumbnailCache.load(request)
            guard !Task.isCancelled else { return }
            thumbnail = result; loadedInput = input; finished = true
            if let result { onImageSize?(CGSize(width: result.image.width, height: result.image.height)) }
        }
    }
}
