import Foundation
import SwiftData

/// 一整部作品的本地资料与音轨关系；分类会在对应阶段加入。
@Model
final class Work {
    @Attribute(.unique) var id: UUID = UUID()
    /// 销售平台独立于内部 UUID；nil 表示旧资料或尚未识别。
    var salesPlatform: String? = nil
    var officialTitle: String = ""
    var customTitle: String = ""
    /// nil 跟随原文；用户覆盖不改写官方资料。
    var customSynopsis: String? = nil
    var customCharacters: String? = nil
    /// 从作品音轨清单移除的路径；媒体、进度及音轨身份保留。
    var excludedAudioPaths: Data? = nil
    /// 文档相对路径的手动顺序与移出清单状态。
    var documentOrganization: Data? = nil
    /// 用户在各播放器模式、方向下调整的封面构图；nil 沿用默认，不改官方图片。
    var playerArtworkPlacements: Data? = nil
    /// nil 跟随原资料；空字符串明确清空用户 CV。
    var customCV: String? = nil
    /// 原始 CV 到用户统一写法的明确对应；不依赖名单顺序。
    var customCVAliases: Data? = nil
    /// 逐角色明确配对；独立于声优别名和原资料，键为稳定角色身份。
    var customRoleCVs: Data? = nil
    /// 保留旧版 SwiftData 字段，供已有资料库升级。
    var customRoleAppearances: Data? = nil
    var importedAt: Date = Date()
    var favorite: Bool = false
    var isHidden: Bool = false
    /// 独立于隐藏；软删除只改变此时间，关系及媒体原位保留。
    var trashedAt: Date? = nil
    /// 音频文件夹的显式显隐覆盖；nil表示全部跟随全局默认。
    var audioFolderOverrides: Data? = nil
    /// 首页快捷作品入口，独立于将来的收藏文件夹。
    var isPinnedToHome: Bool = false
    /// 远端关联独立于本地媒体；只存定位信息，不含密码或签名 URL。
    var openListSource: Data? = nil
    var usesOpenList: Bool = false
    var openListExcludedPaths: Data? = nil
    var openListFolderOverrides: Data? = nil
    /// 默认资料库扫描的来源条目；仅建档时也保留定位，重复扫描不重复建档。
    /// 不参与故事身份，文件失联不清档案；自选根目录将在后续关联阶段扩展。
    var libraryScanPath: String? = nil
    var mediaDirectory: String = ""
    /// 独立保存作品文字资料；媒体缺失时仍可重建人物、简介与消费档案。
    var overviewArchive: Data? = nil
    /// 按作品恢复的收听历史，独立于文件和新音轨。
    var restoredListening: Data? = nil
    var fileCount: Int = 0
    var audioCount: Int = 0
    /// 0 表示尚未建立持久音轨；成功保存后才更新，失败可在下次打开时重试。
    var trackRecordsVersion: Int = 0
    @Relationship(deleteRule: .cascade, inverse: \Track.work)
    var tracks: [Track] = []
    /// 一部作品可以关联多位角色；取消角色关联不删除作品或名片。
    @Relationship(deleteRule: .nullify, inverse: \PickProfile.linkedWorks)
    var characterProfiles: [PickProfile] = []

    init(customTitle: String) {
        self.customTitle = customTitle
    }

    var displayTitle: String {
        displayTitle(fallback: WorkMetadataArchive.read(overviewArchive)?.importFallbackTitle ?? "")
    }

    func displayTitle(fallback: @autoclosure () -> String) -> String {
        let title = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        if !officialTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return officialTitle }
        return fallback()
    }
}
