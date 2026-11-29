import SwiftUI
import SwiftData

struct DLsiteDescriptionSavedSheet: View {
    let work: Work
    let expectedArchive: Data?
    let expectedSynopsis: String?
    let expectedCharacters: String?
    let onSaved: () -> Void
    @State private var draft: DLsiteDescription
    @State private var translating = false
    @State private var error: String?
    @State private var imageURLs: [String: URL] = [:]
    @State private var roleNames: [String] = []
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(work: Work, description: DLsiteDescription, onSaved: @escaping () -> Void) {
        self.work = work; expectedArchive = work.overviewArchive; self.onSaved = onSaved
        expectedSynopsis = work.customSynopsis; expectedCharacters = work.customCharacters
        _draft = State(initialValue: description)
    }
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DLsiteDescriptionContent(description: $draft, imageURLs: imageURLs,
                        roleNames: roleNames, translating: $translating)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }.padding(16).frame(maxWidth: 700).frame(maxWidth: .infinity)
            }.task(id: draft.imageReferences.map { $0.id + ":" + ($0.path ?? "") }) {
                let references = draft.imageReferences
                let directory = work.mediaDirectory
                let archive = expectedArchive
                let characters = expectedCharacters
                let worker = Task.detached(priority: .userInitiated) {
                    let saved = WorkMetadataArchive.read(archive)
                    let names = WorkIntroduction.characters(from: characters ?? saved?.characters ?? "").map(\.name)
                    let root = directory.isEmpty ? nil : try? WorkFiles.url(for: directory)
                    let urls = Dictionary(uniqueKeysWithValues: references.compactMap { element -> (String, URL)? in
                        guard let path = element.path, BackupManifest.safePath(path) else { return nil }
                        if let image = saved?.documentImages?[path] {
                            guard let url = try? image.url() else { return nil }
                            return (element.id, url)
                        }
                        guard let root,
                              let url = try? WorkFiles.mediaFileURL(for: path, in: root),
                              (url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/") || ArchiveAssets.isPrivateImage(url)) else { return nil }
                        return (element.id, url)
                    })
                    return (urls, names)
                }
                let loaded = await worker.value
                guard !Task.isCancelled else { return }
                imageURLs = loaded.0; roleNames = loaded.1
            }.scrollDismissesKeyboard(.interactively).background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .navigationTitle("归档采集内容").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("归档") { save() }.disabled(translating || !draft.sections.contains(where: { $0.destination != nil })) }
                }
        }
    }
    private func save() {
        do { try DLsiteDescriptionStore.archiveIntroduction(draft, for: work, expectedArchive: expectedArchive, expectedSynopsis: expectedSynopsis, expectedCharacters: expectedCharacters, in: context); onSaved(); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
