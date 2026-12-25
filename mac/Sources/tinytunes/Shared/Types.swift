import Foundation

enum Go: Hashable {
    case record(Record)
    case collection(Collection)
    case artist(String)
    /// Making a playlist.
    case new
}

struct Record: Hashable {
    enum Kind: String { case album, playlist }
    let kind: Kind, id: String, title: String, line: String, artist: String?, albums: [String]
    var start = 0
    /// The second to start that song at.
    var from = 0.0

    var source: [String: String] { ["kind": kind.rawValue, "id": id] }

    static func == (a: Record, b: Record) -> Bool { a.kind == b.kind && a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id); h.combine(kind) }
}

struct Entry {
    enum Look { case cover, mosaic, stack, hero, face, blank }
    let go: Go, title: String, sub: String, covers: [Album], look: Look
    /// Shown large while scrolling quickly.
    var mark = ""
    var paused: String?
    var note: String { paused.map { Say.pausedAt($0) } ?? "" }
    var from: Double { if case .record(let r) = go { r.from } else { 0 } }
    var photo: String? = nil
    /// The first of what you can pick up again is shown large.
    var hero: Entry { Entry(go: go, title: title, sub: sub, covers: covers, look: .hero, mark: mark, paused: paused, photo: photo) }

    static let new = Entry(go: .new, title: Say.newPlaylist, sub: Say.pickSongs, covers: [], look: .blank)
}

/// One song on its way to playing, playing, or played. `record` is what it was started from: a record or a playlist.
struct Queued: Equatable {
    let id: Int, record: Record, track: Track
    let index: Int
    let album: Album
    /// You added it, so playing something else keeps it.
    var mine = false
    /// It came from a radio, so its album doesn't surround it.
    var stray = false
    var artist: String { track.artist ?? album.artist }
}

/// Something to add to the queue: all of a record or playlist, or the one song at `at`.
struct Portion {
    let record: Record
    var at: Int?
}

/// How the engine's queue is after something was done to it. A song is described once, and is a number after that.
nonisolated struct Desk: Decodable, Sendable {
    struct Item: Decodable, Sendable { let id: Int, from: Source, track: Track, index: Int, mine: Bool, stray: Bool }
    struct Source: Codable, Sendable { let kind: String, id: String }
    /// What to play now. `same` is false when the song asked for can't play and a later one does.
    struct Start: Decodable, Sendable { let forward: Bool, same: Bool }
    let version: Int, played: [Int], now: Int?, queue: [Int], after: [Int], items: [Item], radio: Radio?, goes_on: Bool
    let look: Bool?, play: Start?, arriving: [Int]?, turning: Bool?
}

nonisolated struct Radio: Codable, Equatable, Sendable {
    let name: String, artist: String
    /// The song it's from. Without one it's the artist's.
    var track: String?
}

nonisolated struct Hit: Decodable, Sendable, Identifiable {
    enum Kind: String, Decodable, Sendable {
        case artist, record, song, playlist, collection
        var name: String { 
            switch self {
            case .artist: Say.artist
            case .record: Say.album
            case .song: Say.song
            case .playlist: Say.playlist
            case .collection: Say.collection
            }
        }
    }
    let kind: Kind, title: String, album: String, n: Int
    private let key: String
    var id: String { kind.rawValue + key + album }
    var source: String { key }
    private enum CodingKeys: String, CodingKey { case kind, title, album, n, key = "id" }
}

enum Tab: Int, CaseIterable {
    case home, albums, artists, playlists, collections
    var name: String { [Say.home, Say.albumsTab, Say.artistsTab, Say.playlistsTab, Say.collectionsTab][rawValue] }
    var icon: String { ["house.fill", "opticaldisc.fill", "music.microphone", "music.note.list", "square.stack.fill"][rawValue] }

    var listing: PageList? {
        switch self {
        case .home: nil
        case .albums: .albums
        case .artists: .artists
        case .playlists: .playlists
        case .collections: .collections
        }
    }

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
    case artist = "Artist", title = "Title", year = "Year", added = "Newly added", played = "Last played" // Saved in the settings, so these never change.
    var name: String {
        switch self {
        case .artist: Say.artist
        case .title: Say.title
        case .year: Say.year
        case .added: Say.newlyAdded
        case .played: Say.lastPlayed
        }
    }
}
