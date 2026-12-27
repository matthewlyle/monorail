import Network
import Observation
import os
import SwiftUI

/// Timings and error codes only. Never addresses, keys or titles.
nonisolated let log = Logger(subsystem: "com.matthewlyle.tinytunes", category: "app")
/// Checks run against a pretend server.
nonisolated let testing = ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"] != nil

/// What's remembered between launches. Checks start clean and never touch the real app's.
let settings: UserDefaults = {
    guard testing, let t = UserDefaults(suiteName: "tinytunes-test") else { return .standard }
    t.removePersistentDomain(forName: "tinytunes-test")
    return t
}()

/// Everything about the music that no screen decides: signing in, the library, the queue and what follows it.
/// Each app has its own `Model` on top, which overrides the few functions under "What each app does".
@Observable class Music {
    /// `choosing` is signed in, with no library opened yet.
    enum Stage: Equatable { case signedOut, waiting, choosing, ready }

    private(set) var stage = Stage.ready { didSet { staged() } }

    private(set) var trouble: String?
    private(set) var lists = Lists(Library())
    /// Each album's colours as the engine sends them. They're only unpacked for albums on screen.
    private var palettes: [String: String] = [:] { didSet { unpacked = [:] } }
    @ObservationIgnored private var unpacked: [String: Colours] = [:]

    private(set) var played: [Queued] = []
    private(set) var queue: [Queued] = []
    /// A similar record's songs for once the queue runs out, or the radio's.
    private(set) var after: [Queued] = []
    private(set) var radio: Radio?
    var line: [Queued] { played + (player.song.map { [$0] } ?? []) + queue + after }
    private(set) var goesOn = true
    private(set) var similar: Bool
    @ObservationIgnored private var items: [Int: Queued] = [:]
    @ObservationIgnored private var version = 0
    /// The songs that could play when the engine was last told.
    @ObservationIgnored private var allowed: Set<String>?

    /// Records played since the library was last read.
    /// Albums that are wholly on this device.
    var downloaded: Set<String> { [] }

    var heardPlaylists: [String: Int] {
        get { settings.dictionary(forKey: "playlists-" + (shelfmark?.server ?? "")) as? [String: Int] ?? [:] }
        set { settings.set(newValue, forKey: "playlists-" + (shelfmark?.server ?? "")) }
    }

    private var picked = Tab.saved()
    var tabs: [Tab] { picked.filter(filledTabs.contains) }
    var filledTabs: [Tab] {
        let l = lists.library
        guard !l.albums.isEmpty else { return Tab.allCases }
        // Playlists always shows, because that's where the first one is made.
        return Tab.allCases.filter {
            switch $0 {
            case .home, .albums, .playlists: true
            case .artists: !l.artists.isEmpty
            case .collections: !l.collections.isEmpty
            }
        }
    }
    func choose(_ t: Tab) {
        guard t != .home else { return }
        let on = picked.contains(t) ? picked.filter { $0 != t } : picked + [t]
        picked = Tab.allCases.filter(on.contains)
        settings.set(picked.map { "\($0)" }, forKey: "tabs")
        retabbed()
    }

    var showsPopular = settings.object(forKey: "popular") as? Bool ?? true { didSet { settings.set(showsPopular, forKey: "popular"); reshown() } }

    let art: ArtStore
    let player: Player
    let speakers: Speakers
    @ObservationIgnored let engine: Engine
    @ObservationIgnored private var account: Account?

    init() {
        let env = ProcessInfo.processInfo.environment
        let folder = env["TINYTUNES_FOLDER"].map { URL(filePath: $0) } ?? URL.applicationSupportDirectory.appending(path: "tinytunes")
        let id = testing ? "tinytunes-test" : settings.string(forKey: "clientID") ?? UUID().uuidString
        settings.set(id, forKey: "clientID")
        engine = Engine(folder: folder, clientID: id)
        art = ArtStore(engine: engine)
        player = Player(engine: engine, art: art)
        speakers = Speakers(engine: engine, player: player)
        similar = settings.object(forKey: "similar") as? Bool ?? true
        lists = Lists((try? engine.now("library")) ?? Library())
        mayDownload = Perks.saved(engine)
        palettes = (try? engine.now("palettes")) ?? [:]
        if let url = env["TINYTUNES_TEST_SERVER"] {
            account = env["TINYTUNES_FRESH"] == "half" ? Account(token: "test", library: nil) : env["TINYTUNES_FRESH"] != nil ? nil : Account(token: "test", library: Server(id: "fake", name: "Test", url: url, token: "test", section: "5"))
        } else {
            account = Account.load()
        }
        shelfmark = account?.library.map { Shelfmark(server: $0.id, section: $0.section) }
        rename()
        player.changed = { [weak self] in self?.follow() }
        player.next = { [weak self] in self.flatMap { s in s.tell("next").flatMap(s.playing) } }
        player.previous = { [weak self] in self.flatMap { s in s.tell("previous").flatMap(s.playing) } }
        player.upcoming = { [weak self] in self.flatMap { s in (s.queue.first { s.canPlay($0.track) } ?? s.after.first { s.canPlay($0.track) })?.track } }
        let note = { [engine] (q: Queued, at: Double) in _ = Task { let _: Done? = try? await engine.call("heard", ["album": q.track.album, "track": q.track.id, "from": at, "radio": q.stray]) } }
        player.heard = note
        player.noting = note
        player.counted = { [engine] q, live in
            var a: [String: any Sendable] = ["album": q.track.album, "track": q.track.id, "ms": q.track.ms, "radio": q.stray]
            if live { a["play"] = q.id }
            Task { [a] in let _: Done? = try? await engine.call("played", a) }
        }
        player.ahead = { [weak self] in self.map { Array(($0.queue + $0.after).prefix(200)) } ?? [] }
        player.reached = { [weak self] id in
            guard let self, let d = tell("reached", ["id": id]), let q = playing(d) else { return nil }
            return (q, d.play?.forward == true)
        }
        player.over = { [weak self] in self?.tell("over") }
        player.kept = { [weak self] in self?.keep() }
        file = folder.appending(path: "room.json")
        left = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Left.self, from: $0) }
        speakers.found = { [weak self] in self?.pickUp() }
        // The songs a room was given are known by these numbers, so new ones start after them.
        tell("set", ["similar": similar, "above": left?.lines.flatMap(\.self).map(\.id).max() ?? 0])
        if account == nil { stage = .signedOut } else if account?.library == nil {
            stage = .choosing
            Task { await look() }
        } else {
            Task { await update() }
            if left != nil { speakers.find() }
        }
        paths.pathUpdateHandler = { [weak self] _ in DispatchQueue.main.async { self?.wandered() } }
        paths.start(queue: .main)
    }

    private struct Left: Codable {
        struct Line: Codable { let id: Int, playlist: String?, record: String, track: String, album: String, index: Int, mine: Bool, stray: Bool? }
        let room: String, at: Double, when: Date, told: Bool, playing: Bool
        let lines: [[Line]], radio: Radio?, tuned: Bool?
    }
    @ObservationIgnored private var left: Left?
    @ObservationIgnored private var file: URL!
    @ObservationIgnored private var picking = false
    var finding: Bool { left != nil || picking }

    private func keep() {
        guard let r = player.room, let s = player.song else {
            if player.song != nil { left = nil }
            if left == nil { try? FileManager.default.removeItem(at: file) }
            return
        }
        left = nil
        let lines = [played, [s], queue, after].map { l in
            l.map { q in Left.Line(id: q.id, playlist: q.record.kind == .playlist ? q.record.id : nil, record: q.record.id, track: q.track.id, album: q.album.id, index: q.index, mine: q.mine, stray: q.stray) }
        }
        let l = Left(room: r.id, at: player.seconds, when: .now, told: player.told, playing: player.playing, lines: lines, radio: radio, tuned: radio == nil || goesOn)
        try? JSONEncoder().encode(l).write(to: file, options: .atomic)
    }

    private nonisolated struct Found: Decodable, Sendable { let room: Room, now: Player.RoomState }

    private func pickUp() {
        guard let l = left, !picking, player.song == nil, speakers.rooms.contains(where: { $0.id == l.room }) else { return }
        picking = true
        Task {
            defer { picking = false }
            guard let f: Found? = try? await engine.call("room_find"), player.song == nil else { return }
            left = nil
            guard let f, f.now.state != "stopped" else {
                // It came to the end, or something else is on. Songs from here don't stay in its queue.
                try? FileManager.default.removeItem(at: file)
                let now: Player.RoomState? = try? await engine.call("room_state", ["room": l.room])
                let _: Done? = try? await engine.call("room_leave", ["room": l.room])
                if l.playing, now?.ended == true, player.song == nil {
                    player.finished(l.lines.dropFirst().flatMap { $0.compactMap(line) }, at: l.at, ago: Date.now.timeIntervalSince(l.when), told: l.told)
                }
                return
            }
            let all = l.lines.map { $0.compactMap(line) }
            guard all.count == 4, let s = all[1].first, all.contains(where: { $0.contains { $0.id == f.now.item } }) else { return }
            for q in all.joined() { items[q.id] = q }
            @MainActor func lines(_ l: [Queued]) -> [[String: Any]] {
                l.map { ["id": $0.id, "from": $0.record.source, "album": $0.track.album, "song": $0.track.id, "index": $0.index, "mine": $0.mine, "stray": $0.stray] }
            }
            var d: [String: Any] = ["played": lines(all[0]), "now": lines([s])[0], "queue": lines(all[2]), "after": lines(all[3]), "tuned": l.tuned ?? true]
            if let r = l.radio { d["radio"] = ["name": r.name, "artist": r.artist, "track": r.track as Any? ?? NSNull()] }
            tell("restore", d)
            withAnimation(.snappy46) { player.pickUp(f.room, s, at: l.at, ago: max(0, Date.now.timeIntervalSince(l.when)), told: l.told, playing: l.playing, f.now) }
            speakers.find()
        }
    }

    private func line(_ l: Left.Line) -> Queued? {
        guard let a = lists.byID[l.album], let t = songs(Lists.record(a)).first(where: { $0.id == l.track }) else { return nil }
        let r = l.playlist.flatMap { id in lists.library.playlists.first { $0.id == id } }.map(lists.record) ?? Lists.record(lists.byID[l.record] ?? a)
        return Queued(id: l.id, record: r, track: t, index: l.index, album: a, mine: l.mine, stray: l.stray ?? false)
    }

    private(set) var listing = Listing()
    private(set) var listed = false
    /// The one being fetched. The one in use stays until it's ready.
    private(set) var heading: Shelfmark?
    private(set) var refusal: String?
    private(set) var shelfmark: Shelfmark?
    /// Changes with the library, so nothing begun for one ends up in another.
    @ObservationIgnored private var era = 0

    private(set) var libraryName = Say.home { didSet { if libraryName != oldValue { renamed() } } }
    func renamed() {}
    private func rename() {
        guard let l = account?.library else { return libraryName = Say.home }
        let all = listing.servers.isEmpty ? (try? engine.now("libraries", ["account": account?.token ?? "", "ask": false])) ?? Listing() : listing
        libraryName = all.servers.first { $0.id == l.id }?.libraries.first { $0.section == l.section }?.title ?? Say.home
    }

    func list() {
        guard let a = account, stage == .ready else { return }
        refusal = nil
        if !listed { listing = (try? engine.now("libraries", ["account": a.token, "ask": false])) ?? Listing() }
        Task {
            let l: Listing? = try? await engine.call("libraries", ["account": a.token, "ask": true])
            guard account?.token == a.token else { return }
            if let l { listing = l; rename() }
            listed = true
        }
    }

    @ObservationIgnored private var choices = 0
    /// Changes to another library, or opens the first. Choosing the one in use stays there after all.
    func change(to s: Shelfmark) {
        guard let a = account, heading != s else { return }
        refusal = nil
        if heading != nil { let _: Done? = try? engine.now("stop_preparing") }
        heading = s == shelfmark ? nil : s
        choices += 1
        let mine = choices
        guard heading != nil else { return }
        Task {
            do {
                let new: Server = try await engine.call("prepare_library", ["account": a.token, "server": s.server, "section": s.section])
                async let covers = homeCovers(s)
                if a.library == nil { await poured() }
                let first = await covers
                guard heading == s, mine == choices, account?.token == a.token else { return }
                leaving(for: s)
                leaveLibrary()
                art.keep(first)
                let _: Done? = try engine.now("open_library", ["server": s.server, "section": s.section])
                account?.library = new
                remember()
                lists = Lists((try? engine.now("library")) ?? Library())
                mayDownload = Perks.saved(engine)
                palettes = (try? engine.now("palettes")) ?? [:]
                stage = .ready
                switched()
                await settled()
                await update()
            } catch {
                guard heading == s, mine == choices else { return }
                heading = nil
                refusal = Say.couldntGetLibrary
            }
        }
    }

    private nonisolated struct Early: Decodable, Sendable { let id: String, thumb: String, photo: Bool }
    private final class Earlies { var all: [ArtStore.Early] = [], waiting: CheckedContinuation<Void, Never>? }

    /// What Home will show first, so its covers are there before they move. A slow server only gets so long, and the rest turn up by themselves.
    private func homeCovers(_ m: Shelfmark) async -> [ArtStore.Early] {
        let got = Earlies(), rows = Tab.allCases.filter { $0 != .home && !picked.contains($0) }.map { "\($0)" }
        // On its own, because a question to a server that has stalled can't be called off, and would hold up the time limit too.
        let job = Task {
            let l: [Early] = (try? await engine.call("home_covers", ["server": m.server, "section": m.section, "rows": rows, "across": Device.across])) ?? []
            await withTaskGroup(of: Void.self) { g in
                for (n, k) in l.enumerated() {
                    if n >= 6 { await g.next() }
                    if Task.isCancelled { break }
                    g.addTask { await self.get(k, m, got) }
                }
            }
            got.waiting?.resume()
            got.waiting = nil
        }
        let limit = Task {
            try? await Task.sleep(for: .seconds(2))
            got.waiting?.resume()
            got.waiting = nil
        }
        await withCheckedContinuation { got.waiting = $0 }
        job.cancel()
        limit.cancel()
        return got.all
    }
    private func get(_ k: Early, _ m: Shelfmark, _ got: Earlies) async {
        guard let p: String = try? await engine.call("home_cover", ["server": m.server, "section": m.section, "thumb": k.thumb, "photo": k.photo]), let i = await ArtStore.decode(p) else { return }
        got.all.append(.init(id: k.id, isPhoto: k.photo, image: i))
    }

    enum Welcome: Equatable {
        case hello, waiting, finding, choosing, getting(Shelfmark)
        /// The account has no music libraries.
        case none
        /// A server that may have some didn't answer. Without a name, it's Plex itself.
        case away(String?)
    }
    var welcome: Welcome? {
        switch stage {
        case .signedOut: .hello
        case .waiting: .waiting
        case .choosing: heading.map { .getting($0) } ?? lack ?? (listed ? .choosing : .finding)
        case .ready: nil
        }
    }
    private var lack: Welcome?

    func look() async {
        guard let a = account, stage == .choosing, heading == nil else { return }
        (lack, listed, refusal) = (nil, false, nil)
        do {
            let l: Listing = try await engine.call("libraries", ["account": a.token, "ask": true])
            guard account?.token == a.token, stage == .choosing else { return }
            listing = l
            listed = true
            let all = l.servers.filter(\.reached).flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }
            if all.isEmpty { lack = (l.servers.first { !$0.reached }?.name ?? l.silent.first).map { .away($0) } ?? Welcome.none }
            else if all.count == 1, l.servers.count == 1 { change(to: all[0]) }
        } catch {
            guard account?.token == a.token, stage == .choosing else { return }
            if (error as? EngineError)?.code == "signed-out" { signOut() } else { lack = .away(nil) }
        }
    }

    func chooseAgain() {
        guard stage == .choosing, heading != nil else { return }
        let _: Done? = try? engine.now("stop_preparing")
        heading = nil
        choices += 1
    }

    var isUpdating: Bool { updating != nil }
    var isEmptyLibrary: Bool { lists.library.albums.isEmpty }

    func signOut() {
        guard stage == .ready || stage == .choosing else { return }
        if heading != nil { let _: Done? = try? engine.now("stop_preparing") }
        lack = nil
        leaveLibrary()
        let _: Done? = try? engine.now("forget", account.map { ["account": $0.token] } ?? [:])
        if !testing { Account.forget() }
        account = nil
        shelfmark = nil
        listing = Listing()
        listed = false
        lists = Lists(Library())
        palettes = [:]
        stage = .signedOut
        switched()
    }

    private func leaveLibrary() {
        era += 1
        (covering, colouring) = (nil, nil)
        (wanted, asked) = ([], [])
        heading = nil
        tell("clear")
        items = [:]
        (unliked, beat) = ([:], nil)
        left = nil
        player.stop()
        art.clear()
        trouble = nil
        updated = nil
    }

    private func remember() {
        shelfmark = account?.library.map { Shelfmark(server: $0.id, section: $0.section) }
        rename()
        // Checks never touch the real account.
        if !testing { account?.save() }
    }

    // MARK: What each app does

    /// The first library is ready. Returns once the welcome has shown enough of its covers.
    func poured() async {}
    /// Another library is ready, and this is the last look at the old one.
    func leaving(for s: Shelfmark) {}
    /// Returns once the new library has finished arriving on screen, so nothing changes under it.
    func settled() async {}
    /// Everything on screen belongs to a library that's gone. Another one, or nothing at all, takes its place.
    func switched() {}

    func retabbed() {}
    /// Popular songs were switched on or off.
    func reshown() {}
    func staged() {}
    func showSignIn(_ page: URL) {}
    func signedIn() {}
    func filled() {}
    func likesChanged() {}
    /// A playlist was made, changed or deleted, or couldn't be. `settled` means nothing else is on its way.
    func playlistsChanged(_ id: String?, settled: Bool) {}
    func relocated() {}
    /// Without a connection, only some songs can.
    func canPlay(_ t: Track) -> Bool { true }
    /// The only songs that can, and the albums something similar may come from, or nil for all of them.
    var playable: (songs: [String], albums: [String])? { nil }
    func recoloured() {}
    /// The list of songs is different. `arriving` are new in it, and `turning` means they take the place of others.
    func queueChanged(arriving: Set<Int> = [], turning: Bool = false) {}
    /// This song is about to leave the queue to be played.
    func leaving(_ id: Int) {}
    /// The player moved to another song, by itself or because you asked, or it stopped.
    func follow() { queueChanged() }

    /// One that isn't known yet is worked out, and is plain until then.
    func colours(_ a: Album) -> Colours {
        // Read first, so what's on screen hears when they change.
        if let l = palettes[a.id] {
            if let c = unpacked[a.id] { return c }
            if let c = Colours(l) { unpacked[a.id] = c; return c }
        }
        want(a)
        return .plain
    }
    @ObservationIgnored private var wanted: Set<String> = []
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var colouring: Task<Void, Never>?
    private func want(_ a: Album) {
        guard a.thumb != nil, asked.insert(a.id).inserted else { return }
        wanted.insert(a.id)
        guard colouring == nil else { return }
        let mine = era
        colouring = Task {
            while !wanted.isEmpty {
                // A page asks for all of its covers at once.
                try? await Task.sleep(for: .milliseconds(100))
                let some = Array(wanted)
                wanted = []
                let new: [String: String] = (try? await engine.call("colours", ["albums": some])) ?? [:]
                guard mine == era else { return }
                guard !new.isEmpty else { continue }
                palettes.merge(new) { $1 }
                recoloured()
            }
            colouring = nil
        }
    }
    /// What couldn't be had before may be reachable now.
    func askAgain() { asked = [] }

    nonisolated private struct Covers: Decodable, Sendable { let new: Int, more: Bool }
    /// A large library has thousands of covers, so a phone waits for Wi-Fi.
    var mayCover: Bool { true }
    @ObservationIgnored private var covering: Task<Void, Never>?
    /// Every other cover and its colours.
    func coverRest() {
        guard covering == nil, stage == .ready, mayCover else { return }
        let mine = era
        covering = Task {
            var new = 0
            while mine == era, mayCover, let c: Covers = try? await engine.call("prepare_covers", ["count": 240]) {
                new += c.new
                if !c.more { break }
            }
            guard mine == era else { return }
            covering = nil
            guard new > 0, let all: [String: String] = try? await engine.call("palettes"), mine == era else { return }
            palettes = all
            recoloured()
        }
    }


    @ObservationIgnored private let paths = NWPathMonitor()

    @ObservationIgnored private var settling: Task<Void, Never>?

    private func wandered() {
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, stage == .ready else { return }
            speakers.find()
            if trouble != nil { await update() } else { await locate() }
        }
    }

    func returned() {
        guard stage == .ready else { return }
        if speakers.rooms.isEmpty { speakers.find(again: false) }
        if trouble != nil || updated.map({ .now - $0 > .seconds(600) }) == true { Task { await update() } }
    }

    private func locate() async {
        guard let a = account, let old = a.library, !testing, let s: Server = try? await engine.call("locate", ["account": a.token]), account?.library?.id == s.id, account?.library?.section == s.section else { return }
        guard s.url != old.url || s.token != old.token || s.others != old.others else { return }
        account?.library = s
        remember()
        relocated()
        if s.url != old.url { player.moved() }
    }

    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var page: URL?

    /// Asking again while it waits only shows Plex's page again.
    func signIn() {
        nonisolated struct Pin: Decodable, Sendable { let id: Int, code: String, url: URL }
        if stage == .waiting { return page.map(showSignIn) ?? () }
        guard stage == .signedOut else { return }
        trouble = nil
        page = nil
        stage = .waiting
        asking = Task {
            do {
                let pin: Pin = try await engine.call("pin")
                guard !Task.isCancelled else { return }
                page = pin.url
                showSignIn(pin.url)
                let end = ContinuousClock.now + .seconds(600)
                while ContinuousClock.now < end {
                    try await Task.sleep(for: .seconds(testing ? 0.2 : 1.5))
                    let token: String? = try await engine.call("pin_token", ["id": pin.id, "code": pin.code])
                    guard !Task.isCancelled else { return }
                    if let token {
                        account = Account(token: token, library: nil)
                        remember()
                        stage = .choosing
                        signedIn()
                        return await look()
                    }
                }
                stage = .signedOut
            } catch {
                guard !Task.isCancelled else { return }
                stage = .signedOut
                trouble = Say.couldntReachPlex
            }
        }
    }

    func stopSigningIn() {
        guard stage == .waiting else { return }
        asking?.cancel()
        stage = .signedOut
    }

    @ObservationIgnored private var updated: ContinuousClock.Instant?
    @ObservationIgnored private var updating: Int?

    /// The account has a Plex Pass and the server lets it download. The engine doesn't use Plex's own matching without a pass either.
    private(set) var mayDownload = false { didSet { if mayDownload != oldValue { perksChanged() } } }
    func perksChanged() {}
    private nonisolated struct Perks: Decodable, Sendable {
        let downloads: Bool
        @MainActor static func saved(_ e: Engine) -> Bool { (try? e.now("perks") as Perks)?.downloads ?? false }
    }
    private func checkPerks() async {
        guard let a = account else { return }
        let mine = era, p: Perks? = try? await engine.call("perks", ["account": a.token])
        if mine == era, let p { mayDownload = p.downloads }
    }

    func update() async {
        let mine = era
        guard updating != mine else { return }
        updating = mine
        defer { if updating == mine { updating = nil } }
        do {
            guard let s = account?.library else { return }
            let _: Done? = try engine.now("use_server", ["server": s.sendable])
            do { let _: Done? = try await engine.call("sync") } catch {
                guard mine == era else { return }
                await locate()
                do { let _: Done? = try await engine.call("sync") } catch {
                    guard mine == era else { return }
                    try await checkSignIn()
                }
            }
            guard mine == era else { return }
            trouble = nil
            updated = .now
            Task { await checkPerks() }
            let l: Library = try await engine.call("library")
            guard mine == era else { return }
            if l != lists.library {
                lists = Lists(l)
                filled()
            }
            // With nothing new, what you're looking at is left alone.
            askAgain()
            let new = (try await engine.call("prepare_covers", ["count": 0]) as Covers).new
            Task { [engine] in let _: Done? = try? await engine.call("prepare_artists") }
            let had = palettes.count, all: [String: String] = try await engine.call("palettes")
            guard mine == era else { return }
            palettes = all
            coverRest()
            guard new > 0 || palettes.count != had else { return }
            recoloured()
            filled()
        } catch let e as EngineError where e.code == "signed-out" && !testing {
            guard mine == era else { return }
            signOut()
        } catch {
            guard mine == era else { return }
            trouble = Say.cantReachServerNow
        }
    }

    /// The library you chose can't be reached. It's never swapped for another one, but the sign-in may have ended.
    private func checkSignIn() async throws {
        guard let token = account?.token, !testing else { throw EngineError(code: "unreachable") }
        let _: Listing = try await engine.call("libraries", ["account": token, "ask": true])
        throw EngineError(code: "unreachable")
    }

    func isLiked(_ t: Track) -> Bool { lists.library.liked[t.id] != nil }
    /// When you liked it. A song you've just stopped liking still has its date.
    func liked(_ t: Track) -> Int? { lists.library.liked[t.id] ?? unliked[t.id] }
    @ObservationIgnored private var unliked: [String: Int] = [:]
    private(set) var beat: Beat?

    /// It's kept here at once, and the server hears about it as soon as it can.
    func like(_ t: Track) {
        nonisolated struct Reply: Decodable { let at: Int?, playlist: Playlist? }
        let on = !isLiked(t), was = lists.library.liked[t.id]
        guard let r: Reply = try? engine.now("like", ["track": t.id, "on": on]) else { return }
        unliked[t.id] = was
        withAnimation(.easeOut(duration: 0.18)) { lists.like(t.id, at: r.at, r.playlist) }
        beat = Beat(track: t.id, on: on, n: (beat?.n ?? 0) + 1)
        likesChanged()
        Task { [engine] in let _: Done? = try? await engine.call("send_likes") }
    }

    func songs(_ r: Record) -> [Track] {
        (try? r.kind == .playlist ? engine.now("playlist_tracks", ["id": r.id]) : engine.now("tracks", ["albums": r.albums])) ?? []
    }

    /// Liked Songs changes while it's open, so there a song is found by name. One you've stopped liking is found in its album.
    func place(_ t: Track, _ i: Int, in r: Record) -> (Record, Int) {
        guard r.isLiked else { return (r, i) }
        if let n = songs(r).firstIndex(where: { $0.id == t.id }) { return (r, n) }
        guard let a = lists.byID[t.album].map({ Lists.record($0) }), let n = songs(a).firstIndex(where: { $0.id == t.id }) else { return (r, i) }
        return (a, n)
    }

    /// Which row a song is on, or -1 when it's no longer there. Playlists change while they play.
    func row(_ s: Queued, in l: [Track]) -> Int {
        if l.indices.contains(s.index), l[s.index].id == s.track.id { return s.index }
        return l.indices.filter { l[$0].id == s.track.id }.min { abs($0 - s.index) < abs($1 - s.index) } ?? -1
    }

    // MARK: Playlists

    /// The server hears about each change before the next one, because a song is found by its place.
    @ObservationIgnored private var editing: Task<Void, Never>?
    @ObservationIgnored private var edits = 0
    var said: Notice?
    var question: Question?
    var isEditing: Bool { edits > 0 }
    func edited() async { await editing?.value }
    @ObservationIgnored var sayings = 0

    /// `nil` when it wasn't saved, and then it has already said why.
    func edit(_ act: String, _ id: String?, _ args: [String: any Sendable]) async -> Edited? {
        let mine = era, before = editing
        edits += 1
        let t = Task { () -> Edited? in
            await before?.value
            guard mine == era else { return nil }
            do { return try await engine.call("playlist", args.merging(["act": act, "id": id ?? ""]) { a, _ in a }) } catch {
                guard mine == era else { return nil }
                say(Notice.trouble((error as? EngineError)?.code ?? "", making: act == "make"))
                if let l: Library = try? await engine.call("library"), mine == era { lists = Lists(l) }
                if (error as? EngineError)?.code == "gone" { Task { await update() } }
                return nil
            }
        }
        editing = Task { _ = await t.value }
        let r = await t.value
        edits -= 1
        guard mine == era else { return nil }
        if let r, let id = r.playlist?.id ?? id { lists.change(id, to: r.playlist) }
        // While more changes are on their way, what's on screen is ahead of the server.
        playlistsChanged(id, settled: edits == 0)
        return r
    }

    func start(_ l: [Record]) {
        guard let r = l.first else { return }
        begin(l, at: r.start)
    }

    /// Plays a song, then the rest of what it's in. Songs you added yourself stay, after those.
    func begin(_ l: [Record], at i: Int, from second: Double = 0) {
        if let r = l.first, r.kind == .playlist { heardPlaylists[r.id] = Int(Date.now.timeIntervalSince1970) }
        if let d = tell("begin", ["from": l.map(\.source), "at": i]) { play(d, from: second) }
    }

    func play(_ t: Track) { if let p = pick(t) { begin([p.record], at: p.at!) } }

    func play(_ t: Track, among l: [Track]) { if let d = tell("among", ["song": t.id, "list": l.map { [$0.album, $0.id] }]) { play(d) } }

    func start(_ g: Go) { start(records(g)) }

    func records(_ g: Go) -> [Record] {
        switch g {
        case .record(let r): [r]
        case .collection(let c): entries(.inside(c), .artist).compactMap(\.covers.first).map { Lists.record($0) }
        case .artist(let a): entries(.by(a), .year).compactMap(\.covers.first).map { Lists.record($0) }
        case .new: []
        }
    }

    func pick(_ t: Track) -> Portion? {
        guard let r = lists.byID[t.album].map({ Lists.record($0) }), let i = songs(r).firstIndex(where: { $0.id == t.id }) else { return nil }
        return Portion(record: r, at: i)
    }

    func put(_ l: [Portion], next: Bool) -> [Queued] {
        let picks = l.map { p in ["from": p.record.source, "at": p.at as Any? ?? NSNull()] as [String: Any] }
        return tell("add", ["picks": picks, "next": next])?.items.compactMap { items[$0.id] } ?? []
    }

    /// Does something to the engine's queue. When something has to play, that's in the reply, for `play`.
    @discardableResult private func tell(_ act: String, _ args: [String: Any] = [:]) -> Desk? {
        allow()
        guard let d: Desk = try? engine.now("queue", args.merging(["do": act]) { $1 }) else { return nil }
        if d.play != nil, let id = d.now { leaving(id) }
        show(d)
        if d.look == true { look() }
        return d
    }

    private func allow() {
        let p = playable, songs = p.map { Set($0.songs) }
        guard songs != allowed else { return }
        allowed = songs
        guard let d: Desk = try? engine.now("queue", ["do": "here", "songs": p?.songs as Any? ?? NSNull()]) else { return }
        show(d)
        if d.look == true { look() }
    }

    func rethink() {
        allow()
        changed()
    }

    private func show(_ d: Desk) {
        var records: [String: Record] = [:]
        for i in d.items {
            guard let a = lists.byID[i.track.album] else { continue }
            let key = i.from.kind + i.from.id
            let r = records[key] ?? (i.from.kind == "playlist" ? lists.library.playlists.first { $0.id == i.from.id }.map(lists.record) : lists.byID[i.from.id].map { Lists.record($0) }) ?? Lists.record(a)
            records[key] = r
            items[i.id] = Queued(id: i.id, record: r, track: i.track, index: i.index, album: a, mine: i.mine, stray: i.stray)
        }
        version = d.version
        func all(_ l: [Int]) -> [Queued] { l.compactMap { items[$0] } }
        (played, queue, after, radio, goesOn) = (all(d.played), all(d.queue), all(d.after), d.radio, d.goes_on)
        if items.count > 3000 + 2 * (d.queue.count + d.after.count) {
            let used = Set(d.played + d.queue + d.after + (d.now.map { [$0] } ?? []))
            items = items.filter { used.contains($0.key) }
        }
    }

    private func playing(_ d: Desk) -> Queued? { d.play == nil ? nil : d.now.flatMap { items[$0] } }

    @discardableResult private func play(_ d: Desk, from: Double = 0) -> Bool {
        guard let p = d.play, let s = playing(d) else { return false }
        withAnimation(.snappy46) { player.play(s, forward: p.forward, from: p.same ? from : 0) }
        return true
    }

    func tracksAfter(_ a: Album) -> [String] { songs(Lists.record(a)).dropFirst().map(\.title) }

    private func changed() {
        queueChanged()
        player.prepare()
    }

    func remove(_ ids: Set<Int>) {
        tell("remove", ["ids": Array(ids)])
        changed()
    }

    /// Puts songs from the queue somewhere else in it. `to` counts without them.
    func move(_ ids: Set<Int>, to: Int) {
        let was = queue
        tell("move", ["ids": Array(ids), "to": max(0, to)])
        if queue != was { changed() }
    }

    /// Moves any song in the list to right after what's playing. Played ones stay in the list too.
    func playNext(_ ids: Set<Int>) {
        tell("play_next", ["ids": Array(ids)])
        changed()
    }

    /// Plays any song in the list. Going back puts everything since then up next again. Going forward skips what's between.
    func jump(_ i: Int) {
        let l = line
        guard l.indices.contains(i) else { return }
        if l[i] == player.song { return toggle() }
        if let d = tell("jump", ["id": l[i].id]) { play(d) }
    }

    private func look() {
        let mine = era
        Task {
            guard let d = try? await engine.call("queue_look") as Desk?, mine == era, d.version > version else { return }
            if d.turning == true {
                let coming = Set(d.arriving ?? [])
                await covers(d.items.filter { coming.contains($0.id) }.prefix(8).compactMap { lists.byID[$0.track.album] })
            }
            // Whatever was done meanwhile already has these songs in it.
            guard mine == era, d.version > version else { return }
            show(d)
            queueChanged(arriving: Set(d.arriving ?? []), turning: d.turning == true)
            player.prepare()
        }
    }

    /// New covers are there before the old ones turn over, unless they're slow to come.
    func covers(_ l: [Album]) async {
        let l = Set(l).filter { art.ready($0, ArtStore.small) == nil }
        guard !l.isEmpty else { return }
        let loading = l.map { a in Task { _ = await art.load(a, ArtStore.small) } }
        await withTaskGroup(of: Void.self) { g in
            g.addTask { for t in loading { await t.value } }
            g.addTask { try? await Task.sleep(for: .milliseconds(300)) }
            await g.next()
            g.cancelAll()
            for t in loading { t.cancel() }
        }
    }

    func startRadio(_ artist: String) {
        var d: [String: Any] = ["artist": artist]
        if let playable { d["only"] = playable.songs }
        guard let s: [String] = (try? engine.now("radio_start", d)) ?? nil else { return }
        tune("artist", ["artist": artist, "first": s])
    }

    func startRadio(_ artist: String, with l: [Track]) { tune("kept", ["artist": artist, "songs": l.map { [$0.album, $0.id] }]) }

    func startRadio(_ t: Track) { tune("song", ["album": t.album, "song": t.id]) }

    private func tune(_ act: String, _ args: [String: Any]) {
        guard let d = tell(act, args), !play(d) else { return }
        // It starts with the song that's on, which carries on.
        if !player.playing { withAnimation(.snappy46) { player.toggle() } }
        changed()
    }

    func refresh() { tell("refresh") }

    func toggleSimilar() {
        tell("toggle")
        if radio == nil {
            similar = goesOn
            settings.set(similar, forKey: "similar")
        }
        queueChanged(turning: !goesOn)
        player.prepare()
    }

    /// Stops the music and empties the queue. Undo puts all of it back, at the same second.
    func putAway() {
        guard let s = player.song ?? queue.first else { return }
        let had = player.song != nil, at = player.seconds, told = player.told, on = player.playing
        tell("put_away")
        player.putAway()
        say(Notice(text: Say.stoppedPlaying, covers: [s.album], button: Say.undo) { [weak self] in
            guard let self, let d = tell("bring_back") else { return }
            if had, let q = d.now.flatMap({ self.items[$0] }) { withAnimation(.snappy46) { self.player.bringBack(q, at: at, told: told, playing: on) } }
            changed()
        })
    }

    func skip(_ by: Int) { withAnimation(.snappy46) { player.skip(by) } }

    func toggle() {
        if player.song != nil { return withAnimation(.snappy46) { player.toggle() } }
        if let d = tell("start") { play(d) }
    }
}
