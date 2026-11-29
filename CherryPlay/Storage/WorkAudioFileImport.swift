import Foundation

/// 单独音频保持原文件名，流式复制到本次新建的作品目录。
nonisolated enum WorkAudioFileImport {
    static func copy(_ urls: [URL], to directory: URL) throws {
        guard !urls.isEmpty, urls.count <= 500 else { throw ReadError.count }
        let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { opened.forEach { $0.stopAccessingSecurityScopedResource() } }
        var names = Set<String>()
        for source in urls {
            try Task.checkCancellation()
            let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  WorkFiles.playableExtensions.contains(source.pathExtension.lowercased()),
                  !source.lastPathComponent.hasPrefix(".") else { throw ReadError.file }
            guard names.insert(source.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw WorkFileImportError.collision(source.lastPathComponent)
            }
            try ZIPImporter.copySource(source, to: directory.appendingPathComponent(source.lastPathComponent)) { _, _ in }
        }
    }

    enum ReadError: LocalizedError {
        case count, file, audio
        var errorDescription: String? {
            switch self {
            case .count: "请选择 1～500 个音频文件，这些文件会加入同一部作品。"
            case .file: "请选择支持的普通音频文件，不能使用文件夹或符号链接。"
            case .audio: "所选文件包含无法读取或时长无效的音频，本次没有创建作品。"
            }
        }
    }
}
