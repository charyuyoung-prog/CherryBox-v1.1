import SwiftUI

nonisolated struct HomeGreetingWorkImage: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let workTitle: String

    /// 递归列出关联作品的图片，跳过符号链接，保持访问范围在作品目录内。
    static func collect(_ folders: [(String, String)]) -> [Self] {
        var result: [Self] = []
        var seen = Set<URL>()
        for (title, path) in folders {
            guard let library = try? WorkFiles.libraryURL(),
                  let directory = try? BackupArchive.safeURL(path, in: library),
                  let enumerator = FileManager.default.enumerator(at: directory,
                    includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { continue }
            let root = directory.resolvingSymlinksInPath().path + "/"
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { continue }
                if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
                guard values.isRegularFile == true,
                      HomeGreetingImage.extensions.contains(url.pathExtension.lowercased()),
                      url.resolvingSymlinksInPath().path.hasPrefix(root), seen.insert(url).inserted else { continue }
                result.append(Self(url: url, workTitle: title))
            }
        }
        return result.sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
    }
}
struct HomeGreetingWorkImagePicker: View {
    let images: [HomeGreetingWorkImage]
    let select: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 14) {
                    ForEach(images) { image in
                        Button {
                            select(image.url); dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HomeGreetingWorkThumbnail(url: image.url)
                                Text(image.url.lastPathComponent).font(.caption).lineLimit(1)
                                Text(image.workTitle).font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
                if images.isEmpty { Text("暂无图片").foregroundStyle(theme.palette.secondaryText).padding() }
            }
            .background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("作品图片").font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme == .day ? theme.palette.primaryText : Color.primary)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44)
                    }.accessibilityLabel("取消")
                }
            }
        }
    }
}
private struct HomeGreetingWorkThumbnail: View {
    let url: URL
    var body: some View {
        LocalArtwork(url: url, maximumPixels: 320)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
