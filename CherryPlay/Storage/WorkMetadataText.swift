import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// 新建作品时使用的文件夹模板，子目录供用户放置素材。
struct WorkFolderTemplateDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.folder] }
    private static let metadataFilename = "作品信息.txt"
    private static let folderNames = ["01_正篇", "02_特典", "03_立绘", "04_free talk"]
    private let text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.fileWrappers?[Self.metadataFilename]?.regularFileContents,
              let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
        self.text = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        var children = [Self.metadataFilename: FileWrapper(regularFileWithContents: Data(text.utf8))]
        for name in Self.folderNames {
            children[name] = FileWrapper(directoryWithFileWrappers: [:])
        }
        for (name, symbol, title) in [
            ("cover.png", "photo", "封面示例"),
            ("character_角色名.png", "person.crop.rectangle", "角色示例")
        ] {
            children[name] = FileWrapper(regularFileWithContents: try Self.sampleImage(symbol: symbol, title: title))
        }
        return FileWrapper(directoryWithFileWrappers: children)
    }

    /// 仅供替换的占位图，不含用户资料。
    private static func sampleImage(symbol: String, title: String) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800), format: format)
        let image = renderer.image { context in
            UIColor.systemGray6.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            UIImage(systemName: symbol)?.withTintColor(.systemGray, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: 200, y: 260, width: 200, height: 160))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor.darkGray
            ]
            let text = title as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (600 - size.width) / 2, y: 460), withAttributes: attributes)
        }
        guard let data = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

@MainActor enum WorkMetadataText {
    static let template = """
    # 作品信息

    文件夹命名方式：RJ/BJ码_作品名
    例如：RJ123456_作品名 或 BJ123456_作品名

    ## 基本信息
    - 标题：作品名称
    - 车牌：RJ123456
    - 社团：社团名称
    - 声优：声优 1 / 声优 2
    - 发售日：2026-10-09
    - 翻译：

    ## 购买信息
    - 购入价：0
    - 币种：pt
    - 购入时间：2026-10-09

    ## 剧情简介
    在这里填写剧情简介。

    ## 角色介绍
    ### 角色
    - 姓名：角色名
    - 声优：声优姓名
    - 年龄：未知
    介绍：
    在这里填写这位角色的介绍。

    ### 角色
    - 姓名：角色名2
    - 声优：声优姓名
    - 年龄：未知
    介绍：
    在这里填写这位角色的介绍。

    ### 角色
    - 姓名：角色名3
    - 声优：声优姓名
    - 年龄：未知
    介绍：
    在这里填写这位角色的介绍。

    ## 音轨信息
    ### 音轨
    - 标题：曲目名称
    - 音频文件：01_正篇/01.wav
    - 内容要素：耳语／环境音

    ### 音轨
    - 标题：曲目名称2
    - 音频文件：01_正篇/02.wav
    - 内容要素：耳语／环境音

    ### 音轨
    - 标题：曲目名称3
    - 音频文件：01_正篇/03.wav
    - 内容要素：耳语／环境音
    """ + "\n"

    static func export(work: Work, presentation: WorkPresentation, includesAvailability: Bool = true) -> String {
        let overview = presentation.overview
        var fields = WorkInfoEditing.fields(overview).filter { !$0.value.isEmpty && !WorkInfoEditing.isLegacySeriesField($0.key) }
        for key in ["CV", "聲優", "声优"] { fields.removeValue(forKey: key) }
        let actors = WorkCV.names(overview: overview, customCV: work.customCV, customCVAliases: work.customCVAliases)
        if !actors.isEmpty { fields["声优"] = actors.joined(separator: "、") }
        fields["标题"] = work.displayTitle
        let purchases = Set(["购入价", "币种", "购入时间", "购入日期"])
        let keys = fields.keys.sorted()
        func lines(_ names: [String]) -> String {
            names.map { "- \($0)：\(fields[$0] ?? "")" }.joined(separator: "\n")
        }
        let synopsis = work.customSynopsis ?? overview.synopsis
        let characters = characterText(work.customCharacters ?? overview.characters)
        let appreciation = overview.appreciation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let excluded = WorkAudioManagementStore.excludedPaths(for: work)
        let mappings = work.usesOpenList ? [:] : overview.audioFilePaths
        let tracks = presentation.groups.flatMap(\.tracks).map {
            let path = mappings[$0.relativePath] ?? $0.relativePath
            let mapping = path == $0.relativePath ? "" : "\n- 档案音轨路径：\($0.relativePath)"
            let status = path.isEmpty ? "暂未关联" : $0.isAvailable ? "可用" : "文件缺失"
            let availability = includesAvailability ? "\n- 文件状态：\(status)" : ""
            return "### 音轨\n- 标题：\($0.title)\n- 音频文件：\(path)\(mapping)\(availability)\n- 清单状态：\(excluded.contains($0.relativePath) ? "已隐藏" : "已加入")\n- 内容要素：\($0.tags.joined(separator: "／"))"
        }.joined(separator: "\n\n")
        return "# 作品信息\n\n## 基本信息\n\(lines(keys.filter { !purchases.contains($0) }))\n\n"
            + "## 购买信息\n\(lines(keys.filter { purchases.contains($0) }))\n\n"
            + "## 剧情简介\n\(synopsis)\n\n## 角色介绍\n\(characters)\n\n"
            + "## 音轨信息\n\(tracks)\n"
            + (appreciation.isEmpty ? "" : "\n## 赏析\n\(appreciation)\n")
    }
    private static func characterText(_ text: String) -> String {
        WorkIntroduction.characters(from: text).map { character in
            let fields = character.fields.filter { !WorkRoleAppearance.isClassificationField(label: $0.label, value: $0.value) }
            return "### 角色\n- 姓名：" + character.name
                + fields.map { "\n- " + $0.label + "：" + $0.value }.joined()
                + (character.description.isEmpty ? "" : "\n\n介绍：\n" + character.description)
        }.joined(separator: "\n\n")
    }
}
