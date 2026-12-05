# CherryBox

CherryBox 是一个主要面向dlsite同人作品的ios音声播放器，支持按作品管理音频、视频与字幕，以及整理人物、收藏夹、跨作品播放列表和收听记录。项目使用 SwiftUI、SwiftData 和 ZIPFoundation。

## 用 Xcode 运行

1. 在 Mac 上用 Xcode 打开 [CherryPlay.xcodeproj](CherryPlay.xcodeproj)。本工程使用 Xcode 27.0 的工程格式，最低部署目标为 iOS 17。编译检查使用 Python 3。
2. 选择 `CherryPlay` scheme 和 iPhone 模拟器，点击运行。首次打开时，Xcode 会解析 ZIPFoundation 依赖。
3. 如需装到 iPhone，在 `CherryPlay` target 的 Signing & Capabilities 中选择自己的 Team。必要时把 Bundle Identifier 改成可注册的标识符。更新自己通过 Xcode 安装的同一份 App 时，继续使用原来的 Team 和 Bundle Identifier。

## 扫描作品

在 App 中选择「添加作品 → 扫描资料库」。默认位置在「文件 → 我的 iPhone → CherryBox → 资料库」，也可以在扫描页更换文件夹。扫描后源文件留在原处。

压缩包请先在 iPhone 的「文件」App 中解压，再扫描解压后的作品文件夹。可以使用 App 内的「导出标准文件夹模板」，也可以参考[作品信息模板](文档模板/README.md)填写 TXT 或 Markdown。

## 备份与恢复

在「设定 → 档案备份与恢复」导出作品与人物资料，或创建轻量档案备份。轻量备份保存档案和收听记录等数据。原音频、视频和字幕请另行备份。

openlist相关功能、统计未经过完整测试。目前推荐作为本地音声播放器使用。

## 最近更新（2026-12-06）

- 首页工具栏新增月度收听与消费总结，支持按月查看和导出图片。
- 轻量档案备份使用封面和人物预览图，减少备份体积。
- 支持采集和填写 DLsite 原价，人物资料默认加入“职业”。
- 首页“好久不见”跟随“本日出勤”定时轮换。

更多内容见[更新记录](CHANGELOG.md)。
