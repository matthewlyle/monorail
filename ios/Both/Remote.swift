import ActivityKit
import AppIntents
import Foundation

/// What the Lock Screen shows while a speaker plays.
nonisolated struct Remote: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String, artist: String, room: String
        /// The album or playlist, which is still right after the song is over and nobody has told the Lock Screen about the next one.
        var record: String, by: String
        var playing: Bool, start: Date, end: Date, at: Double
        /// Red, green and blue, from 0 to 1.
        var back: [Double], ink: [Double]
        /// Everything together has to stay under 4 KB, so it's a small one.
        var cover: Data?
    }
}

/// A button on the Lock Screen. iOS runs it in the app, opening that behind the scenes when it has to.
struct RemotePress: LiveActivityIntent {
    static let title: LocalizedStringResource = "Control the speaker"
    static let isDiscoverable = false
    nonisolated enum Key: String { case play, pause, next, previous }
    /// The app says what they do.
    @MainActor static var act: @MainActor @Sendable (Key) async -> Void = { _ in }

    @Parameter(title: "Button") var key: String
    init() {}
    init(_ k: Key) { key = k.rawValue }

    func perform() async throws -> some IntentResult {
        if let k = Key(rawValue: key) { await Self.act(k) }
        return .result()
    }
}
