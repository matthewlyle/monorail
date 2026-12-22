import AppKit
import Network
import Observation
import SwiftUI

/// What's remembered between launches. Checks start clean and never touch the real app's.
let settings: UserDefaults = {
    guard ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"] != nil, let t = UserDefaults(suiteName: "tinytunes-test") else { return .standard }
    t.removePersistentDomain(forName: "tinytunes-test")
    return t
}()

@Observable final class Model {
    enum Stage: Equatable { case signedOut, waiting, ready }

    private(set) var stage = Stage.ready { didSet { view?.queue.isHidden = stage != .ready } }
    private(set) var trouble: String?
    private(set) var lists = Lists(Library())
    private var palettes: [String: Colours] = [:]

    /// The record that fills the window, or is on its way back to its tile.
    private(set) var shown: Record?
    private(set) var isOpen = false
    /// The record the words are about. It follows `shown` a moment later, while the words are hidden.
    private(set) var reading: Record?
    private(set) var hushed = false
    private(set) var tracks: [Track] = []
    /// The album whose cover and colours fill Room. In a playlist it changes with the song.
    private(set) var face: Album?
    private(set) var pick = 0
    var size = CGSize(width: 1100, height: 740)

    /// The last few songs, oldest first.
    private(set) var played: [Queued] = []
    /// The songs that play next: the rest of what's playing, and the ones you've added.
    private(set) var queue: [Queued] = []
    /// A similar record's songs, for once the queue runs out.
    private(set) var after: [Queued] = []
    /// Every song in the queue's list, from the oldest played to the last similar one.
    var line: [Queued] { played + (player.song.map { [$0] } ?? []) + queue + after }
    /// Whether something similar follows when the queue runs out.
    private(set) var similar: Bool
    private(set) var queueOpen = false
    /// The album `after` was chosen for, and the ones you've turned down.
    @ObservationIgnored private var seed: String?
    @ObservationIgnored private var passed: Set<String> = []
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var queued = 0
    /// A refresh is on its way, so its songs turn over instead of fading in.
    @ObservationIgnored private var turning = false
    @ObservationIgnored private var nowRecord: Record?
    /// The queue's cover that is about to become Room's.
    @ObservationIgnored private var flying: CGRect?

    /// What you've typed. It stays put while the results fade away.
    private(set) var query = ""
    private(set) var searching = false
    private(set) var hits: [Hit] = []
    private(set) var chosen = 0 { didSet { rest() } }
    /// Whether the pointer has moved since the last key. One that's only resting there doesn't light up a result.
    private(set) var pointing = false
    @ObservationIgnored private var pointer = NSPoint.zero
    private func rest() { pointer = NSEvent.mouseLocation; if pointing { pointing = false } }
    func pointed() { if !pointing, NSEvent.mouseLocation != pointer { pointing = true } }

    private(set) var tab = Tab.home
    /// The title is on its way from one page to another, so the pages leave it out.
    var titleFlying = false
    /// The menu that's open on a page. A filter menu belongs to one page's filter.
    enum Menu: Equatable { case sort, filter(Int) }
    var menu: Menu? { didSet { if menu != oldValue { view?.pages.current.arrange() } } }
    var sorting: Bool { get { menu == .sort } set { menu = newValue ? .sort : nil } }
    /// Records played since the library was last read.
    @ObservationIgnored private var justPlayed: Set<String> = []
    func isPlayed(_ a: Album) -> Bool { a.played != nil || justPlayed.contains(a.id) }
    var sort: Sort { didSet { settings.set(sort.rawValue, forKey: "sort"); showAlbums(moving: true) } }
    var hidesSingles: Bool { didSet { settings.set(hidesSingles, forKey: "hidesSingles"); showAlbums(moving: true) } }
    private(set) var coverSize: CGFloat

    let art: ArtStore
    let player: Player
    let speakers: Speakers
    @ObservationIgnored weak var view: StageView?
    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private var account: Account?
    @ObservationIgnored private var words: Task<Void, Never>?
    /// The tile that Room grew out of.
    @ObservationIgnored private var origin: (shelf: Shelf, at: Int)? {
        // Its cover comes back once Room belongs to another tile, however that happened.
        didSet { if let o = oldValue, origin?.shelf !== o.shelf || origin?.at != o.at { o.shelf.away = nil } }
    }
    @ObservationIgnored private var fromBar = false

    var showsPlaying: Bool { player.song != nil && player.song?.record == reading }
    /// Black on a light record, white everywhere else.
    var barInk: Color { isOpen && face.map { colours($0).tone } == "light" ? .black : .white }
    /// With Reduce Motion on, movement becomes a short fade.
    var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Self.forcedCalm }
    private static let forcedCalm = ProcessInfo.processInfo.environment["TINYTUNES_CALM"] != nil
    var bar: BarPlace {
        let here = isOpen && player.song != nil && player.song?.record == shown
        return BarPlace(size: size, pill: player.song != nil && !here && !queueOpen, small: here || queueOpen, aside: queueOpen, speakers: !speakers.rooms.isEmpty)
    }

    init() {
        let env = ProcessInfo.processInfo.environment
        let folder = env["TINYTUNES_FOLDER"].map { URL(filePath: $0) } ?? URL.applicationSupportDirectory.appending(path: "tinytunes")
        let id = settings.string(forKey: "clientID") ?? UUID().uuidString
        settings.set(id, forKey: "clientID")
        engine = Engine(folder: folder, clientID: id)
        art = ArtStore(engine: engine)
        player = Player(engine: engine, art: art)
        speakers = Speakers(engine: engine, player: player)
        let d = settings
        sort = d.string(forKey: "sort").flatMap(Sort.init) ?? .artist
        hidesSingles = d.bool(forKey: "hidesSingles")
        similar = d.object(forKey: "similar") as? Bool ?? true
        coverSize = d.object(forKey: "covers") as? CGFloat ?? 122
        lists = Lists((try? engine.now("library")) ?? Library())
        palettes = (try? engine.now("palettes")) ?? [:]
        // A test server, so checks never touch a real account.
        if let url = env["TINYTUNES_TEST_SERVER"] {
            account = Account(token: "test", library: Server(id: "fake", name: "Test", url: url, token: "test", section: "5"))
        } else {
            account = Account.load()
        }
        player.changed = { [weak self] in self?.follow() }
        player.next = { [weak self] in self?.advance(0) }
        player.previous = { [weak self] in self?.previous() }
        player.upcoming = { [weak self] in self.flatMap { ($0.queue.first ?? $0.after.first)?.track } }
        player.heard = { [weak self, engine] t in self?.justPlayed.insert(t.album); Task { let _: Done? = try? await engine.call("heard", ["album": t.album, "track": t.id]) } }
        player.record = { [weak self] t in self?.lists.byID[t.album] }
        if account == nil { stage = .signedOut } else { Task { await refresh() } }
        paths.pathUpdateHandler = { [weak self] _ in DispatchQueue.main.async { self?.wandered() } }
        paths.start(queue: .main)
    }

    func colours(_ a: Album) -> Colours { palettes[a.id] ?? .plain }

    // MARK: Where this Mac is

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
            if trouble != nil { await refresh() } else { await locate() }
        }
    }

    /// Back in the app, perhaps after allowing it to use the network.
    func returned() {
        guard stage == .ready else { return }
        if speakers.rooms.isEmpty { speakers.find(again: false) }
        if trouble != nil { Task { await refresh() } }
    }

    /// Uses the server's home address when it's there, and one that works from outside when it isn't.
    private func locate() async {
        guard let a = account, let old = a.library, !testing, let s: Server = try? await engine.call("locate", ["account": a.token]), account?.library?.id == s.id else { return }
        guard s.url != old.url || s.token != old.token || s.others != old.others else { return }
        account?.library = s
        account?.save()
        if s.url != old.url { player.moved() }
    }

    // MARK: Plex

    func signIn() {
        nonisolated struct Pin: Decodable, Sendable { let id: Int, code: String, url: URL }
        trouble = nil
        stage = .waiting
        Task {
            do {
                let pin: Pin = try await engine.call("pin")
                NSWorkspace.shared.open(pin.url)
                let end = ContinuousClock.now + .seconds(600)
                while ContinuousClock.now < end, stage == .waiting {
                    try await Task.sleep(for: .seconds(1.5))
                    if let token: String = try await engine.call("pin_token", ["id": pin.id, "code": pin.code]) as String? {
                        account = Account(token: token, library: nil)
                        account?.save()
                        stage = .ready
                        NSApp.activate()
                        return await refresh()
                    }
                }
                if stage == .waiting { stage = .signedOut }
            } catch {
                stage = .signedOut
                trouble = "Couldn't reach Plex."
            }
        }
    }

    private func refresh() async {
        do {
            if let s = account?.library {
                let _: Done? = try await engine.call("use_server", ["server": s.sendable])
                do { let _: Done? = try await engine.call("sync") } catch {
                    await locate()
                    do { let _: Done? = try await engine.call("sync") } catch { try await find() }
                }
            } else { try await find() }
            trouble = nil
            lists = Lists(try await engine.call("library"))
            if !isOpen, shown == nil { fill() }
            let _: Int = try await engine.call("prepare_covers")
            palettes = try await engine.call("palettes")
            view?.recolour()
            if !isOpen, shown == nil { fill() }
        } catch let e as EngineError where e.code == "signed-out" && !testing {
            Account.forget()
            account = nil
            stage = .signedOut
        } catch {
            trouble = (error as? EngineError)?.code == "no-server" ? "There's no server with music on this account." : "Can't reach your Plex server."
        }
    }

    private func find() async throws {
        // Checks never touch the real account.
        guard let token = account?.token, !testing else { throw EngineError(code: "unreachable") }
        let s: Server = try await engine.call("find_server", ["account": token])
        account?.library = s
        account?.save()
        // Only plex.tv can end a sign-in. A server that says no is just out of reach.
        do { let _: Done? = try await engine.call("sync") } catch { throw EngineError(code: "unreachable") }
    }

    // MARK: Pages

    /// Puts everything on the tabs. An opened collection or artist stays as it is until it's opened again.
    func fill() {
        guard let v = view else { return }
        v.queue.isHidden = stage != .ready
        showHome()
        showAlbums()
        let p = lists.playlists(), c = lists.collections()
        (v.pages.tabs[.playlists] as? GridPage)?.show(p, count: p.count)
        (v.pages.tabs[.collections] as? GridPage)?.show(c, count: c.count)
        v.pages.warm()
    }

    private func showAlbums(moving: Bool = false) {
        guard let p = view?.pages.tabs[.albums] as? GridPage else { return }
        let e = lists.albums(sort, hidesSingles: hidesSingles)
        p.show(e, count: e.count, moving: moving)
    }

    /// Home only changes while you're not looking at it, so nothing moves under your pointer.
    private func showHome() {
        let now: [String: Any] = player.song.map { ["playing": $0.album.id] } ?? [:]
        guard let p = view?.pages.tabs[.home] as? HomePage, let h: HomeList = try? engine.now("home", now) else { return }
        let l = lists.home(h)
        p.show(l.again, l.new)
    }

    func go(to t: Tab) {
        guard stage == .ready, let v = view else { return }
        endSearch()
        if queueOpen { showQueue(false); if t == tab || isOpen { return } }
        if menu != nil { menu = nil }
        if isOpen {
            if t != tab { change(t) }
            return close()
        }
        t == tab ? v.pages.go(t) : change(t)
    }

    private func change(_ t: Tab) {
        if t == .home { showHome() }
        tab = t
        origin = nil
        view?.pages.go(t)
    }

    /// A click or Return on a tile.
    func go(_ s: Shelf, _ i: Int) {
        guard let v = view, !isOpen, s.entries.indices.contains(i) else { return }
        if menu != nil { menu = nil }
        let e = s.entries[i]
        switch e.go {
        case .record(let r):
            let p = v.pages.current
            origin = (s, i)
            fromBar = false
            let plate = e.look == .hero ? p.convert(s.rect(i), from: s) : nil
            open(r, first: e.covers[0], from: p.place(s, i), plate: plate, radius: e.look == .hero ? 16 : e.look == .mosaic && e.covers.count > 3 ? 0 : coverCorner)
            s.away = i
        case .collection(let c): push(c.title, lists.inside(c), from: (s, i))
        case .artist(let a): push(a, lists.by(a), from: (s, i))
        }
    }

    private func push(_ title: String, _ e: [Entry], from: (Shelf, Int)?) {
        view?.pages.push(Heading(title: title, back: { [weak self] in self?.back() }, play: { [weak self] in self?.playPage() }), e, from: from)
    }

    func back() { if view?.pages.isDeep == true { view?.pages.back() } }

    /// Every record by an artist. From Room, the cover shrinks into its place among them.
    func openArtist(_ name: String) {
        openPage(name, lists.by(name))
    }

    private func openPage(_ title: String, _ e: [Entry]) {
        guard !e.isEmpty else { return }
        push(title, e, from: nil)
        origin = nil
        fromBar = false
        close()
    }

    func zoom(_ by: Int) {
        guard tab != .home, !isOpen else { return }
        let steps: [CGFloat] = [86, 104, 122, 150, 190, 240], i = steps.firstIndex(of: coverSize) ?? 2
        coverSize = steps[min(max(i + by, 0), steps.count - 1)]
        settings.set(coverSize, forKey: "covers")
        view?.pages.resize(coverSize)
    }

    // MARK: Room

    private func open(_ r: Record, first: Album, from rect: CGRect, plate: CGRect?, radius: CGFloat) {
        let song = player.song?.record == r ? player.song : nil
        let f = song?.album ?? first
        // The cover sets off before anything else hears about it, so redrawing the bar can't hold it up.
        view?.open(first, to: f, from: rect, plate: plate ?? rect, radius: radius)
        shown = r
        face = f
        hushed = true
        isOpen = true
        view?.queue.restyle()
        read(after: 0.03)
    }

    func openPlaying() {
        guard let s = player.song else { return }
        if isOpen {
            // From another record, the playing one slides in over it.
            origin = nil
            fromBar = true
            if face != s.album { view?.change(to: s.album, side: 1) }
            shown = s.record
            face = s.album
            hushed = true
            return read(after: 0.11)
        }
        origin = nil
        fromBar = true
        let b = bar
        open(s.record, first: s.album, from: b.cover, plate: b.pillFrame, radius: 29)
    }

    func close() {
        guard let v = view, let r = shown, let f = face, isOpen else { return }
        if queueOpen { showQueue(false) }
        isOpen = false
        v.queue.restyle()
        let done = { [weak self] in
            guard let self else { return }
            self.words?.cancel()
            self.origin = nil
            self.shown = nil
            self.reading = nil
            self.face = nil
            self.tracks = []
        }
        if origin == nil, !fromBar { origin = v.pages.current.find(r) }
        if let (s, i) = origin, s.entries.indices.contains(i) {
            let e = s.entries[i], to = v.pages.current.reveal(s, i)
            if s.selected != nil { s.selected = i }
            s.away = i
            let plate = e.look == .hero ? v.pages.current.convert(s.rect(i), from: s) : to
            v.close(to: to, plate: plate, radius: e.look == .hero ? 16 : e.look == .mosaic && e.covers.count > 3 ? 0 : coverCorner, as: e.covers[0], was: f, done: done)
        } else if player.song?.record == r {
            let b = bar
            v.close(to: b.cover, plate: b.pillFrame, radius: 29, as: f, was: f, done: done)
        } else { v.vanish(done: done) }
    }

    /// The neighbouring record on the page you came from.
    func step(_ by: Int) {
        guard isOpen, !queueOpen, let v = view, let r = shown else { return }
        guard let (s, i) = origin ?? v.pages.current.find(r) else { return }
        var j = i + by
        while s.entries.indices.contains(j), s.entries[j].look == .stack { j += by }
        guard s.entries.indices.contains(j), case .record(let to) = s.entries[j].go else { return }
        origin = (s, j)
        fromBar = false
        let f = player.song?.record == to ? player.song!.album : s.entries[j].covers[0]
        if f != face { v.change(to: f, side: CGFloat(by.signum())) }
        shown = to
        face = f
        if !hushed { hushed = true }
        read(after: 0.11)
    }

    /// Building the words takes longer than a frame, so the cover sets off first. Holding an arrow key builds them once, at the end.
    private func read(after: Double) {
        words?.cancel()
        words = Task {
            try? await Task.sleep(for: .seconds(after * slow))
            if !Task.isCancelled { readNow() }
        }
    }

    private func readNow() {
        words?.cancel()
        guard let r = shown, reading != r || hushed else { return }
        reading = r
        hushed = false
        tracks = songs(r)
        pick = player.song?.record == r ? player.song!.index : min(r.start, max(0, tracks.count - 1))
        // A playlist can start with a song from an album that isn't first in its picture.
        look(1)
    }

    func songs(_ r: Record) -> [Track] {
        (try? r.kind == .playlist ? engine.now("playlist_tracks", ["id": r.id]) : engine.now("tracks", ["albums": r.albums])) ?? []
    }

    /// Room wears the cover of the song it's on.
    private func look(_ side: CGFloat) {
        guard isOpen, tracks.indices.contains(pick), let a = lists.byID[tracks[pick].album], a != face else { return }
        view?.change(to: a, side: side)
        face = a
    }

    func choose(_ i: Int) {
        guard tracks.indices.contains(i), i != pick else { return }
        let side: CGFloat = i > pick ? 1 : -1
        pick = i
        look(side)
    }

    func play(_ i: Int? = nil) {
        readNow()
        guard let r = shown, !tracks.isEmpty else { return }
        begin([r], at: i ?? pick)
    }

    /// Plays without opening it. After the first record, the rest follow.
    func start(_ l: [Record]) {
        guard let r = l.first else { return }
        begin(l, at: r.start)
    }

    /// Plays a song, then the rest of what it's in. Songs you added yourself stay, after those.
    private func begin(_ l: [Record], at i: Int) {
        let all = l.flatMap(waiting), at = min(i, max(0, all.count - 1))
        guard all.indices.contains(at) else { return }
        leave(for: all[at])
        queue = Array(all[(at + 1)...]) + queue.filter(\.mine)
        withAnimation(.snappy46) { player.play(all[at]) }
    }

    /// Everything the page shows, so with filters on, only what's left.
    private func playPage() { start(view?.pages.current.shelves.first?.entries.compactMap(\.covers.first).map { Lists.record($0) } ?? []) }

    func start(_ g: Go) { start(records(g)) }

    private func records(_ g: Go) -> [Record] {
        switch g {
        case .record(let r): [r]
        case .collection(let c): lists.inside(c).compactMap(\.covers.first).map { Lists.record($0) }
        case .artist(let a): lists.by(a).compactMap(\.covers.first).map { Lists.record($0) }
        }
    }

    /// The player moved to another song, by itself or because you asked, or it stopped.
    private func follow() {
        let was = nowRecord, from = flying
        nowRecord = player.song?.record
        flying = nil
        lookAhead()
        view?.queue.sync()
        guard isOpen, let s = player.song else { return }
        if s.record == shown {
            guard s.record == reading else { return }
            pick = s.index
            return look(player.forward ? 1 : -1)
        }
        // Room was on the last record, so it goes along to the next one.
        guard was == shown else { return }
        origin = nil
        fromBar = false
        if s.album != face { view?.change(to: s.album, side: 1, flying: from) }
        shown = s.record
        face = s.album
        hushed = true
        read(after: 0.11)
    }

    // MARK: Queue

    func showQueue(_ on: Bool) {
        guard on != queueOpen, stage == .ready, let v = view else { return }
        if on { endSearch() }
        speakers.show(false)
        if menu != nil { menu = nil }
        v.queue.toggle(on)
        queueOpen = on
    }

    /// A record's or a playlist's songs, ready to queue.
    private func waiting(_ r: Record) -> [Queued] {
        songs(r).enumerated().compactMap { i, t in
            guard let a = lists.byID[t.album] else { return nil }
            queued += 1
            return Queued(id: queued, record: r, track: t, index: i, album: a)
        }
    }

    /// Adds songs to the end, or right after what's playing. The cover drops into the button.
    private func add(_ l: [Queued], next: Bool = false, from: CGRect?) {
        guard let v = view, let first = l.first else { return }
        let l = l.map { var q = $0; q.mine = true; return q }
        if next { queue = l + queue } else { queue += l }
        v.queue.landed(after: from == nil ? 0 : 0.3)
        v.queue.sync(arriving: Set(l.map(\.id)))
        if let from { v.queue.fly(first.album, from: from, to: v.queue.landing(first.id), sharp: false) }
        lookAhead()
        player.prepare()
    }

    func enqueue(_ s: Shelf, _ i: Int, next: Bool = false) {
        guard let page = view?.pages.current, s.entries.indices.contains(i) else { return }
        add(records(s.entries[i].go).flatMap(waiting), next: next, from: page.place(s, i))
    }

    func enqueue(song i: Int, next: Bool = false) {
        guard tracks.indices.contains(i), let r = reading else { return }
        let c = RoomPlace(size).cover
        add(waiting(r).filter { $0.index == i }, next: next, from: queueOpen ? nil : CGRect(x: c.minX, y: c.minY, width: c.width / 3, height: c.width / 3))
    }

    /// For the checks: the titles after a record's first song.
    func tracksAfter(_ a: Album) -> [String] { waiting(Lists.record(a)).dropFirst().map(\.track.title) }

    private func changed() {
        lookAhead()
        view?.queue.sync()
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
        flying = view?.queue.spot(q.id)
        queue = Array(played[(i + 1)...]) + (player.song.map { [$0] } ?? []) + queue
        played.removeSubrange(i...)
        return q
    }

    /// What Previous plays: the song before on the same record, or else the last one played.
    private func previous() -> Queued? {
        if let s = player.song, !s.mine, s.index > 0, played.last?.record != s.record, let q = waiting(s.record).last(where: { $0.index < s.index }) {
            queue.insert(s, at: 0)
            return q
        }
        return rewind(played.count - 1)
    }

    private func advance(_ i: Int) -> Queued? {
        // Skipping again before the server has answered still gets something, from what's saved.
        if similar, queue.isEmpty, after.isEmpty, let s = lastAlbum {
            looking?.cancel()
            follow(with: (try? engine.now("similar", ["album": s, "not": taken, "ask": false])) ?? nil)
        }
        let l = queue + after
        guard l.indices.contains(i) else { leave(); return nil }
        flying = view?.queue.spot(l[i].id)
        leave()
        if i < queue.count { queue.removeFirst(i + 1) } else {
            queue = Array(l[(i + 1)...])
            after = []
            seed = nil
        }
        return l[i]
    }

    /// The album at the end of the queue, which is what the next one should sound like.
    private var lastAlbum: String? { (queue.last ?? player.song)?.album.id }

    private var taken: [String] { Array(Set((played + queue + (player.song.map { [$0] } ?? [])).map(\.album.id)).union(passed)) }

    /// Finds what follows as soon as the end of the queue changes, long before it's needed.
    private func lookAhead() {
        let s = similar ? lastAlbum : nil
        guard s != seed || (after.first.map { a in queue.contains { $0.album.id == a.album.id } || player.song?.album.id == a.album.id } ?? false) else { return }
        seed = s
        looking?.cancel()
        guard let s else { after = []; return }
        looking = Task {
            let id: String? = try? await engine.call("similar", ["album": s, "not": taken, "ask": true]) as String?
            guard !Task.isCancelled else { return }
            let turn = turning
            // The new cover is there before the old one turns over, unless it's slow to come.
            if turn, let a = id.flatMap({ lists.byID[$0] }), art.ready(a, ArtStore.small) == nil {
                let loading = Task { _ = await art.load(a, ArtStore.small) }
                await withTaskGroup(of: Void.self) { g in
                    g.addTask { await loading.value }
                    g.addTask { try? await Task.sleep(for: .milliseconds(300)) }
                    await g.next()
                    g.cancelAll()
                    loading.cancel()
                }
                guard !Task.isCancelled else { return }
            }
            turning = false
            follow(with: id)
            view?.queue.sync(arriving: Set(after.map(\.id)), turning: turn)
            player.prepare()
        }
    }

    private func follow(with id: String?) { after = id.flatMap { lists.byID[$0] }.map { waiting(Lists.record($0)) } ?? [] }

    /// Finds something else that's similar.
    func refresh() {
        if let a = after.first { passed.insert(a.album.id) }
        turning = true
        seed = nil
        lookAhead()
    }

    func toggleSimilar() {
        similar.toggle()
        settings.set(similar, forKey: "similar")
        lookAhead()
        // Off, its songs roll away. On, they roll in once they're found.
        turning = similar
        view?.queue.sync(turning: !similar)
        player.prepare()
    }

    func skip(_ by: Int) { withAnimation(.snappy46) { player.skip(by) } }

    // MARK: Keys

    func key(_ e: NSEvent) -> Bool {
        guard stage == .ready, let page = view?.pages.current else { return false }
        let m = e.modifierFlags.intersection([.command, .control, .option]), room = isOpen
        if searching { return searchKey(e, m) }
        if speakers.open, m.isEmpty {
            switch e.keyCode {
            case 53, 48: speakers.show(false)
            case 125, 126: speakers.choose(e.keyCode == 125 ? 1 : -1)
            case 123, 124: speakers.louder(e.keyCode == 124 ? 0.04 : -0.04)
            case 36: speakers.press()
            case 24, 69: speakers.extra(by: .join)
            case 27, 78: speakers.extra(by: .part)
            case 49: toggle()
            default: return type(e)
            }
            return true
        }
        if m == .command, e.keyCode == 36, !room, !queueOpen {
            for s in page.shelves { if let i = s.selected { start(s.entries[i].go) } }
            return true
        }
        // Command with the plain = key, so making covers larger doesn't need Shift.
        if m == .command, e.keyCode == 24 { zoom(1); return true }
        guard m.isEmpty else { return false }
        let shift = e.modifierFlags.contains(.shift)
        if queueOpen, let q = view?.queue {
            switch e.keyCode {
            case 53, 48: showQueue(false)
            case 36: jump(q.chosen)
            case 51, 117: q.remove()
            case 125, 126: shift ? q.nudge(e.keyCode == 125 ? 1 : -1) : q.choose(q.chosen + (e.keyCode == 125 ? 1 : -1))
            case 123, 124: break
            case 49: toggle()
            default: return type(e)
            }
            return true
        }
        switch e.keyCode {
        case 48: showQueue(true)
        case 36 where shift && room: enqueue(song: pick)
        case 36 where shift: for s in page.shelves { if let i = s.selected { enqueue(s, page.shown(s, i)) } }
        case 53:
            if menu != nil { menu = nil } else if room { close() } else if view?.pages.isDeep == true { back() } else { for s in page.shelves { s.selected = nil } }
        case 36 where room:
            readNow()
            showsPlaying && pick == player.song?.index ? toggle() : play()
        case 36: page.activate()
        case 49: player.song == nil && room ? play() : toggle()
        case 123 where room, 124 where room: step(e.keyCode == 123 ? -1 : 1)
        case 125 where room, 126 where room: choose(pick + (e.keyCode == 126 ? -1 : 1))
        case 123: page.move(-1, 0)
        case 124: page.move(1, 0)
        case 125: page.move(0, 1)
        case 126: page.move(0, -1)
        default: return type(e)
        }
        return true
    }

    // MARK: Search

    /// Letters typed anywhere start a search.
    private func type(_ e: NSEvent) -> Bool {
        guard let c = e.characters, !c.isEmpty, c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }) else { return false }
        find((searching ? query : "") + c)
        return true
    }

    private func searchKey(_ e: NSEvent, _ m: NSEvent.ModifierFlags) -> Bool {
        switch e.keyCode {
        case 53: endSearch()
        case 36, 76: pick(chosen, e.modifierFlags)
        case 125: chosen = min(chosen + 1, max(0, hits.count - 1))
        case 126: chosen = max(0, chosen - 1)
        case 51 where m == .command: endSearch()
        case 51 where m == .option:
            let w = query.trimmingCharacters(in: .whitespaces)
            find(String(w[..<(w.lastIndex(of: " ").map { w.index(after: $0) } ?? w.startIndex)]))
        case 51: find(String(query.dropLast()))
        case 48, 123, 124: break
        case 9 where m == .command: if let t = NSPasteboard.general.string(forType: .string) { find(query + t.prefix(100).split(whereSeparator: \.isNewline).joined(separator: " ")) }
        default: return m.subtracting(.option).isEmpty && type(e)
        }
        return true
    }

    private func find(_ text: String) {
        guard text.contains(where: { !$0.isWhitespace }) else { return endSearch() }
        hits = (try? engine.now("search", ["text": text, "limit": SearchPlace(size: size).rows])) ?? []
        query = text
        chosen = 0
        guard !searching else { return }
        searching = true
        if menu != nil { menu = nil }
        speakers.show(false)
        if queueOpen { showQueue(false) }
        view?.search.show(true)
    }

    func endSearch() {
        guard searching else { return }
        searching = false
        view?.search.show(false)
    }

    func pick(_ i: Int, _ f: NSEvent.ModifierFlags) {
        guard searching, hits.indices.contains(i) else { return }
        let h = hits[i], from = SearchPlace(size: size).cover(i)
        guard let a = lists.byID[h.album] else { return }
        endSearch()
        var r = Lists.record(a), song: Int?
        switch h.kind {
        case .artist: return openArtist(h.source)
        case .collection:
            guard let c = lists.library.collections.first(where: { $0.id == h.source }) else { return }
            return openPage(c.title, lists.inside(c))
        case .playlist:
            guard let p = lists.library.playlists.first(where: { $0.id == h.source }) else { return }
            r = lists.record(p)
        case .record: break
        case .song: song = h.n
        }
        if f.contains(.shift) {
            return add(waiting(r).filter { song == nil || $0.index == song }, from: from)
        }
        if song == nil, f.contains(.command) { return start([r]) }
        if !isOpen {
            origin = nil
            fromBar = false
            open(r, first: a, from: from, plate: from, radius: coverCorner)
        } else if shown != r {
            origin = nil
            fromBar = false
            if a != face { view?.change(to: a, side: 1, flying: from) }
            shown = r
            face = a
            hushed = true
            read(after: 0.11)
        }
        if let song { begin([r], at: song) }
    }

    /// With nothing playing, Play starts the queue, or goes back to the last song.
    func toggle() {
        if player.song != nil { return withAnimation(.snappy46) { player.toggle() } }
        jump(queue.isEmpty && after.isEmpty ? played.count - 1 : played.count)
    }

    @ObservationIgnored private var swipe: CGFloat?
    /// Two fingers to the right goes back, from Room or from an opened page.
    func scrolled(_ e: NSEvent) {
        if e.phase == .began { swipe = !queueOpen && !searching && (isOpen || view?.pages.isDeep == true) && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? 0 : nil }
        guard let s = swipe, e.momentumPhase.isEmpty else { return }
        swipe = s + e.scrollingDeltaX
        if swipe! > 70 { swipe = nil; isOpen ? close() : back() }
    }
}
