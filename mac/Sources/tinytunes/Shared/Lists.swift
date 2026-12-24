import Foundation

struct Lists {
    private(set) var library: Library
    let byID: [String: Album]

    init(_ l: Library) {
        library = l
        byID = Dictionary(l.albums.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static func count(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }

    static func record(_ a: Album, start: Int = 0, from: Double = 0) -> Record {
        Record(kind: .album, id: a.id, title: a.title, line: a.artist, artist: a.artist, albums: [a.id], start: start, from: from)
    }

    func tile(_ a: Album, sub: String? = nil, mark: String = "") -> Entry {
        Entry(go: .record(Self.record(a)), title: a.title, sub: sub ?? a.artist, covers: [a], look: .cover, mark: mark)
    }
    func tile(_ p: Playlist, mark: String = "") -> Entry? {
        let covers = p.id == Liked.id ? [Liked.cover] : p.covers.compactMap { byID[$0] }
        return covers.isEmpty ? nil : Entry(go: .record(record(p)), title: p.title, sub: Self.count(p.count, "song"), covers: covers, look: p.id == Liked.id ? .cover : .mosaic, mark: mark)
    }
    func tile(_ c: Collection, mark: String = "") -> Entry {
        Entry(go: .collection(c), title: c.title, sub: Self.count(c.albums.count, "album"), covers: c.albums.prefix(3).compactMap { byID[$0] }, look: .stack, mark: mark)
    }
    func tile(_ artist: String, _ l: [Album], photo: String?, mark: String = "") -> Entry? {
        l.max { ($0.year ?? 0) < ($1.year ?? 0) }.map { Entry(go: .artist(artist), title: artist, sub: Self.count(l.count, "album"), covers: [$0], look: .face, mark: mark, photo: photo) }
    }
    func albums(by artist: String) -> [Album] { library.albums.filter { $0.artist == artist } }
    func face(_ artist: String) -> Entry? { tile(artist, albums(by: artist), photo: library.artists.first { $0.name == artist }?.photo) }

    func record(_ p: Playlist) -> Record { Record(kind: .playlist, id: p.id, title: p.title, line: Self.count(p.count, "song"), artist: nil, albums: p.covers) }

    var liked: Playlist? { library.playlists.first { $0.id == Liked.id } }

    mutating func like(_ track: String, at: Int?, _ p: Playlist?) {
        library.liked[track] = at
        library.playlists.removeAll { $0.id == Liked.id }
        if let p { library.playlists.insert(p, at: 0) }
    }

    mutating func change(_ id: String, to p: Playlist?) {
        let at = library.playlists.firstIndex { $0.id == id }
        if let at { library.playlists.remove(at: at) }
        if let p { library.playlists.insert(p, at: at ?? library.playlists.count) }
    }

    func cover(_ h: Hit) -> Album? { h.kind == .playlist && h.source == Liked.id ? Liked.cover : byID[h.album] }

    func home(_ h: HomeList) -> (again: [Entry], new: [Entry]) {
        let again = h.again.enumerated().compactMap { i, x -> Entry? in
            guard let a = byID[x.album] else { return nil }
            return Entry(go: .record(Self.record(a, start: x.track ?? 0, from: x.from)), title: a.title, sub: a.artist, covers: [a], look: i == 0 ? .hero : .cover, paused: x.title)
        }
        let new = h.new.compactMap { x -> Entry? in
            let l = x.albums.compactMap { byID[$0] }
            guard let first = l.first else { return nil }
            guard let artist = x.artist else { return tile(first) }
            return Entry(go: .artist(artist), title: artist, sub: Self.count(l.count, "album"), covers: Array(l.prefix(3)), look: .stack)
        }
        return (again, new)
    }
}

enum PageList {
    case albums, artists, playlists, collections, inside(Collection), by(String)

    fileprivate var asked: (of: String, id: String) {
        switch self {
        case .albums: ("albums", "")
        case .artists: ("artists", "")
        case .playlists: ("playlists", "")
        case .collections: ("collections", "")
        case .inside(let c): ("collection", c.id)
        case .by(let a): ("by", a)
        }
    }
}

private struct Listed<Mark: Decodable>: Decodable {
    let ids: [String], marks: [Mark], whole: Int
    var genres: [Choice<String>]?, decades: [Choice<Int>]?, unplayed: Int?, lossless: Int?, downloaded: Int?

    struct Choice<Name: Decodable>: Decodable {
        let name: Name, count: Int, total: Int
        init(from d: any Decoder) throws {
            var l = try d.unkeyedContainer()
            (name, count, total) = (try l.decode(Name.self), try l.decode(Int.self), try l.decode(Int.self))
        }
    }
}

/// Between two things on one line, like an artist and a year.
nonisolated let dot = "  ·  "

extension Music {
    func entries(_ of: PageList, _ sort: Sort, _ filter: Filter? = nil) -> [Entry] {
        switch sort {
        case .artist, .title: return ask(of, sort, filter) { (m: String) in m }
        case .year: return ask(of, sort, filter) { (m: Int?) in m.map(String.init) ?? "No year" }
        case .added, .played:
            // They come newest first, so most share their month with the one before. Naming one is slow.
            var last: (span: DateInterval, name: String)?
            return ask(of, sort, filter) { (m: Int?) in
                guard let d = m.map({ Date(timeIntervalSince1970: Double($0)) }) else { return sort == .played ? "Not played" : "No date" }
                if let last, last.span.start <= d, d < last.span.end { return last.name }
                let name = d.formatted(.dateTime.month(.wide).year())
                last = Calendar.current.dateInterval(of: .month, for: d).map { ($0, name) }
                return name
            }
        }
    }

    private func ask<M: Decodable>(_ of: PageList, _ sort: Sort, _ filter: Filter?, _ mark: (M) -> String) -> [Entry] {
        var q: [String: Any] = ["of": of.asked.of, "id": of.asked.id, "sort": "\(sort)", "have": Array(downloaded)]
        if let filter { q["filter"] = filter.asked }
        if let playable { q["only"] = playable.albums }
        if case .playlists = of { q["heard"] = heardPlaylists }
        guard let l: Listed<M> = try? engine.now("list", q) else { return [] }
        filter?.take(left: l.ids.count, total: l.whole, genres: l.genres?.map { .init(id: $0.name, decade: 0, total: $0.total, count: $0.count) } ?? [],
                     decades: l.decades?.map { .init(id: Filter.name($0.name), decade: $0.name, total: $0.total, count: $0.count) } ?? [], unplayed: l.unplayed ?? 0, lossless: l.lossless ?? 0, downloaded: l.downloaded ?? 0)
        func fill(_ f: (String, String) -> Entry?) -> [Entry] { zip(l.ids, l.marks).compactMap { f($0, mark($1)) } }
        let lib = lists.library
        switch of {
        case .albums: return fill { id, m in lists.byID[id].map { a in lists.tile(a, sub: sort == .year ? a.year.map { a.artist + dot + String($0) } : nil, mark: m) } }
        case .by: return fill { id, m in lists.byID[id].map { lists.tile($0, sub: $0.year.map(String.init) ?? "", mark: m) } }
        case .inside: return fill { id, _ in lists.byID[id].map { lists.tile($0) } }
        case .artists:
            let by = Dictionary(grouping: lib.albums, by: \.artist), photos = Dictionary(lib.artists.map { ($0.name, $0.photo) }, uniquingKeysWith: { a, _ in a })
            return fill { n, m in lists.tile(n, by[n] ?? [], photo: photos[n] ?? nil, mark: m) }
        case .playlists:
            let by = Dictionary(lib.playlists.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return fill { id, m in by[id].flatMap { lists.tile($0, mark: m) } }
        case .collections:
            let by = Dictionary(lib.collections.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return fill { id, m in by[id].map { lists.tile($0, mark: m) } }
        }
    }
}
