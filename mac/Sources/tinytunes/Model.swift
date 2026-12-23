import AppKit
import Observation
import SwiftUI

/// The Mac app: its window, pages, keys and pointer, on top of the shared `Music`.
@Observable final class Model: Music {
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

    private(set) var queueOpen = false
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
    /// The menu that's open on a page. A filter menu belongs to one page's filter, and so does an artist's sort menu.
    enum Menu: Equatable { case sort, filter(Int), records(Int) }
    var menu: Menu? { didSet { if menu != oldValue { view?.pages.current.arrange() } } }
    var sorting: Bool { get { menu == .sort } set { menu = newValue ? .sort : nil } }
    var sort: Sort { didSet { settings.set(sort.rawValue, forKey: "sort"); show(.albums, moving: true) } }
    /// How the lists besides Albums are ordered.
    private var orders: [Tab: Sort]
    func order(_ t: Tab) -> Sort { t == .albums ? sort : orders[t] ?? .artist }
    func order(_ t: Tab, by s: Sort) {
        if t == .albums { return sort = s }
        orders[t] = s
        settings.set(s.rawValue, forKey: "\(t)Sort")
        show(t, moving: true)
    }
    private(set) var coverSize: CGFloat

    @ObservationIgnored weak var view: StageView?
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
    static var forcedCalm = ProcessInfo.processInfo.environment["TINYTUNES_CALM"] != nil

    override init() {
        sort = settings.string(forKey: "sort").flatMap(Sort.init) ?? .artist
        orders = Dictionary(uniqueKeysWithValues: [Tab.artists, .playlists, .collections].map { t in (t, settings.string(forKey: "\(t)Sort").flatMap(Sort.init) ?? (t == .playlists ? .played : .artist)) })
        coverSize = settings.object(forKey: "covers") as? CGFloat ?? 122
        super.init()
    }

    override func staged() {
        view?.queue.isHidden = stage != .ready
        greet()
    }

    /// What you see until there's a library.
    @ObservationIgnored private(set) var welcomeView: WelcomeView?
    private func greet() {
        guard stage != .ready, let v = view else { return }
        let w = welcomeView ?? WelcomeView(model: self)
        welcomeView = w
        guard w.superview !== v else { return }
        w.frame = v.bounds
        w.autoresizingMask = [.width, .height]
        v.addSubview(w)
    }
    func welcomed(_ w: WelcomeView) { if welcomeView === w { welcomeView = nil } }
    override func poured() async { await welcomeView?.poured() }
    /// How often Plex's page was opened. Checks only count it.
    @ObservationIgnored private(set) var asked = 0
    override func showSignIn(_ page: URL) {
        asked += 1
        if settings === UserDefaults.standard { NSWorkspace.shared.open(page) }
    }
    override func signedIn() { NSApp.activate() }
    override func filled() { if !isOpen, shown == nil { fill() } }
    override func likesChanged() {
        guard let v = view else { return }
        (NSApp.delegate as? Delegate)?.retab()
        leaveMissingTab()
        show(.playlists)
        if !tabs.contains(.playlists) { (v.pages.tabs[.home] as? HomePage)?.show(rows) }
        // The first one or the last moves every other playlist along by a place.
        guard isOpen, let r = shown, let o = origin else { return }
        origin = v.pages.current.find(r)
        if let n = origin, n.shelf === o.shelf { n.shelf.away = n.at }
    }
    /// Command-L likes what's playing.
    func likePlaying() { player.song.map { like($0.track) } }

    /// The covers of a few albums from every library, for Settings.
    @ObservationIgnored private(set) lazy var piles = Piles(engine: engine)
    @ObservationIgnored private(set) var flight: Flight?
    @ObservationIgnored private var departure: Flight.Departure?

    override func leaving(for s: Shelfmark) {
        guard !calm, let v = view, let w = v.window, w.isVisible, !w.isMiniaturized, let from = SettingsWindow.open, from.isVisible else { return }
        let page = v.pages.current
        departure = .init(loose: v.loose(), title: isOpen || v.pages.isDeep ? nil : page.title, from: shelfmark, to: s, cards: piles.cards[s] ?? [])
        from.parentFrame = w.frame
        piles.flying = Set([shelfmark, s].compactMap(\.self))
    }

    override func renamed() { (view?.pages.tabs[.home] as? HomePage)?.arrange() }

    override func settled() async {
        await welcomeView?.finished()
        await flight?.finished()
        SettingsWindow.open?.close()
    }

    /// Starts again on Home, with nothing left of the last library.
    override func switched() {
        words?.cancel()
        (shown, reading, face, tracks, pick) = (nil, nil, nil, [], 0)
        (isOpen, hushed, queueOpen, searching, query, hits) = (false, false, false, false, "", [])
        (nowRecord, flying, fromBar, titleFlying) = (nil, nil, false, false)
        speakers.show(false)
        menu = nil
        origin = nil
        tab = .home
        guard let w = view?.window, let old = view else { return }
        // All at once, or the new page shows for a moment before its covers have been dealt.
        CATransaction.begin()
        defer { CATransaction.commit() }
        let v = StageView(model: self)
        view = v
        v.frame = old.frame
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        fill()
        if stage == .ready, let g = welcomeView, let home = v.pages.current as? HomePage {
            v.addSubview(g)
            return g.land(on: home)
        }
        if let d = departure, let s = SettingsWindow.open, let home = v.pages.current as? HomePage {
            departure = nil
            return fly(d, from: old, to: v, home, w, s)
        }
        if SettingsWindow.open != nil { v.veil.show(true, moving: false) }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fillMode = .backwards
        a.fromValue = 0
        a.duration = 0.25 * slow
        v.layer?.add(a, forKey: "arrive")
    }
    private func fly(_ d: Flight.Departure, from old: StageView, to v: StageView, _ home: HomePage, _ w: NSWindow, _ s: SettingsWindow) {
        // What was on screen fades out, still soft, while its covers come into focus above it.
        v.addSubview(old)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.14 * slow; old.animator().alphaValue = 0 }) { old.removeFromSuperview() }
        if d.title?.text != home.title?.text { v.pages.flight.go(from: d.title, to: home.title) }
        home.arriving = true
        let f = Flight(main: w, settings: s) { [weak self] in
            home.dealt.forEach { $0.land() }
            home.arriving = false
            self?.flight = nil
        }
        flight = f
        f.go(d, seats: home.dealt.enumerated().flatMap { n, s in s.seats(in: home, row: n) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.68 * slow) { home.arriving = false }
        if w.isVisible, s.isKeyWindow { w.makeKey() }
    }

    override func recoloured() { view?.recolour() }
    override func queueChanged(arriving: Set<Int> = [], turning: Bool = false) { view?.queue.sync(arriving: arriving, turning: turning) }
    override func leaving(_ id: Int) { flying = view?.queue.spot(id) }

    var bar: BarPlace {
        let here = isOpen && player.song != nil && player.song?.record == shown
        return BarPlace(size: size, count: tabs.count, pill: player.song != nil && !here, small: here, speakers: !speakers.rooms.isEmpty)
    }

    // MARK: Pages

    /// Puts everything on the tabs. An opened collection or artist stays as it is until it's opened again.
    func fill() {
        guard let v = view else { return }
        v.queue.isHidden = stage != .ready
        greet()
        (NSApp.delegate as? Delegate)?.retab()
        leaveMissingTab()
        showHome()
        for t in Tab.allCases where t != .home { show(t) }
        v.pages.warm()
    }

    private func entries(_ t: Tab) -> [Entry] {
        switch t {
        case .home: []
        case .albums: lists.albums(sort)
        case .artists: lists.artists(order(t))
        case .playlists: lists.playlists(order(t), heard: heardPlaylists)
        case .collections: lists.collections(order(t))
        }
    }

    /// Fills a list's tab, and the same list opened from Home.
    private func show(_ t: Tab, moving: Bool = false) {
        let e = entries(t)
        for p in view?.pages.lists(t) ?? [] { p.show(e, count: e.count, moving: moving) }
    }

    override func retabbed() {
        (NSApp.delegate as? Delegate)?.retab()
        guard let v = view else { return }
        leaveMissingTab()
        (v.pages.tabs[.home] as? HomePage)?.show(rows)
        v.pages.warm()
    }

    private func leaveMissingTab() {
        guard !tabs.contains(tab) else { return }
        let was = tab
        change(.home)
        view?.pages.clear(was)
    }

    /// A list without a tab, over Home.
    private func open(list t: Tab) {
        if queueOpen { showQueue(false) }
        if menu != nil { menu = nil }
        if tab != .home { change(.home) }
        openPage {
            guard let v = view, (v.pages.current as? GridPage)?.list != t else { return }
            v.pages.push(t, entries(t)) { [weak self] in self?.back() }
        }
    }

    /// Home changes when you go to it, and after the library was read again. It doesn't follow each song, so nothing moves under your pointer.
    private func showHome() {
        let now: [String: Any] = player.song.map { ["playing": $0.album.id] } ?? [:]
        guard let p = view?.pages.tabs[.home] as? HomePage, let h: HomeList = try? engine.now("home", now) else { return }
        let l = lists.home(h)
        p.show(l.again, l.new, rows)
    }

    /// The lists without a tab, for Home: the latest you played, then by name.
    private var rows: [(Tab, [Entry])] {
        filledTabs.filter { !tabs.contains($0) }.map { t in
            let l = switch t {
            case .artists: lists.artists(.played)
            case .playlists: lists.playlists(.played, heard: heardPlaylists)
            case .collections: lists.collections(.played)
            default: entries(t)
            }
            return (t, Array(l.prefix(20)))
        }
    }

    func go(to t: Tab) {
        guard stage == .ready, filledTabs.contains(t), let v = view else { return }
        endSearch()
        guard tabs.contains(t) else { return open(list: t) }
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
        // One you've just played has moved to the front.
        if t == .playlists, order(t) == .played { show(t) }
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
            open(r, first: e.covers[0], four: e.four, from: p.picture(s, i), plate: plate, radius: e.look == .hero ? 16 : coverCorner)
            s.away = i
        case .collection(let c): push(c.title, lists.inside(c), from: (s, i))
        case .artist(let a) where e.look == .face:
            let p = v.pages.current
            guard let f = p.face(a) else { return push(artist: a, from: nil) }
            fetch(a)
            push(artist: a, from: nil, face: f)
        case .artist(let a): push(artist: a, from: (s, i))
        }
    }

    private func push(_ title: String, _ e: [Entry], from: (Shelf, Int)?) {
        view?.pages.push(Heading(title: title, back: { [weak self] in self?.back() }), e, from: from)
    }

    private func push(artist name: String, from: (Shelf, Int)?, face: CGImage? = nil) {
        view?.pages.push(artist: name, lists.by(name), from: from, face: face, back: { [weak self] in self?.back() }, play: { [weak self] in self?.playPage() })
    }

    func back() { if view?.pages.isDeep == true { view?.pages.back() } }

    /// An artist's page, from Room, search or another artist. One that's already there under Room is only uncovered.
    func openArtist(_ name: String, face: CGImage? = nil) {
        guard !lists.by(name).isEmpty else { return }
        openPage { if face != nil || (view?.pages.current as? ArtistPage)?.name != name { push(artist: name, from: nil, face: face) } }
    }

    /// Starts on the picture for the top of an artist's page.
    func fetch(_ name: String) {
        let newest = lists.by(name).first?.covers.first, colours = newest.map(colours) ?? .plain
        Task { [engine, art] in
            if let a: Artist = try? engine.now("artist", ["name": name, "ask": false]) { _ = await art.backdrop(a, newest: newest, colours) }
        }
    }

    private func openPage(_ show: () -> Void) {
        show()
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

    private func open(_ r: Record, first: Album, four: [Album] = [], from rect: CGRect, plate: CGRect?, radius: CGFloat) {
        let song = player.song?.record == r ? player.song : nil
        let f = song?.album ?? inside(r) ?? first
        // The cover sets off before anything else hears about it, so redrawing the bar can't hold it up.
        view?.open(first, four: four, to: f, from: rect, plate: plate ?? rect, radius: radius)
        shown = r
        face = f
        hushed = true
        isOpen = true
        view?.queue.restyle()
        read(after: 0.03)
    }

    /// Liked Songs has a picture of its own, so Room starts on its first song's cover.
    private func inside(_ r: Record) -> Album? { r.isLiked ? r.albums.first.flatMap { lists.byID[$0] } : nil }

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
            v.close(to: to, plate: plate, radius: e.look == .hero ? 16 : coverCorner, as: e.covers[0], four: e.four, was: f, done: done)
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
        let f = player.song?.record == to ? player.song!.album : inside(to) ?? s.entries[j].covers[0]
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
        pick = player.song?.record == r ? row(player.song!, in: tracks) : min(r.start, max(0, tracks.count - 1))
        // A playlist can start with a song from an album that isn't first in its picture.
        look(1)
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
        let i = min(max(0, i ?? pick), tracks.count - 1), (from, at) = place(tracks[i], i, in: r)
        // Room goes along to the album, whatever was playing.
        if from != r { nowRecord = r }
        begin([from], at: at)
    }

    /// Everything the page shows, so with filters on, only what's left.
    private func playPage() { start(view?.pages.current.shelves.first?.entries.compactMap(\.covers.first).map { Lists.record($0) } ?? []) }

    /// Plays one song, then the rest of its record.
    func play(_ t: Track) {
        guard let (r, i) = home(of: t) else { return }
        begin([r], at: i)
    }

    func enqueue(_ t: Track, next: Bool = false) {
        guard let (r, i) = home(of: t) else { return }
        add(waiting(r).filter { $0.index == i }, next: next, from: nil)
    }

    private func home(of t: Track) -> (Record, Int)? {
        guard let a = lists.byID[t.album] else { return nil }
        let r = Lists.record(a)
        return songs(r).firstIndex { $0.id == t.id }.map { (r, $0) }
    }

    override func follow() {
        let was = nowRecord, from = flying
        nowRecord = player.song?.record
        flying = nil
        super.follow()
        guard isOpen, let s = player.song else { return }
        if s.record == shown {
            guard s.record == reading else { return }
            pick = row(s, in: tracks)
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
        let (from, at) = place(tracks[i], i, in: r)
        add(waiting(from).filter { $0.index == at }, next: next, from: queueOpen ? nil : CGRect(x: c.minX, y: c.minY, width: c.width / 3, height: c.width / 3))
    }

    // MARK: Keys

    func key(_ e: NSEvent) -> Bool {
        if let w = welcomeView { return w.key(e) }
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
            showsPlaying && pick == row(player.song!, in: tracks) ? toggle() : play()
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
        guard let a = lists.cover(h) else { return }
        endSearch()
        var r = Lists.record(a), song: Int?
        switch h.kind {
        case .artist: return openArtist(h.source)
        case .collection:
            guard let c = lists.library.collections.first(where: { $0.id == h.source }) else { return }
            let e = lists.inside(c)
            guard !e.isEmpty else { return }
            return openPage { push(c.title, e, from: nil) }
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
            let f = inside(r) ?? a
            if f != face { view?.change(to: f, side: 1, flying: from) }
            shown = r
            face = f
            hushed = true
            read(after: 0.11)
        }
        if let song { begin([r], at: song) }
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
