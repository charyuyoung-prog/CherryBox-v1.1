import Foundation

nonisolated enum PlayerArtworkSource: String, Codable, Sendable {
    case character, cover
}

nonisolated struct PlayerArtworkCharacter: Identifiable, Sendable {
    let id: String
    let name: String
    var url: URL?
}

/// 位移按显示区域比例保存，换设备尺寸后仍保持相同构图；不改写原始图片。
nonisolated struct PlayerArtworkPlacement: Codable, Equatable, Sendable {
    var x: Double = 0
    var y: Double = 0
    var scale: Double = 1
    var quarterTurns: Int = 0
    /// 旧记录没有此字段，仍使用封面；新调整默认角色图。
    var source: PlayerArtworkSource? = .character
    var characterID: String? = nil
    var selectedSource: PlayerArtworkSource { source ?? .cover }

    func cyclingImage(characters: [PlayerArtworkCharacter], hasCover: Bool) -> Self {
        var choices = characters.map { Self(source: .character, characterID: $0.id) }
        if choices.isEmpty { choices = [Self(source: .character)] }
        if hasCover { choices.append(Self(source: .cover)) }
        let current = choices.firstIndex {
            $0.selectedSource == selectedSource && (selectedSource == .cover || $0.characterID == (characterID ?? characters.first?.id))
        }
        return choices[((current ?? -1) + 1) % choices.count]
    }

    var normalized: Self {
        Self(x: x.isFinite ? min(2, max(-2, x)) : 0,
             y: y.isFinite ? min(2, max(-2, y)) : 0,
             scale: scale.isFinite ? min(3, max(0.5, scale)) : 1,
             quarterTurns: ((quarterTurns % 4) + 4) % 4,
             source: selectedSource, characterID: characterID)
    }
}

extension Work {
    func artworkPlacement(for key: String, decoded: [String: PlayerArtworkPlacement]? = nil,
                          defaultSource: PlayerArtworkSource = .character) -> PlayerArtworkPlacement {
        let fallback = PlayerArtworkPlacement(source: defaultSource)
        if let decoded { return decoded[key]?.normalized ?? fallback }
        guard let playerArtworkPlacements,
              let values = try? JSONDecoder().decode([String: PlayerArtworkPlacement].self, from: playerArtworkPlacements)
        else { return fallback }
        return values[key]?.normalized ?? fallback
    }

    func setArtworkPlacement(_ placement: PlayerArtworkPlacement, for key: String) throws {
        var values = try playerArtworkPlacements.map {
            try JSONDecoder().decode([String: PlayerArtworkPlacement].self, from: $0)
        } ?? [:]
        values[key] = placement.normalized
        playerArtworkPlacements = try JSONEncoder().encode(values)
    }
}
