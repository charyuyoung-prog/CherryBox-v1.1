import Foundation
import SwiftData

@MainActor enum DLsiteDescriptionStore {
    static func archiveIntroduction(_ value: DLsiteDescription, for work: Work, expectedArchive: Data?, expectedSynopsis: String?, expectedCharacters: String?, in context: ModelContext) throws {
        guard value.valid, !work.isDeleted, work.trashedAt == nil, work.overviewArchive == expectedArchive,
              work.customSynopsis == expectedSynopsis, work.customCharacters == expectedCharacters,
              var archive = WorkMetadataArchive.read(expectedArchive), let old = archive.dlsiteDescription,
              sourceOnly(value) == sourceOnly(old) else { throw WorkMetadataUpdateError.stale }
        let routed = try value.appendingIntroduction(synopsis: expectedSynopsis ?? archive.synopsis, characters: expectedCharacters ?? archive.characters)
        var consumed = value
        for index in consumed.sections.indices { consumed.sections[index].destination = nil }
        archive.dlsiteDescription = consumed
        let encoded = try archive.encoded()
        work.customSynopsis = routed.synopsis.isEmpty ? expectedSynopsis : routed.synopsis
        work.customCharacters = routed.characters.isEmpty ? expectedCharacters : routed.characters
        work.overviewArchive = encoded
        do { try context.save() }
        catch { work.overviewArchive = expectedArchive; work.customSynopsis = expectedSynopsis; work.customCharacters = expectedCharacters; throw error }
    }
    static func saveTranslations(_ value: DLsiteDescription, for work: Work, expectedArchive: Data?, in context: ModelContext) throws {
        guard value.valid, !work.isDeleted, work.trashedAt == nil, work.overviewArchive == expectedArchive,
              var archive = WorkMetadataArchive.read(expectedArchive), let old = archive.dlsiteDescription,
              sourceOnly(value) == sourceOnly(old) else { throw WorkMetadataUpdateError.stale }
        archive.dlsiteDescription = value
        work.overviewArchive = try archive.encoded()
        do { try context.save() }
        catch { work.overviewArchive = expectedArchive; throw error }
    }
    private static func sourceOnly(_ value: DLsiteDescription) -> DLsiteDescription {
        var copy = value; copy.translationTarget = nil; copy.translationEngine = nil
        for section in copy.sections.indices {
            copy.sections[section].translatedTitle = nil
            copy.sections[section].editedText = nil
            copy.sections[section].destination = nil
            copy.sections[section].characterName = nil
            for item in copy.sections[section].elements.indices { copy.sections[section].elements[item].translatedText = nil }
        }
        return copy
    }
}
