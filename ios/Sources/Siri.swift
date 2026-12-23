import AppIntents
import Intents
import MediaIntents

// MARK: What you can ask for

@AppEntity(schema: .audio.artist)
struct SaidArtist {
    static let defaultQuery = FindArtist()
    let id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { .init(title: "\(name)") }

    init(_ n: String) { id = n; name = n }

    struct FindArtist: EntityStringQuery {
        @MainActor func entities(for ids: [String]) -> [SaidArtist] { ids.filter { a in model.lists.library.albums.contains { $0.artist == a } }.map(SaidArtist.init) }
        @MainActor func entities(matching s: String) -> [SaidArtist] { Siri.hits(s).filter { $0.kind == .artist }.map { SaidArtist($0.title) } }
    }
}

@AppEntity(schema: .audio.album)
struct SaidAlbum {
    static let defaultQuery = FindAlbum()
    let id: String
    var title: String
    var artistName: String
    var artists: [SaidArtist]
    var universalProductCode: String?
    var displayRepresentation: DisplayRepresentation { .init(title: "\(title)", subtitle: "\(artistName)") }

    init(_ a: Album) {
        id = a.id
        title = a.title
        artistName = a.artist
        artists = [SaidArtist(a.artist)]
    }

    struct FindAlbum: EntityStringQuery {
        @MainActor func entities(for ids: [String]) -> [SaidAlbum] { ids.compactMap { model.lists.byID[$0].map(SaidAlbum.init) } }
        @MainActor func entities(matching s: String) -> [SaidAlbum] { Siri.hits(s).filter { $0.kind == .record }.compactMap { model.lists.byID[$0.album].map(SaidAlbum.init) } }
    }
}

@AppEntity(schema: .audio.playlist)
struct SaidPlaylist {
    static let defaultQuery = FindPlaylist()
    let id: String
    var title: String
    var owner: Owner?
    var createdByMe: Bool?
    var curatedForMe: Bool?
    var displayRepresentation: DisplayRepresentation { .init(title: "\(title)") }

    init(_ p: Playlist) { id = p.id; title = p.title }

    @UnionValue enum Owner { case person(IntentPerson), name(String) }

    struct FindPlaylist: EntityStringQuery {
        @MainActor private var all: [Playlist] { model.lists.library.playlists }
        @MainActor func entities(for ids: [String]) -> [SaidPlaylist] { ids.compactMap { id in all.first { $0.id == id }.map(SaidPlaylist.init) } }
        @MainActor func entities(matching s: String) -> [SaidPlaylist] { let l = Siri.hits(s).filter { $0.kind == .playlist }.map(\.source); return entities(for: l) }
    }
}

@AppEntity(schema: .audio.song)
struct SaidSong {
    static let defaultQuery = FindSong()
    /// The album's number, then the song's.
    let id: String
    var title: String
    var artistName: String
    var composerName: String?
    var albumTitle: String?
    var artists: [SaidArtist]
    var album: SaidAlbum?
    var composers: [SaidArtist]
    var internationalStandardRecordingCode: String?
    var displayRepresentation: DisplayRepresentation { .init(title: "\(title)", subtitle: "\(artistName)") }

    init(_ t: Track, _ a: Album) {
        id = "\(a.id)/\(t.id)"
        title = t.title
        artistName = t.artist ?? a.artist
        albumTitle = a.title
        artists = [SaidArtist(a.artist)]
        album = SaidAlbum(a)
        composers = []
    }

    struct FindSong: EntityStringQuery {
        @MainActor func entities(matching s: String) -> [SaidSong] { Siri.hits(s).filter { $0.kind == .song }.compactMap(Siri.song) }
        @MainActor func entities(for ids: [String]) -> [SaidSong] { ids.compactMap { id in Siri.track(id).flatMap { t in model.lists.byID[t.album].map { SaidSong(t, $0) } } } }
    }
}

@AppEntity(schema: .audio.algorithmicRadioStation)
struct SaidRadio {
    static let defaultQuery = FindRadio()
    /// An artist's name after "artist/", or a song's number after "song/".
    let id: String
    var title: String
    var curatedForMe: Bool?
    var displayRepresentation: DisplayRepresentation { .init(title: "\(title)") }

    init(artist a: String) { id = "artist/" + a; title = a + " radio" }
    init(_ s: SaidSong) { id = "song/" + s.id; title = s.title + " radio" }

    var artist: String? { id.hasPrefix("artist/") ? String(id.dropFirst(7)) : nil }
    var song: String { String(id.dropFirst(5)) }

    struct FindRadio: EntityStringQuery {
        @MainActor func entities(matching s: String) -> [SaidRadio] { SaidArtist.FindArtist().entities(matching: s).map { SaidRadio(artist: $0.id) } }
        @MainActor func entities(for ids: [String]) -> [SaidRadio] {
            ids.compactMap { id in
                if id.hasPrefix("artist/") { return SaidRadio(artist: String(id.dropFirst(7))) }
                return SaidSong.FindSong().entities(for: [String(id.dropFirst(5))]).first.map(SaidRadio.init)
            }
        }
    }
}

@UnionValue enum Said {
    case song(SaidSong), album(SaidAlbum), artist(SaidArtist), playlist(SaidPlaylist), algorithmicRadioStation(SaidRadio)
}

// MARK: Asking

/// Siri hands over the words, and the app's own search says what they mean.
struct Listen: IntentValueQuery {
    @MainActor func values(for input: AudioSearch) async throws -> [Said] {
        switch input.criteria {
        case .searchQuery(let s): Siri.find(s).map { [$0] } ?? []
        case .unspecified: Siri.last.map { [$0] } ?? []
        case .url: []
        @unknown default: []
        }
    }
}

@AppEnum(schema: .audio.playbackAttributes)
nonisolated enum PlayHow: String {
    case shuffle, `repeat`
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.shuffle: "Shuffle", .repeat: "Repeat"]
}

@AppEnum(schema: .audio.queueInsertionLocation)
nonisolated enum PlayWhere: String {
    case next, tail
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.next: "Play Next", .tail: "Add to Queue"]
}

@AppEntity(schema: .audio.warmupAudioQueueResult)
struct Warm: TransientAppEntity {
    init() {}
    var displayRepresentation: DisplayRepresentation { "Ready" }
}

@AppIntent(schema: .audio.playAudio)
struct PlaySaid: AudioPlaybackIntent {
    static let isAssistantOnly = true
    var audioEntity: Said
    var playbackAttributes: Set<PlayHow>
    var warmupAudioQueueResult: Warm?
    var queueLocation: PlayWhere?

    @MainActor func perform() async throws -> some IntentResult {
        try Siri.play(audioEntity, queueLocation)
        return .result()
    }
}

struct PlayOn: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play"
    static let description = IntentDescription("Carries on with what you last played.")
    @MainActor func perform() async throws -> some IntentResult {
        guard let l = Siri.last else { throw model.stage == .signedOut ? Siri.Trouble.signedOut : .nothing }
        try Siri.play(l)
        return .result()
    }
}

/// The only fixed phrase. Anything with a name in it comes as a request, and the app's own search finds it.
struct Phrases: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayOn(), phrases: ["Play \(.applicationName)", "Play music in \(.applicationName)", "Resume \(.applicationName)"], shortTitle: "Play", systemImageName: "play.fill")
    }
}

// MARK: Any name at all

/// The request Siri has for every music app, with the words in it.
final class Request: NSObject, INPlayMediaIntentHandling {
    /// Siri may only hand these over once you've said yes.
    static func ask() {
        guard model.stage == .ready, INPreferences.siriAuthorizationStatus() == .notDetermined else { return }
        INPreferences.requestSiriAuthorization { @Sendable _ in }
    }

    nonisolated func resolveMediaItems(for i: INPlayMediaIntent) async -> [INPlayMediaMediaItemResolutionResult] {
        let words = Self.words(i.mediaSearch)
        let (out, found): (Bool, (key: String, title: String, artist: String?)?) = await MainActor.run {
            guard model.stage != .signedOut else { return (true, nil) }
            guard let s = words.isEmpty ? Siri.last : Siri.find(words) else { return (false, nil) }
            return (false, (s.key, s.names.0, s.names.1))
        }
        guard let found else { return [out ? .unsupported(forReason: .loginRequired) : .unsupported()] }
        return [.success(with: INMediaItem(identifier: found.key, title: found.title, type: .music, artwork: nil, artist: found.artist))]
    }

    nonisolated func handle(intent i: INPlayMediaIntent) async -> INPlayMediaIntentResponse {
        let key = i.mediaItems?.first?.identifier, words = Self.words(i.mediaSearch)
        let place: PlayWhere? = switch i.playbackQueueLocation { case .next: .next; case .later: .tail; default: nil }
        let code: INPlayMediaIntentResponseCode = await MainActor.run {
            guard let s = key.flatMap(Said.init(key:)) ?? (words.isEmpty ? Siri.last : Siri.find(words)) else { return .failureUnknownMediaType }
            do { try Siri.play(s, place); return .success } catch { return .failure }
        }
        return INPlayMediaIntentResponse(code: code, userActivity: nil)
    }

    /// Siri takes a request apart. This puts it back into words the search knows.
    nonisolated static func words(_ s: INMediaSearch?) -> String {
        guard let s else { return "" }
        let by = s.artistName.map { " by " + $0 } ?? "", name = s.mediaName ?? s.albumName
        guard let name, !name.isEmpty else { return s.artistName.map { $0 + (stations.contains(s.mediaType) ? " radio" : "") } ?? "" }
        switch s.mediaType {
        case _ where stations.contains(s.mediaType): return name.lowercased().hasSuffix(" radio") ? name : name + " radio"
        case .album: return "album " + name + by
        case .song: return "song " + name + by
        case .playlist: return "playlist " + name
        default: return name + by
        }
    }
    private nonisolated static let stations: Set<INMediaItemType> = [.musicStation, .radioStation, .station, .algorithmicRadioStation]
}

private extension Said {
    var names: (String, String?) {
        switch self {
        case .song(let s): (s.title, s.artistName)
        case .album(let a): (a.title, a.artistName)
        case .artist(let a): (a.name, nil)
        case .playlist(let p): (p.title, nil)
        case .algorithmicRadioStation(let r): (r.title, nil)
        }
    }
    var key: String {
        switch self {
        case .song(let s): "song|" + s.id
        case .album(let a): "album|" + a.id
        case .artist(let a): "artist|" + a.id
        case .playlist(let p): "playlist|" + p.id
        case .algorithmicRadioStation(let r): "radio|" + r.id
        }
    }
    init?(key: String) {
        let p = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard p.count == 2 else { return nil }
        let s: Said? = switch p[0] {
        case "song": SaidSong.FindSong().entities(for: [p[1]]).first.map { .song($0) }
        case "album": SaidAlbum.FindAlbum().entities(for: [p[1]]).first.map { .album($0) }
        case "artist": SaidArtist.FindArtist().entities(for: [p[1]]).first.map { .artist($0) }
        case "playlist": SaidPlaylist.FindPlaylist().entities(for: [p[1]]).first.map { .playlist($0) }
        case "radio": SaidRadio.FindRadio().entities(for: [p[1]]).first.map { .algorithmicRadioStation($0) }
        default: nil
        }
        guard let s else { return nil }
        self = s
    }
}

// MARK: Answering

enum Siri {
    nonisolated enum Trouble: Error, CustomLocalizedStringResourceConvertible {
        case signedOut, nothing, missing, away
        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .signedOut: "Open tinytunes and sign in first."
            case .nothing: "You haven't played anything yet."
            case .missing: "That isn't in your library."
            case .away: "That isn't downloaded, and there's no connection."
            }
        }
    }

    static func hits(_ s: String) -> [Hit] {
        ((try? model.engine.now("search", ["text": s, "limit": 30])) ?? []).filter { model.lists.byID[$0.album] != nil }
    }

    static func track(_ id: String) -> Track? {
        let p = id.split(separator: "/").map(String.init)
        guard p.count == 2, let a = model.lists.byID[p[0]] else { return nil }
        return model.songs(Lists.record(a)).first { $0.id == p[1] }
    }

    static func song(_ h: Hit) -> SaidSong? {
        guard let a = model.lists.byID[h.album], let t = model.songs(Lists.record(a))[safe: h.n] else { return nil }
        return SaidSong(t, a)
    }

    private static func said(_ h: Hit) -> Said? {
        switch h.kind {
        case .artist: .artist(SaidArtist(h.title))
        case .record: model.lists.byID[h.album].map { .album(SaidAlbum($0)) }
        case .playlist: SaidPlaylist.FindPlaylist().entities(for: [h.source]).first.map { .playlist($0) }
        case .song: song(h).map { .song($0) }
        case .collection: nil
        }
    }

    /// "The album Hard Life by The Tubs", "Mogwai radio" or only a name.
    static func find(_ words: String) -> Said? {
        let s = words.trimmingCharacters(in: .whitespacesAndNewlines)
        func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        let first = hits(s)
        if let h = first.first(where: { same($0.title, s) }), let r = said(h) { return r }
        var t = s, kind: Hit.Kind?
        func cut(_ l: [(String, Hit.Kind?)], end: Bool = false) -> Bool {
            for (w, k) in l {
                guard let r = t.range(of: w, options: end ? [.caseInsensitive, .anchored, .backwards] : [.caseInsensitive, .anchored]), r != t.startIndex..<t.endIndex else { continue }
                t.removeSubrange(r)
                kind = k ?? kind
                return true
            }
            return false
        }
        let radio = cut([(" radio", nil), (" station", nil)], end: true)
        _ = cut([("some ", nil), ("my ", nil)])
        _ = cut([("the album ", .record), ("album ", .record), ("the playlist ", .playlist), ("playlist ", .playlist), ("the song ", .song), ("song ", .song), ("songs by ", .artist), ("music by ", .artist), ("something by ", .artist), ("the artist ", .artist)])
        _ = cut([(" playlist", .playlist), (" album", .record)], end: true)
        let l = hits(t) + hits(t.replacing(" by ", with: " "))
        let h = l.first { $0.kind == kind } ?? l.first { !radio || $0.kind == .artist || $0.kind == .song } ?? first.first
        guard let h, let r = said(h) else { return nil }
        guard radio else { return r }
        return switch r {
        case .artist(let a): .algorithmicRadioStation(SaidRadio(artist: a.id))
        case .song(let s): .algorithmicRadioStation(SaidRadio(s))
        default: r
        }
    }

    /// What's playing, or what's first on Home.
    static var last: Said? {
        if let q = model.player.song {
            return model.radio == nil ? said(q.record) : .song(SaidSong(q.track, q.album))
        }
        return again.flatMap(said)
    }

    private static func said(_ r: Record) -> Said? {
        r.kind == .playlist ? SaidPlaylist.FindPlaylist().entities(for: [r.id]).first.map { .playlist($0) } : model.lists.byID[r.id].map { .album(SaidAlbum($0)) }
    }

    /// The first album on Home, with the song it was left at.
    private static var again: Record? {
        guard let h: HomeList = try? model.engine.now("home"), case .record(let r)? = model.here(model.lists.home(h).again).first?.go else { return nil }
        return r
    }

    static func play(_ s: Said, _ place: PlayWhere? = nil) throws {
        guard model.stage != .signedOut else { throw Trouble.signedOut }
        model.settle()
        if let place { return try queue(s, next: place == .next) }
        if isOn(s) {
            if !model.player.playing { model.toggle() }
            return
        }
        switch s {
        case .album(let a):
            guard let b = model.lists.byID[a.id] else { throw Trouble.missing }
            let r = Lists.record(b)
            try start(.record(model.player.song == nil && again == r ? again! : r))
        case .playlist(let p):
            guard let q = model.lists.library.playlists.first(where: { $0.id == p.id }) else { throw Trouble.missing }
            try start(.record(model.lists.record(q)))
        case .artist(let a): try start(.artist(a.id))
        case .song(let g):
            guard let t = track(g.id) else { throw Trouble.missing }
            guard model.canPlay(t) else { throw Trouble.away }
            model.play(t)
        case .algorithmicRadioStation(let r):
            if let a = r.artist {
                guard model.can(.artist(a)) || !model.downloads.ready(radio: a).isEmpty else { throw Trouble.away }
                model.startRadio(a)
            } else {
                guard let t = track(r.song) else { throw Trouble.missing }
                guard model.canPlay(t) else { throw Trouble.away }
                model.startRadio(t)
            }
        }
    }

    private static func start(_ g: Go) throws {
        guard !model.records(g).isEmpty else { throw Trouble.missing }
        guard model.can(g) else { throw Trouble.away }
        model.start(g)
    }

    /// Asking for what's already on carries on with it instead of starting over.
    private static func isOn(_ s: Said) -> Bool {
        guard let q = model.player.song else { return false }
        return switch s {
        case .album(let a): model.radio == nil && q.record.kind == .album && q.record.id == a.id
        case .playlist(let p): model.radio == nil && q.record.kind == .playlist && q.record.id == p.id
        case .song(let g): "\(q.album.id)/\(q.track.id)" == g.id
        case .algorithmicRadioStation(let r): r.artist != nil && model.radio?.track == nil && model.radio?.artist == r.artist
        case .artist: false
        }
    }

    private static func queue(_ s: Said, next: Bool) throws {
        let l: [Queued] = switch s {
        case .album(let a): model.lists.byID[a.id].map { model.waiting(Lists.record($0)) } ?? []
        case .playlist(let p): model.lists.library.playlists.first { $0.id == p.id }.map { model.waiting(model.lists.record($0)) } ?? []
        case .artist(let a): model.records(.artist(a.id)).flatMap(model.waiting)
        case .song(let g): track(g.id).map(model.waiting) ?? []
        case .algorithmicRadioStation: []
        }
        guard !l.isEmpty else { throw Trouble.missing }
        let can = l.filter { model.canPlay($0.track) }
        guard !can.isEmpty else { throw Trouble.away }
        model.add(can, next: next, from: nil)
    }

    /// What Siri would do with these words, then what's playing. A second line says where in the queue it goes.
    static func check(_ s: String) async {
        let p = s.components(separatedBy: "\n"), words = p[0]
        var out = "nothing"
        // "ask|station|Mogwai|" is Siri's older request, taken apart: the kind, the name and the artist.
        if words.hasPrefix("ask|") {
            let q = words.split(separator: "|", omittingEmptySubsequences: false).map(String.init), kinds: [String: INMediaItemType] = ["station": .musicStation, "album": .album, "song": .song, "playlist": .playlist, "artist": .artist, "music": .music]
            let m = INMediaSearch(mediaType: kinds[q[1]] ?? .unknown, sortOrder: .unknown, mediaName: q[2].isEmpty ? nil : q[2], artistName: q[3].isEmpty ? nil : q[3], albumName: nil, genreNames: nil, moodNames: nil, releaseDate: nil, reference: .unknown, mediaIdentifier: nil)
            let i = INPlayMediaIntent(mediaItems: nil, mediaContainer: nil, playShuffled: nil, playbackRepeatMode: .none, resumePlayback: nil, playbackQueueLocation: p.count > 1 ? .next : .now, playbackSpeed: nil, mediaSearch: m)
            let found = await Request().resolveMediaItems(for: i).count, done = await Request().handle(intent: i)
            out = "older(tinytunes.\(found) \(done.code.rawValue))"
        } else if let x = try? await Listen().values(for: AudioSearch(criteria: words.isEmpty ? .unspecified : .searchQuery(words))).first {
            do { try play(x, p.count > 1 ? PlayWhere(rawValue: p[1]) : nil); out = "\(x)" } catch { out = "\(error)" }
        }
        let now = model.player.song.map { "\($0.track.title) | \($0.record.title) | \($0.artist)" } ?? "silence"
        try? "\(s)\t\(out.prefix(160))\tplaying: \(now), radio: \(model.radio?.name ?? "none"), next: \(model.queue.count)".write(to: URL.temporaryDirectory.appending(path: "answer"), atomically: true, encoding: .utf8)
    }
}
