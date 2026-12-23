import Network
import Observation
import SwiftUI

/// What's remembered between launches. Checks start clean and never touch the real app's.
let settings: UserDefaults = {
    guard ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"] != nil, let t = UserDefaults(suiteName: "tinytunes-test") else { return .standard }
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
    private var palettes: [String: Colours] = [:]

    /// The last few songs, oldest first.
    private(set) var played: [Queued] = []
    /// The songs that play next: the rest of what's playing, and the ones you've added.
    var queue: [Queued] = []
    /// A similar record's songs, for once the queue runs out.
    private(set) var after: [Queued] = []
    /// Every song in the queue's list, from the oldest played to the last similar one.
    var line: [Queued] { played + (player.song.map { [$0] } ?? []) + queue + after }
    /// Whether something similar follows when the queue runs out.
    private(set) var similar: Bool

    /// The radio that's on. Its songs are in `after`, and more come before they run out.
    private(set) var radio: Radio?
    /// Switched off, the radio stops after what's queued.
    private var tuned = true
    /// Whether anything follows the queue.
    var goesOn: Bool { radio == nil ? similar : tuned }
    /// Every song the radio has had.
    @ObservationIgnored private var aired: Set<String> = []
    @ObservationIgnored private var tuning = false

    /// The album `after` was chosen for, and the ones you've turned down.
    @ObservationIgnored private var seed: String?
    @ObservationIgnored private var passed: Set<String> = []
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var queued = 0
    /// A refresh is on its way, so its songs turn over instead of fading in.
    @ObservationIgnored private var turning = false

    /// Records played since the library was last read.
    @ObservationIgnored private var justPlayed: Set<String> = []
    func isPlayed(_ a: Album) -> Bool { a.played != nil || justPlayed.contains(a.id) }

    /// When each of this server's playlists was last played here.
    var heardPlaylists: [String: Int] {
        get { settings.dictionary(forKey: "playlists-" + (shelfmark?.server ?? "")) as? [String: Int] ?? [:] }
        set { settings.set(newValue, forKey: "playlists-" + (shelfmark?.server ?? "")) }
    }

    /// The tabs you've chosen, in order. Home is always one of them.
    private var picked = Tab.saved()
    /// The ones along the bottom: those you've chosen that have something in this library.
    var tabs: [Tab] { picked.filter(filledTabs.contains) }
    /// The lists with something in them. Until there's a library, that's all of them.
    var filledTabs: [Tab] {
        let l = lists.library
        guard !l.albums.isEmpty else { return Tab.allCases }
        return Tab.allCases.filter {
            switch $0 {
            case .home, .albums: true
            case .artists: !l.artists.isEmpty
            case .playlists: !l.playlists.isEmpty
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
        palettes = (try? engine.now("palettes")) ?? [:]
        // A test server, so checks never touch a real account.
        if let url = env["TINYTUNES_TEST_SERVER"] {
            account = env["TINYTUNES_FRESH"] == "half" ? Account(token: "test", library: nil) : env["TINYTUNES_FRESH"] != nil ? nil : Account(token: "test", library: Server(id: "fake", name: "Test", url: url, token: "test", section: "5"))
        } else {
            account = Account.load()
        }
        shelfmark = account?.library.map { Shelfmark(server: $0.id, section: $0.section) }
        rename()
        player.changed = { [weak self] in self?.follow() }
        player.next = { [weak self] in self?.advance() }
        player.previous = { [weak self] in self?.previous() }
        player.upcoming = { [weak self] in self.flatMap { s in (s.queue.first { s.canPlay($0.track) } ?? s.after.first { s.canPlay($0.track) })?.track } }
        let note = { [engine] (q: Queued, at: Double) in _ = Task { let _: Done? = try? await engine.call("heard", ["album": q.track.album, "track": q.track.id, "from": at, "radio": q.stray]) } }
        player.heard = { [weak self] q, at in self?.justPlayed.insert(q.track.album); note(q, at) }
        player.noting = note
        player.counted = { [engine] q, live in
            var a: [String: any Sendable] = ["album": q.track.album, "track": q.track.id, "ms": q.track.ms, "radio": q.stray]
            if live { a["play"] = q.id }
            Task { [a] in let _: Done? = try? await engine.call("played", a) }
        }
        player.ahead = { [weak self] in self.map { Array(($0.queue + $0.after).prefix(200)) } ?? [] }
        player.reached = { [weak self] id in self?.reached(id) }
        player.over = { [weak self] l in
            guard let self else { return }
            played = Array((played + l).suffix(5))
            queue = []
            after = []
            silence()
        }
        player.kept = { [weak self] in self?.keep() }
        file = folder.appending(path: "room.json")
        left = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Left.self, from: $0) }
        speakers.found = { [weak self] in self?.pickUp() }
        // The songs a room was given are known by these numbers, so new ones start after them.
        queued = left?.lines.flatMap(\.self).map(\.id).max() ?? 0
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

    // MARK: A room that plays on

    /// What a room was playing, and everything around it, for when the app opens again.
    private struct Left: Codable {
        struct Line: Codable { let id: Int, playlist: String?, record: String, track: String, album: String, index: Int, mine: Bool, stray: Bool? }
        let room: String, at: Double, when: Date, told: Bool, playing: Bool
        /// Played, playing, next, and the similar one's.
        let lines: [[Line]], radio: Radio?, tuned: Bool?
    }
    @ObservationIgnored private var left: Left?
    @ObservationIgnored private var file: URL!
    @ObservationIgnored private var picking = false
    /// A room was left playing and hasn't been found yet.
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
        let l = Left(room: r.id, at: player.seconds, when: .now, told: player.told, playing: player.playing, lines: lines, radio: radio, tuned: tuned)
        try? JSONEncoder().encode(l).write(to: file, options: .atomic)
    }

    private nonisolated struct Found: Decodable, Sendable { let room: Room, now: Player.RoomState }

    /// Finds the room that was left playing and shows what it's on now.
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
            played = all[0]
            queue = all[2] + queue
            after = all[3]
            radio = l.radio
            tuned = l.tuned ?? true
            aired = radio == nil ? [] : Set(line.map(\.track.id) + [s.track.id])
            if !after.isEmpty, radio == nil { seed = (queue.last ?? s).album.id }
            withAnimation(.snappy46) { player.pickUp(f.room, s, at: l.at, ago: max(0, Date.now.timeIntervalSince(l.when)), told: l.told, playing: l.playing, f.now) }
            speakers.find()
        }
    }

    private func line(_ l: Left.Line) -> Queued? {
        guard let a = lists.byID[l.album], let t = songs(Lists.record(a)).first(where: { $0.id == l.track }) else { return nil }
        let r = l.playlist.flatMap { id in lists.library.playlists.first { $0.id == id } }.map(lists.record) ?? Lists.record(lists.byID[l.record] ?? a)
        return Queued(id: l.id, record: r, track: t, index: l.index, album: a, mine: l.mine, stray: l.stray ?? false)
    }

    /// The room is on another song in the list.
    private func reached(_ id: Int) -> (Queued, Bool)? {
        if let i = played.lastIndex(where: { $0.id == id }) { return rewind(i).map { ($0, false) } }
        let l = queue + after
        guard let i = l.firstIndex(where: { $0.id == id }), let q = advance(i) else { return nil }
        // The room still has the ones it passed, so going back there can land on them.
        played = Array((played + l[..<i]).suffix(5))
        return (q, true)
    }

    // MARK: Which library

    /// Every library there is to choose from, as far as is known.
    private(set) var listing = Listing()
    private(set) var listed = false
    /// The one being fetched. The one in use stays until it's ready.
    private(set) var heading: Shelfmark?
    /// Why the last one couldn't be opened.
    private(set) var refusal: String?
    /// The library in use.
    private(set) var shelfmark: Shelfmark?
    /// Changes with the library, so nothing begun for one ends up in another.
    @ObservationIgnored private var era = 0

    /// What the library in use is called.
    private(set) var libraryName = "Home" { didSet { if libraryName != oldValue { renamed() } } }
    func renamed() {}
    private func rename() {
        guard let l = account?.library else { return libraryName = "Home" }
        let all = listing.servers.isEmpty ? (try? engine.now("libraries", ["account": account?.token ?? "", "ask": false])) ?? Listing() : listing
        libraryName = all.servers.first { $0.id == l.id }?.libraries.first { $0.section == l.section }?.title ?? "Home"
    }

    /// Shows what was there last time at once, then asks every server again.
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
                if a.library == nil { await poured() }
                guard heading == s, mine == choices, account?.token == a.token else { return }
                leaving(for: s)
                leaveLibrary()
                let _: Done? = try engine.now("open_library", ["server": s.server, "section": s.section])
                account?.library = new
                remember()
                lists = Lists((try? engine.now("library")) ?? Library())
                palettes = (try? engine.now("palettes")) ?? [:]
                stage = .ready
                switched()
                await settled()
                await update()
            } catch {
                // The same library may have been chosen again since.
                guard heading == s, mine == choices else { return }
                heading = nil
                refusal = "Couldn't get that library."
            }
        }
    }

    // MARK: The first time

    /// What the welcome shows, until there's a library.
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

    /// Finds every library there is. A single one opens by itself.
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

    /// Stops fetching the first library, to choose another one.
    func chooseAgain() {
        guard stage == .choosing, heading != nil else { return }
        let _: Done? = try? engine.now("stop_preparing")
        heading = nil
        choices += 1
    }

    /// For the checks.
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

    /// Stops the music and lets go of everything that belongs to this library.
    private func leaveLibrary() {
        era += 1
        heading = nil
        looking?.cancel()
        silence()
        (played, queue, after) = ([], [], [])
        (seed, passed, justPlayed, turning) = (nil, [], [], false)
        (unliked, beat) = ([:], nil)
        left = nil
        player.stop()
        // Stopping can look for something to follow. There's nothing any more.
        (played, queue, after) = ([], [], [])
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

    /// You chose other tabs.
    func retabbed() {}
    /// You signed in or out.
    func staged() {}
    /// Plex's page for signing in has to be shown.
    func showSignIn(_ page: URL) {}
    /// It worked, so that page can go.
    func signedIn() {}
    /// The library is new or different.
    func filled() {}
    /// A song joined or left Liked Songs.
    func likesChanged() {}
    /// The server is at another address, or wants another key.
    func relocated() {}
    /// Without a connection, only some songs can.
    func canPlay(_ t: Track) -> Bool { true }
    /// The only albums something similar may come from, or nil for all of them.
    var within: [String]? { nil }
    /// The only songs a radio may pick, or nil for all of them.
    var withinSongs: [String]? { nil }
    func recoloured() {}
    /// The list of songs is different. `arriving` are new in it, and `turning` means they take the place of others.
    func queueChanged(arriving: Set<Int> = [], turning: Bool = false) {}
    /// This song is about to leave the queue to be played.
    func leaving(_ id: Int) {}
    /// The player moved to another song, by itself or because you asked, or it stopped.
    func follow() {
        lookAhead()
        queueChanged()
    }

    // MARK: Where this device is

    func colours(_ a: Album) -> Colours { palettes[a.id] ?? .plain }

    @ObservationIgnored private let testing = ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"] != nil

    @ObservationIgnored private let paths = NWPathMonitor()

    @ObservationIgnored private var settling: Task<Void, Never>?

    /// The network changed, or was seen for the first time.
    private func wandered() {
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, stage == .ready else { return }
            speakers.find()
            if trouble != nil { await update() } else { await locate() }
        }
    }

    /// Back in the app, perhaps after allowing it to use the network.
    func returned() {
        guard stage == .ready else { return }
        if speakers.rooms.isEmpty { speakers.find(again: false) }
        // Songs may have been played on another device meanwhile.
        if trouble != nil || updated.map({ .now - $0 > .seconds(600) }) == true { Task { await update() } }
    }

    /// Uses the server's home address when it's there, and one that works from outside when it isn't.
    private func locate() async {
        guard let a = account, let old = a.library, !testing, let s: Server = try? await engine.call("locate", ["account": a.token]), account?.library?.id == s.id, account?.library?.section == s.section else { return }
        guard s.url != old.url || s.token != old.token || s.others != old.others else { return }
        account?.library = s
        remember()
        relocated()
        if s.url != old.url { player.moved() }
    }

    // MARK: Plex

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
                trouble = "Couldn't reach Plex."
            }
        }
    }

    func stopSigningIn() {
        guard stage == .waiting else { return }
        asking?.cancel()
        stage = .signedOut
    }

    @ObservationIgnored private var updated: ContinuousClock.Instant?
    /// The era it's being done for.
    @ObservationIgnored private var updating: Int?

    /// Reads the library again.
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
            let l: Library = try await engine.call("library")
            guard mine == era else { return }
            if l != lists.library {
                lists = Lists(l)
                filled()
            }
            // With nothing new, what you're looking at is left alone.
            let new: Int = try await engine.call("prepare_covers")
            // Artists take a while the first time, and nothing waits for them.
            Task { [engine] in let _: Done? = try? await engine.call("prepare_artists") }
            let had = palettes.count, all: [String: Colours] = try await engine.call("palettes")
            guard mine == era else { return }
            palettes = all
            guard new > 0 || palettes.count != had else { return }
            recoloured()
            filled()
        } catch let e as EngineError where e.code == "signed-out" && !testing {
            guard mine == era else { return }
            signOut()
        } catch {
            guard mine == era else { return }
            trouble = "Can't reach your Plex server."
        }
    }

    /// The library you chose can't be reached. It's never swapped for another one, but the sign-in may have ended.
    private func checkSignIn() async throws {
        guard let token = account?.token, !testing else { throw EngineError(code: "unreachable") }
        let _: Listing = try await engine.call("libraries", ["account": token, "ask": true])
        throw EngineError(code: "unreachable")
    }

    // MARK: Likes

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

    // MARK: Queue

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

    /// Which row a song is on, or -1 when Liked Songs no longer has it.
    func row(_ s: Queued, in l: [Track]) -> Int { s.record.isLiked ? l.firstIndex { $0.id == s.track.id } ?? -1 : s.index }

    /// Plays without opening it. After the first record, the rest follow.
    func start(_ l: [Record]) {
        guard let r = l.first else { return }
        begin(l, at: r.start)
    }

    /// Plays a song, then the rest of what it's in. Songs you added yourself stay, after those.
    func begin(_ l: [Record], at i: Int, from second: Double = 0) {
        if let r = l.first, r.kind == .playlist { heardPlaylists[r.id] = Int(Date.now.timeIntervalSince1970) }
        let all = l.flatMap(waiting), from = min(i, max(0, all.count - 1))
        guard let at = all.indices.dropFirst(from).first(where: { canPlay(all[$0].track) }) else { return }
        silence()
        leave(for: all[at])
        queue = Array(all[(at + 1)...]) + queue.filter(\.mine)
        withAnimation(.snappy46) { player.play(all[at], from: at == i ? second : 0) }
    }

    func start(_ g: Go) { start(records(g)) }

    func records(_ g: Go) -> [Record] {
        switch g {
        case .record(let r): [r]
        case .collection(let c): lists.inside(c).compactMap(\.covers.first).map { Lists.record($0) }
        case .artist(let a): lists.by(a).compactMap(\.covers.first).map { Lists.record($0) }
        }
    }

    /// A record's or a playlist's songs, ready to queue.
    func waiting(_ r: Record) -> [Queued] {
        songs(r).enumerated().compactMap { i, t in
            guard let a = lists.byID[t.album] else { return nil }
            queued += 1
            return Queued(id: queued, record: r, track: t, index: i, album: a)
        }
    }

    /// For the checks: the titles after a record's first song.
    func tracksAfter(_ a: Album) -> [String] { waiting(Lists.record(a)).dropFirst().map(\.track.title) }

    /// After any change to the queue.
    func changed() {
        lookAhead()
        queueChanged()
        player.prepare()
    }

    func remove(_ ids: Set<Int>) {
        played.removeAll { ids.contains($0.id) }
        queue.removeAll { ids.contains($0.id) }
        // With all of its songs gone, the similar record makes way for another.
        if !after.isEmpty, after.allSatisfy({ ids.contains($0.id) }) { refresh() } else { after.removeAll { ids.contains($0.id) } }
        changed()
    }

    /// Puts songs from the queue somewhere else in it. `to` counts without them.
    func move(_ ids: Set<Int>, to: Int) {
        let l = queue.filter { ids.contains($0.id) }
        var rest = queue.filter { !ids.contains($0.id) }
        rest.insert(contentsOf: l, at: min(max(0, to), rest.count))
        guard !l.isEmpty, rest != queue else { return }
        queue = rest
        changed()
    }

    /// Moves any song in the list to right after what's playing. Played ones stay in the list too.
    func playNext(_ ids: Set<Int>) {
        let l = line.filter { ids.contains($0.id) && $0 != player.song }.map { q in
            var q = q
            if played.contains(q) { queued += 1; q = Queued(id: queued, record: q.record, track: q.track, index: q.index, album: q.album) }
            q.mine = true
            return q
        }
        queue = l + queue.filter { !ids.contains($0.id) }
        after.removeAll { ids.contains($0.id) }
        changed()
    }

    /// Plays any song in the list. Going back puts everything since then up next again. Going forward skips what's between.
    func jump(_ i: Int) {
        let l = line
        guard l.indices.contains(i) else { return }
        if l[i] == player.song { return toggle() }
        guard canPlay(l[i].track) else { return }
        let back = i < played.count
        guard let s = back ? rewind(i) : advance(i - played.count - (player.song == nil ? 0 : 1)) else { return }
        withAnimation(.snappy46) { player.play(s, forward: !back) }
    }

    /// The playing song joins the ones already played.
    private func leave(for next: Queued? = nil) {
        guard let s = player.song, next.map({ $0.track != s.track || $0.record != s.record }) ?? true else { return }
        played = Array((played + [s]).suffix(5))
    }

    private func rewind(_ i: Int) -> Queued? {
        guard played.indices.contains(i) else { return nil }
        let q = played[i]
        leaving(q.id)
        queue = Array(played[(i + 1)...]) + (player.song.map { [$0] } ?? []) + queue
        played.removeSubrange(i...)
        return q
    }

    /// What Previous plays: the song before on the same record, or else the last one played.
    private func previous() -> Queued? {
        if let s = player.song, !s.mine, !s.stray, s.index > 0, played.last?.record != s.record, case let l = waiting(s.record), case let now = row(s, in: l.map(\.track)), case let at = now < 0 ? s.index : now, let q = l.last(where: { $0.index < at && canPlay($0.track) }) {
            queue.insert(s, at: 0)
            return q
        }
        return rewind(played.lastIndex { canPlay($0.track) } ?? -1)
    }

    /// What Next plays, or the one at `i` after what's playing.
    private func advance(_ i: Int? = nil) -> Queued? {
        // Skipping again before the server has answered still gets something, from what's saved.
        if radio != nil, tuned, queue.isEmpty, after.count <= i ?? 0 {
            after += air(try? engine.now("radio", request(ask: false)))
        } else if radio == nil, similar, queue.isEmpty, after.isEmpty, let s = lastAlbum {
            looking?.cancel()
            follow(with: (try? engine.now("similar", wish(s, ask: false))) ?? nil)
        }
        let l = queue + after
        guard let i = i ?? l.firstIndex(where: { canPlay($0.track) }), l.indices.contains(i) else { leave(); return nil }
        leaving(l[i].id)
        leave()
        if i < queue.count { queue.removeFirst(i + 1) } else if radio != nil {
            after.removeFirst(i - queue.count + 1)
            queue = []
        } else {
            queue = Array(l[(i + 1)...])
            after = []
            seed = nil
        }
        return l[i]
    }

    /// The album at the end of the queue, which is what the next one should sound like.
    private var lastAlbum: String? { (queue.last ?? player.song)?.album.id }

    private var taken: [String] { Array(Set((played + queue + (player.song.map { [$0] } ?? [])).map(\.album.id)).union(passed)) }

    private func wish(_ s: String, ask: Bool) -> [String: any Sendable] {
        var w: [String: any Sendable] = ["album": s, "not": taken, "ask": ask && within == nil]
        if let within { w["only"] = within }
        return w
    }

    /// What follows can't be played any more, so something else does.
    func rethink() {
        guard after.contains(where: { !canPlay($0.track) }) || after.isEmpty else { return player.prepare() }
        if radio != nil {
            // The songs that still play stay, and others join them.
            after.removeAll { !canPlay($0.track) }
            tuning = false
            return changed()
        }
        seed = nil
        lookAhead()
        player.prepare()
    }

    /// Finds what follows as soon as the end of the queue changes, long before it's needed.
    func lookAhead() {
        if radio != nil { return tune() }
        let s = similar ? lastAlbum : nil
        guard s != seed || (after.first.map { a in queue.contains { $0.album.id == a.album.id } || player.song?.album.id == a.album.id } ?? false) else { return }
        seed = s
        looking?.cancel()
        guard let s else { after = []; return }
        looking = Task {
            let id: String? = try? await engine.call("similar", wish(s, ask: true)) as String?
            guard !Task.isCancelled else { return }
            let turn = turning
            if turn {
                await covers(id.flatMap { lists.byID[$0] }.map { [$0] } ?? [])
                guard !Task.isCancelled else { return }
            }
            turning = false
            follow(with: id)
            queueChanged(arriving: Set(after.map(\.id)), turning: turn)
            player.prepare()
        }
    }

    /// New covers are there before the old ones turn over, unless they're slow to come.
    private func covers(_ l: [Album]) async {
        let l = l.filter { art.ready($0, ArtStore.small) == nil }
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

    // MARK: Radio

    /// Starts with one of the artist's songs.
    func startRadio(_ artist: String) {
        var d: [String: any Sendable] = ["artist": artist]
        if let withinSongs { d["only"] = withinSongs }
        guard let s: [String] = (try? engine.now("radio_start", d)) ?? nil, let q = air([s]).first else { return }
        start(Radio(name: artist, artist: artist), with: q)
    }

    /// Starts with these songs, and picks its own after them.
    func startRadio(_ artist: String, with l: [Track]) {
        let l = air(l.map { [$0.album, $0.id] })
        guard let q = l.first else { return }
        start(Radio(name: artist, artist: artist), with: q, then: Array(l.dropFirst()))
    }

    /// Starts with the song. If it's the one playing, it carries on.
    func startRadio(_ t: Track) {
        guard let q = air([[t.album, t.id]]).first else { return }
        start(Radio(name: t.title, artist: q.album.artist, track: t.id), with: q)
    }

    private func start(_ r: Radio, with q: Queued, then rest: [Queued] = []) {
        looking?.cancel()
        silence()
        (radio, aired, queue, after) = (r, Set(([q] + rest).map(\.track.id)), queue.filter(\.mine), rest)
        turning = false
        if player.song?.track.id == q.track.id {
            if !player.playing { withAnimation(.snappy46) { player.toggle() } }
            return changed()
        }
        leave(for: q)
        withAnimation(.snappy46) { player.play(q) }
    }

    /// The radio goes off, and its songs with it.
    private func silence() {
        guard radio != nil else { return }
        looking?.cancel()
        (radio, tuned, aired, tuning, after, seed) = (nil, true, [], false, [], nil)
    }

    /// Songs a radio chose, ready to queue.
    private func air(_ l: [[String]]?) -> [Queued] {
        (l ?? []).compactMap { x in
            guard x.count == 2, let a = lists.byID[x[0]] else { return nil }
            let r = Lists.record(a), all = songs(r)
            guard let i = all.firstIndex(where: { $0.id == x[1] }), canPlay(all[i]) else { return nil }
            queued += 1
            aired.insert(x[1])
            return Queued(id: queued, record: r, track: all[i], index: i, album: a, stray: true)
        }
    }

    private func request(ask: Bool, fresh: Bool = false) -> [String: any Sendable] {
        let before = Array(((player.song.map { [$0] } ?? []) + queue + (fresh ? [] : after)).suffix(4))
        var d: [String: any Sendable] = ["artist": radio?.artist ?? "", "not": Array(aired), "last": before.map(\.album.artist), "count": 25, "ask": ask && withinSongs == nil]
        if let withinSongs { d["only"] = withinSongs }
        if let t = radio?.track { d["track"] = t; d["from"] = before.last?.track.id }
        return d
    }

    /// Finds more songs while there are still plenty left. `again` finds others to take their place.
    private func tune(again: Bool = false) {
        guard tuned else { looking?.cancel(); (after, tuning) = ([], false); return }
        guard again || !tuning && after.count < 12, let r = radio else { return }
        looking?.cancel()
        tuning = true
        looking = Task {
            var l: [[String]]? = try? await engine.call("radio", request(ask: true, fresh: again))
            guard !Task.isCancelled, radio == r else { return }
            if l?.isEmpty == true {
                // It has been through everything, so it starts over.
                aired = Set((line + after).map(\.track.id))
                l = try? await engine.call("radio", request(ask: true, fresh: again))
                guard !Task.isCancelled, radio == r else { return }
            }
            let new = air(l), turn = turning
            if turn {
                await covers(new.prefix(8).map(\.album))
                guard !Task.isCancelled, radio == r else { return }
            }
            (tuning, turning) = (false, false)
            guard !new.isEmpty else { return }
            after = again ? new : after + new
            queueChanged(arriving: Set(new.map(\.id)), turning: turn)
            player.prepare()
        }
    }

    private func follow(with id: String?) { after = id.flatMap { lists.byID[$0] }.map { waiting(Lists.record($0)) } ?? [] }

    /// Finds something else that's similar.
    func refresh() {
        if radio != nil {
            turning = true
            return tune(again: true)
        }
        if let a = after.first { passed.insert(a.album.id) }
        turning = true
        seed = nil
        lookAhead()
    }

    /// The switch on the line above what follows, for the radio or for something similar.
    func toggleSimilar() {
        if radio != nil { tuned.toggle() } else {
            similar.toggle()
            settings.set(similar, forKey: "similar")
        }
        lookAhead()
        // Off, its songs roll away. On, they roll in once they're found.
        turning = goesOn
        queueChanged(turning: !goesOn)
        player.prepare()
    }

    func skip(_ by: Int) { withAnimation(.snappy46) { player.skip(by) } }

    /// With nothing playing, Play starts the queue, or goes back to the last song.
    func toggle() {
        if player.song != nil { return withAnimation(.snappy46) { player.toggle() } }
        let l = line
        jump(l.indices.dropFirst(played.count).first { canPlay(l[$0].track) } ?? played.count - 1)
    }
}
