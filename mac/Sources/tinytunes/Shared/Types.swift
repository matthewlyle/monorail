import Foundation

/// What a tile opens.
enum Go: Hashable {
    case record(Record)
    case collection(Collection)
    case artist(String)
}

/// Something that fills the window and plays: an album or a playlist.
struct Record: Hashable {
    enum Kind { case album, playlist }
    let kind: Kind, id: String, title: String, line: String, artist: String?, albums: [String]
    var start = 0
    /// The second to start that song at.
    var from = 0.0

    static func == (a: Record, b: Record) -> Bool { a.kind == b.kind && a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id); h.combine(kind) }
}

struct Entry {
    /// A face is round: an artist's photo, or their newest cover when there is none.
    enum Look { case cover, mosaic, stack, hero, face }
    let go: Go, title: String, sub: String, covers: [Album], look: Look
    /// Shown large while scrolling quickly.
    var mark = ""
    /// The song it was left at.
    var paused: String?
    var note: String { paused.map { "Paused at \($0)" } ?? "" }
    var from: Double { if case .record(let r) = go { r.from } else { 0 } }
    var photo: String? = nil
}

/// One song on its way to playing, playing, or played. `record` is what it was started from: a record or a playlist.
struct Queued: Equatable {
    let id: Int, record: Record, track: Track
    /// Its place in the record or playlist.
    let index: Int
    let album: Album
    /// You added it, so playing something else keeps it.
    var mine = false
    /// It came from a radio, so its album doesn't surround it.
    var stray = false
    var artist: String { track.artist ?? album.artist }
}

/// Songs that keep coming, chosen from an artist or a song.
nonisolated struct Radio: Codable, Equatable, Sendable {
    let name: String, artist: String
    /// The song it's from. Without one it's the artist's.
    var track: String?
}

/// Something in the library that matches what you typed.
nonisolated struct Hit: Decodable, Sendable, Identifiable {
    enum Kind: String, Decodable, Sendable { case artist, record, song, playlist, collection }
    let kind: Kind, title: String, album: String, n: Int
    private let key: String
    var id: String { kind.rawValue + key + album }
    var source: String { key }
    private enum CodingKeys: String, CodingKey { case kind, title, album, n, key = "id" }
}

enum Tab: Int, CaseIterable {
    case home, albums, artists, playlists, collections
    var name: String { ["Home", "Albums", "Artists", "Playlists", "Collections"][rawValue] }
    var icon: String { ["house.fill", "opticaldisc.fill", "music.microphone", "music.note.list", "square.stack.fill"][rawValue] }

    /// The ones along the bottom until you choose others. An iPhone has no room for a fifth beside search.
    #if os(macOS)
    static let usual = allCases
    #else
    static let usual: [Tab] = [.home, .albums, .playlists, .collections]
    #endif
    static func saved() -> [Tab] {
        guard let l = settings.stringArray(forKey: "tabs") else { return usual }
        return allCases.filter { $0 == .home || l.contains("\($0)") }
    }
}

enum Sort: String, CaseIterable {
    case artist = "Artist", title = "Title", year = "Year", added = "Newly added", played = "Last played"
}
