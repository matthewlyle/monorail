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
    enum Look { case cover, mosaic, stack, hero }
    let go: Go, title: String, sub: String, covers: [Album], look: Look
    /// Shown large while scrolling quickly.
    var mark = ""
    /// The song it was left at.
    var paused: String?
    var note: String { paused.map { "Paused at \($0)" } ?? "" }
    var from: Double { if case .record(let r) = go { r.from } else { 0 } }
}

/// One song on its way to playing, playing, or played. `record` is what it was started from: a record or a playlist.
struct Queued: Equatable {
    let id: Int, record: Record, track: Track
    /// Its place in the record or playlist.
    let index: Int
    let album: Album
    /// You added it, so playing something else keeps it.
    var mine = false
    var artist: String { track.artist ?? album.artist }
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
    case home, albums, playlists, collections
    var name: String { ["Home", "Albums", "Playlists", "Collections"][rawValue] }
    var icon: String { ["house.fill", "opticaldisc.fill", "music.note.list", "square.stack.fill"][rawValue] }
}

enum Sort: String, CaseIterable {
    case artist = "Artist", title = "Title", year = "Year", added = "Newly added", played = "Last played"
}
