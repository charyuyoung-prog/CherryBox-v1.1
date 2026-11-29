import Foundation

nonisolated enum PlaybackSeekPreferences {
    static let backwardKey = "playback.seekBackwardSeconds"
    static let forwardKey = "playback.seekForwardSeconds"
    static let options = [5, 10, 15, 30, 60]
    static func seconds(for key: String, defaults: UserDefaults = .standard) -> Int {
        let value = defaults.integer(forKey: key)
        return options.contains(value) ? value : 10
    }
}
