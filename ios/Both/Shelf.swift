import AppIntents
import Foundation

/// What the widgets show. The app writes it, with its pictures beside it, and the widgets only read it.
nonisolated struct Shelf: Codable, Equatable {
    struct Item: Codable, Equatable {
        /// The album's number.
        let id: String, title: String, artist: String
        /// The song that's on, or the one it was left at.
        let song: String?
        /// Red, green and blue, from 0 to 1.
        let ink: [Double], dim: [Double]
        /// The names of its pictures.
        let cover: String?, wash: String
    }
    var items: [Item] = []
    /// The first one is playing.
    var playing = false

    static let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.matthewlyle.tinytunes")?.appending(path: "widgets")
    static func read() -> Shelf {
        guard let f = folder, let d = try? Data(contentsOf: f.appending(path: "shelf.json")) else { return Shelf() }
        return (try? JSONDecoder().decode(Shelf.self, from: d)) ?? Shelf()
    }

    /// The Lock Screen only takes links.
    static func link(_ id: String) -> URL { URL(string: "tinytunes://album/")!.appending(path: id) }
}

/// Play on a widget. iOS runs it in the app, opening that behind the scenes when it has to.
struct ShelfPress: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or pause"
    static let isDiscoverable = false
    /// The app says what it does.
    @MainActor static var act: @MainActor @Sendable (String) async -> Void = { _ in }

    @Parameter(title: "Album") var album: String
    init() {}
    init(_ id: String) { album = id }

    func perform() async throws -> some IntentResult {
        await Self.act(album)
        return .result()
    }
}

/// The control, for the Lock Screen's corners, Control Center and the Action button.
struct ShelfSwitch: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or pause"
    static let isDiscoverable = false
    @MainActor static var act: @MainActor @Sendable (Bool) async -> Void = { _ in }

    @Parameter(title: "Playing") var value: Bool

    func perform() async throws -> some IntentResult {
        await Self.act(value)
        return .result()
    }
}

/// Anywhere else on a Home Screen widget.
struct ShelfOpen: AppIntent {
    static let title: LocalizedStringResource = "Open an album"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.immediate)
    @MainActor static var act: @MainActor @Sendable (String) async -> Void = { _ in }

    @Parameter(title: "Album") var album: String
    init() {}
    init(_ id: String) { album = id }

    func perform() async throws -> some IntentResult {
        await Self.act(album)
        return .result()
    }
}
