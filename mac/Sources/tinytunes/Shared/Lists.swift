import Foundation

/// Turns the library into tiles.
struct Lists {
    let library: Library
    let byID: [String: Album]

    init(_ l: Library) {
        library = l
        byID = Dictionary(l.albums.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static func count(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }

    static func record(_ a: Album, start: Int = 0, from: Double = 0) -> Record {
        Record(kind: .album, id: a.id, title: a.title, line: a.artist, artist: a.artist, albums: [a.id], start: start, from: from)
    }

    private func tile(_ a: Album, sub: String? = nil, mark: String = "") -> Entry {
        Entry(go: .record(Self.record(a)), title: a.title, sub: sub ?? a.artist, covers: [a], look: .cover, mark: mark)
    }

    /// Every record, or one artist's. On an artist's page the line under a record is its year.
    func albums(_ sort: Sort, hidesSingles: Bool, by artist: String? = nil) -> [Entry] {
        let all = library.albums.filter { (artist == nil || $0.artist == artist) && (!hidesSingles || $0.tracks > 3) }
        func tile(_ a: Album, sub: String? = nil, mark: String) -> Entry {
            self.tile(a, sub: artist == nil ? sub : a.year.map(String.init) ?? "", mark: mark)
        }
        // The library comes sorted by artist, which also settles every tie.
        func ordered(_ before: (Album, Album) -> Bool?) -> [Album] {
            all.enumerated().sorted { a, b in before(a.element, b.element) ?? (a.offset < b.offset) }.map(\.element)
        }
        func down(_ v: @escaping (Album) -> Int) -> [Album] { ordered { v($0) == v($1) ? nil : v($0) > v($1) } }
        var months: [DateComponents: String] = [:]
        func month(_ t: Int?) -> String {
            guard let t else { return "Not played" }
            let d = Date(timeIntervalSince1970: Double(t)), k = Calendar.current.dateComponents([.year, .month], from: d)
            if let m = months[k] { return m }
            let m = d.formatted(.dateTime.month(.wide).year())
            months[k] = m
            return m
        }
        switch sort {
        case .artist: return all.map { tile($0, mark: $0.letter) }
        case .title:
            return ordered { a, b in
                let o = a.title.localizedStandardCompare(b.title)
                return o == .orderedSame ? nil : o == .orderedAscending
            }.map { a in tile(a, mark: a.title.first.map { $0.isLetter ? $0.uppercased() : "#" } ?? "#") }
        case .year: return down { $0.year ?? 0 }.map { a in tile(a, sub: a.year.map { "\(a.artist), \($0)" }, mark: a.year.map(String.init) ?? "No year") }
        case .added: return down(\.added).map { tile($0, mark: month($0.added)) }
        case .played: return down { $0.played ?? 0 }.map { tile($0, mark: month($0.played)) }
        }
    }

    func record(_ p: Playlist) -> Record { Record(kind: .playlist, id: p.id, title: p.title, line: Self.count(p.count, "song"), artist: nil, albums: p.covers) }

    func playlists() -> [Entry] {
        library.playlists.map { p in
            let n = Self.count(p.count, "song")
            return Entry(go: .record(record(p)), title: p.title, sub: n, covers: p.covers.compactMap { byID[$0] }, look: .mosaic)
        }.filter { !$0.covers.isEmpty }
    }

    func collections() -> [Entry] {
        library.collections.map { c in
            Entry(go: .collection(c), title: c.title, sub: Self.count(c.albums.count, "album"), covers: c.albums.prefix(3).compactMap { byID[$0] }, look: .stack)
        }
    }

    func inside(_ c: Collection) -> [Entry] { c.albums.compactMap { byID[$0] }.map { tile($0) } }

    func by(_ artist: String) -> [Entry] {
        albums(.year, hidesSingles: false, by: artist)
    }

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
