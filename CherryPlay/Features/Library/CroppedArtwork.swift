import SwiftUI

/// 裁剪参数是加载身份的一部分，绘制只消费已准备的图片。
struct CroppedArtwork: View {
    let url: URL?
    var maximumPixels = 1200
    var crop: ArtworkCrop?
    @State private var thumbnail: DecodedArtworkThumbnail?
    @State private var loadedInput: ArtworkLoadInput?
    @State private var finished = false
    @Environment(\.appTheme) private var theme
    init(url: URL?, maximumPixels: Int = 1200, crop: ArtworkCrop? = nil) {
        self.url = url; self.maximumPixels = maximumPixels; self.crop = crop
    }
    // 兼容测试／已有调用；不在此入口刷新文件属性。
    init(request: ArtworkThumbnailRequest?) {
        url = request?.url; maximumPixels = request?.maximumPixels ?? 1200; crop = request?.crop
    }
    var body: some View {
        let input = ArtworkLoadInput(url: url, pixels: maximumPixels, crop: crop)
        GeometryReader { geometry in
            ZStack {
                theme.palette.surface
                if loadedInput == input, let thumbnail {
                    Image(uiImage: UIImage(cgImage: thumbnail.image)).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                } else if url == nil || (loadedInput == input && finished) {
                    Text("图片暂时无法显示").font(.caption).foregroundStyle(theme.palette.secondaryText)
                } else { ProgressView() }
            }.frame(width: geometry.size.width, height: geometry.size.height).artworkPrivacy().clipped()
        }.task(id: input) {
            guard let request = await input.request(), !Task.isCancelled else {
                if !Task.isCancelled { thumbnail = nil; loadedInput = input; finished = true }
                return
            }
            if loadedInput == input, thumbnail != nil { return }
            let result = await ArtworkThumbnailCache.load(request)
            guard !Task.isCancelled else { return }
            thumbnail = result; loadedInput = input; finished = true
        }
    }
}
