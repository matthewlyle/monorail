import Foundation

/// Turns the library into tiles.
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

    private func tile(_ a: Album, sub: String? = nil, mark: String = "") -> Entry {
        Entry(go: .record(Self.record(a)), title: a.title, sub: sub ?? a.artist, covers: [a], look: .cover, mark: mark)
    }

    /// Every record, or one artist's. On an artist's page the line under a record is its year.
    func albums(_ sort: Sort, by artist: String? = nil) -> [Entry] {
        let all = library.albums.filter { artist == nil || $0.artist == artist }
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

    /// Liked Songs, when there are any.
    var liked: Playlist? { library.playlists.first { $0.id == Liked.id } }

    mutating func like(_ track: String, at: Int?, _ p: Playlist?) {
        library.liked[track] = at
        library.playlists.removeAll { $0.id == Liked.id }
        if let p { library.playlists.insert(p, at: 0) }
    }

    /// The picture for something you searched for.
    func cover(_ h: Hit) -> Album? { h.kind == .playlist && h.source == Liked.id ? Liked.cover : byID[h.album] }

    /// Liked Songs comes first, whatever the order. `heard` has the ones played here, which the server doesn't know about.
    func playlists(_ sort: Sort = .played, heard: [String: Int] = [:]) -> [Entry] {
        func played(_ p: Playlist) -> Int { max(p.played ?? 0, heard[p.id] ?? 0) }
        let l = order(library.playlists, sort, title: \.title, added: \.added, played: played)
        return (l.filter { $0.0.id == Liked.id } + l.filter { $0.0.id != Liked.id }).map { p, mark in
            p.id == Liked.id ? Entry(go: .record(record(p)), title: p.title, sub: Self.count(p.count, "song"), covers: [Liked.cover], look: .cover, mark: mark) : Entry(go: .record(record(p)), title: p.title, sub: Self.count(p.count, "song"), covers: p.covers.compactMap { byID[$0] }, look: .mosaic, mark: mark)
        }.filter { !$0.covers.isEmpty }
    }

    /// A collection was last played when any of its albums was.
    func collections(_ sort: Sort = .artist) -> [Entry] {
        order(library.collections, sort, title: \.title, added: \.added, played: { $0.albums.compactMap { byID[$0]?.played }.max() ?? 0 }).map { c, mark in
            Entry(go: .collection(c), title: c.title, sub: Self.count(c.albums.count, "album"), covers: c.albums.prefix(3).compactMap { byID[$0] }, look: .stack, mark: mark)
        }
    }

    /// Puts playlists or collections in order, each with what's shown large while scrolling quickly.
    private func order<T>(_ l: [T], _ sort: Sort, title: (T) -> String, added: (T) -> Int, played: (T) -> Int) -> [(T, String)] {
        let named = l.sorted { title($0).localizedStandardCompare(title($1)) == .orderedAscending }
        guard sort == .added || sort == .played else { return named.map { ($0, title($0).first.map { $0.isLetter ? $0.uppercased() : "#" } ?? "#") } }
        let at = named.map { sort == .added ? added($0) : played($0) }
        return named.indices.sorted { at[$0] == at[$1] ? $0 < $1 : at[$0] > at[$1] }.map { (named[$0], at[$0] == 0 ? sort == .played ? "Not played" : "No date" : Self.month(at[$0])) }
    }

    private static func month(_ t: Int) -> String { Date(timeIntervalSince1970: Double(t)).formatted(.dateTime.month(.wide).year()) }

    /// Everyone with an album. By name, they're in the order the server sorts them.
    func artists(_ sort: Sort) -> [Entry] {
        let photos = Dictionary(library.artists.map { ($0.name, $0.photo) }, uniquingKeysWith: { a, _ in a })
        var names: [String] = [], by: [String: [Album]] = [:]
        for a in library.albums {
            if by[a.artist] == nil { names.append(a.artist) }
            by[a.artist, default: []].append(a)
        }
        func last(_ n: String) -> Int { by[n]!.map { sort == .added ? $0.added : $0.played ?? 0 }.max() ?? 0 }
        if sort != .artist {
            let at = Dictionary(uniqueKeysWithValues: names.map { ($0, last($0)) })
            names = names.enumerated().sorted { a, b in at[a.element]! == at[b.element]! ? a.offset < b.offset : at[a.element]! > at[b.element]! }.map(\.element)
        }
        return names.map { n in
            let l = by[n]!, newest = l.max { ($0.year ?? 0) < ($1.year ?? 0) }!, t = last(n)
            let mark = sort == .artist ? l[0].letter : t == 0 ? "Not played" : Self.month(t)
            return Entry(go: .artist(n), title: n, sub: Self.count(l.count, "album"), covers: [newest], look: .face, mark: mark, photo: photos[n] ?? nil)
        }
    }

    func inside(_ c: Collection) -> [Entry] { c.albums.compactMap { byID[$0] }.map { tile($0) } }

    func by(_ artist: String) -> [Entry] {
        albums(.year, by: artist)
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
