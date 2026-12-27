import AppKit
import Observation
import SwiftUI

@Observable final class Model: Portable {
    private(set) var shown: Record?
    private(set) var isOpen = false
    /// The record the words are about. It follows `shown` a moment later, while the words are hidden.
    private(set) var reading: Record?
    private(set) var hushed = false
    private(set) var tracks: [Track] = []
    /// One for each row, because a playlist can have a song twice, and rows move.
    private(set) var keys: [Int] = []
    /// The album whose cover and colours fill Room. In a playlist it changes with the song.
    private(set) var face: Album?
    /// Whose colours the list of songs is in. It lags behind `face`, so a list on its way out keeps its own.
    private(set) var lead: Album?
    private(set) var pick = 0
    var size = CGSize(width: 1100, height: 740)

    private(set) var queueOpen = false
    @ObservationIgnored private var nowRecord: Record?
    @ObservationIgnored private var flying: CGRect?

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
    var titleFlying = false
    enum Menu: Equatable { case sort, filter(Int), records(Int) }
    var menu: Menu? { didSet { if menu != oldValue { view?.pages.current.arrange() } } }
    var sorting: Bool { get { menu == .sort } set { menu = newValue ? .sort : nil } }
    var sort: Sort { didSet { settings.set(sort.rawValue, forKey: "sort"); show(.albums, moving: true) } }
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
    @ObservationIgnored let updates = Updates()
    @ObservationIgnored private var words: Task<Void, Never>?
    @ObservationIgnored private var origin: (shelf: Shelf, at: Int)? {
        // Its cover comes back once Room belongs to another tile, however that happened.
        didSet { if let o = oldValue, origin?.shelf !== o.shelf || origin?.at != o.at { o.shelf.away = nil } }
    }
    @ObservationIgnored private var fromBar = false

    var showsPlaying: Bool { player.song != nil && player.song?.record == reading }
    var barInk: Color { isOpen && face.map { colours($0).tone } == "light" ? .black : .white }
    /// With Reduce Motion on, movement becomes a short fade.
    var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Self.forcedCalm }
    static var forcedCalm = ProcessInfo.processInfo.environment["TINYTUNES_CALM"] != nil

    override init() {
        sort = settings.string(forKey: "sort").flatMap(Sort.init) ?? .artist
        orders = Dictionary(uniqueKeysWithValues: [Tab.artists, .playlists, .collections].map { t in (t, settings.string(forKey: "\(t)Sort").flatMap(Sort.init) ?? (t == .playlists ? .played : .artist)) })
        coverSize = settings.object(forKey: "covers") as? CGFloat ?? 122
        super.init()
        downloads.changed = { [weak self] in self?.kept() }
        downloads.landed = { t in announce(Say.downloadedThing(t.title)) }
    }

    /// Something was downloaded or taken away. Home shows it, and without a connection so does every list.
    private func kept() {
        guard stage == .ready, !making else { return }
        if offline { return regather() }
        home?.show(saved: saved, moving: !isOpen)
        view?.pages.kept()
        findOrigin()
    }

    override func shifted() {
        super.shifted()
        regather()
        queueChanged()
    }

    /// Lists show only what can play, so they change when the connection does.
    private func regather() {
        guard stage == .ready, let v = view else { return }
        if menu != nil { menu = nil }
        showHome(moving: !isOpen)
        v.pages.regather(moving: !isOpen)
        if searching { find(query) }
        findOrigin()
    }

    /// The tile an open album came from may have moved.
    private func findOrigin() {
        guard isOpen, let r = shown, origin != nil else { return }
        origin = view?.pages.current.find(r)
        if let n = origin { n.shelf.away = n.at }
    }

    private var home: HomePage? { view?.pages.tabs[.home] as? HomePage }

    override func staged() {
        view?.queue.isHidden = stage != .ready
        greet()
    }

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
    @ObservationIgnored private(set) var asked = 0
    override func showSignIn(_ page: URL) {
        asked += 1
        if settings === UserDefaults.standard { NSWorkspace.shared.open(page) }
    }
    override func signedIn() { NSApp.activate() }
    override func filled() { if !isOpen, shown == nil { fill() } }
    override func likesChanged() {
        super.likesChanged()
        relist()
    }

    private func relist() {
        guard let v = view else { return }
        (NSApp.delegate as? Delegate)?.retab()
        leaveMissingTab()
        let top = (v.pages.current as? GridPage).map { $0.list == .playlists && $0.contentView.bounds.minY < 1 } == true
        show(.playlists, moving: top && !isOpen && !making)
        if !tabs.contains(.playlists) { home?.show(rows) }
        // The first one or the last moves every other playlist along by a place.
        guard isOpen, let r = shown, let o = origin else { return }
        origin = v.pages.current.find(r)
        if let n = origin, n.shelf === o.shelf { n.shelf.away = n.at }
    }

    /// A new playlist is being saved, and what it changes waits until it's covered.
    private(set) var making = false

    override func playlistsChanged(_ id: String?, settled: Bool) {
        guard !making else { return }
        super.playlistsChanged(id, settled: settled)
        relist()
        guard isOpen, let r = shown, r.kind == .playlist, !r.isLiked, id == nil || id == r.id else { return }
        guard playlist(r) != nil else {
            origin = nil
            fromBar = false
            return close()
        }
        guard settled else { return }
        if let face { view?.show(picture(r, face)) }
        guard reading == r else { return }
        let new = songs(r), n = min(new.count, tracks.count)
        let a = (0..<n).first { new[$0].id != tracks[$0].id } ?? n, b = (0..<(n - a)).first { new[new.count - 1 - $0].id != tracks[tracks.count - 1 - $0].id } ?? n - a
        guard a < max(new.count, tracks.count) else { return tracks = new }
        withAnimation(calm ? nil : .snappy(duration: 0.3 * slow)) {
            keys = keys[..<a] + fresh(new.count - a - b) + keys.suffix(b)
            tracks = new
        }
        if let s = player.song, s.record == r { pick = row(s, in: tracks) } else { pick = min(max(0, pick), tracks.count - 1) }
    }

    @ObservationIgnored private var lastKey = 0
    private func fresh(_ n: Int) -> [Int] {
        defer { lastKey += n }
        return Array(lastKey..<lastKey + n)
    }

    /// It's done on screen first. If Plex says no, it goes back.
    func move(song i: Int, to: Int) {
        guard let r = reading, tracks.indices.contains(i), tracks.indices.contains(to) else { return }
        let t = tracks.remove(at: i), k = keys.remove(at: i), was = keys.indices.contains(pick) || pick == i ? pick : nil
        tracks.insert(t, at: to)
        keys.insert(k, at: to)
        if let was { pick = was == i ? to : was - (i < was ? 1 : 0) + (to <= was - (i < was ? 1 : 0) ? 1 : 0) }
        move(t, from: i, to: to, in: r)
    }

    func remove(song i: Int) {
        guard let r = reading, tracks.indices.contains(i) else { return }
        let t = tracks[i]
        // The last one takes the playlist with it, so the page closes once Plex has done it.
        if tracks.count > 1 {
            withAnimation(calm ? nil : .snappy(duration: 0.28 * slow)) {
                tracks.remove(at: i)
                keys.remove(at: i)
            }
            if pick == i, player.song?.record == r { pick = -1 } else if pick > i || pick == tracks.count { pick -= 1 }
        }
        remove(t, at: i, from: r)
    }

    /// `from` is where its picture is now.
    func make(_ title: String, _ l: [Track], from: CGRect?) {
        guard !making else { return }
        making = true
        let start = view?.pages.current.picking
        let art = Task { await pieces(l) }
        Task {
            let p = await make(title, l), (top, rest) = await art.value
            question = nil
            guard let p, let v = view else {
                making = false
                start?.making = false
                return playlistsChanged(nil, settled: true)
            }
            let r = lists.record(p)
            guard !calm else {
                making = false
                v.pages.dropNew()
                relist()
                made(p)
                return
            }
            var landing: Shelf?
            let g = Gather(on: v.moment.layer!, size, top: top, rest: rest, title: p.title, songs: p.count, colours: top.first.map { colours($0.album) } ?? .plain, from: from, scale: v.window?.backingScaleFactor ?? 2) { [weak self, weak v] in
                guard let self, let v else { return nil }
                uncover(v)
                guard !isOpen, !queueOpen, let (s, i) = v.pages.current.find(r) else {
                    let s = made(p)
                    return (Over.cover(s, size), 5)
                }
                let to = v.pages.current.reveal(s, i)
                s.away = i
                landing = s
                return (to, coverCorner)
            } finish: { [weak v] in
                landing?.away = nil
                v?.moment.gather = nil
            }
            v.moment.gather = g
            // By then it's dark enough not to see the page change.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * slow) { [weak self, weak v] in if let v { self?.uncover(v) } }
        }
    }

    private func uncover(_ v: StageView) {
        guard making else { return }
        making = false
        v.window?.makeFirstResponder(nil)
        v.pages.dropNew()
        relist()
    }

    @discardableResult private func made(_ p: Playlist) -> Notice {
        let s = Notice(text: Say.made(p.title), covers: p.covers.compactMap { lists.byID[$0] }, button: Say.open) { [weak self] in self?.open(p) }
        say(s)
        return s
    }

    private func open(_ p: Playlist) {
        guard let p = lists.library.playlists.first(where: { $0.id == p.id }), let a = p.covers.first.flatMap({ lists.byID[$0] }) else { return }
        if queueOpen { showQueue(false) }
        endSearch()
        go(to: lists.record(p), a, from: said.map { Over.cover($0, size) } ?? CGRect(x: size.width / 2, y: size.height - 120, width: 32, height: 32))
    }

    func answer(_ q: Question, _ name: String, from: CGRect) {
        switch q {
        case .name(let l): return make(name, l, from: from)
        case .rename(let p): rename(p, to: name)
        case .delete(let p): delete(p)
        }
        question = nil
    }

    func starter(_ s: Start, _ title: String) -> NSView {
        let v = NSHostingView(rootView: AnyView(StarterView(start: s, title: title).environment(self)))
        v.sizingOptions = []
        v.safeAreaRegions = []
        return v
    }

    func addItem(_ l: [Track]) -> NSMenuItem {
        let i = NSMenuItem(title: Say.addToPlaylist, action: nil, keyEquivalent: ""), m = NSMenu(), all = targets(l)
        m.addItem(Choice.item(Say.newPlaylistMenu) { [weak self] in self?.question = .name(l) })
        if !all.isEmpty { m.addItem(.separator()) }
        for t in all {
            let c = Choice.item(t.playlist.title) { [weak self] in self?.add(l, to: t.playlist) }
            c.state = t.has ? .on : .off
            c.image = icon(t.covers)
            m.addItem(c)
        }
        i.submenu = m
        return i
    }

    /// A playlist's picture, as small as a menu's icons.
    func icon(_ covers: [Album]) -> NSImage {
        let l = (covers.count < 4 ? Array(covers.prefix(1)) : covers).map { (self.colours($0), self.art.ready($0, ArtStore.small)) }
        return NSImage(size: NSSize(width: 18, height: 18), flipped: true) { r in
            NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).addClip()
            for (i, x) in l.enumerated() {
                let b = l.count == 1 ? r : NSRect(x: CGFloat(i % 2) * 9, y: CGFloat(i / 2) * 9, width: 9, height: 9)
                NSColor(x.0.key).setFill()
                b.fill()
                if let c = x.1 { NSImage(cgImage: c, size: b.size).draw(in: b, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue]) }
            }
            return true
        }
    }

    func likePlaying() { player.song.map { like($0.track) } }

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

    override func renamed() { home?.arrange() }

    override func settled() async {
        await welcomeView?.finished()
        await flight?.finished()
        SettingsWindow.open?.close()
    }

    override func switched() {
        super.switched()
        words?.cancel()
        (shown, reading, face, lead, tracks, pick) = (nil, nil, nil, nil, [], 0)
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
        return BarPlace(size: size, count: tabs.count, pill: (player.song ?? sinking) != nil && !here, small: here, speakers: !speakers.rooms.isEmpty)
    }

    /// The window doesn't wait for pages nobody can see. Each fills just after it, or as you go there.
    func fillFirst() {
        fill(only: [.home])
        unfilled = Tab.allCases.filter { $0 != .home }
        Task {
            while let t = unfilled.first {
                try? await Task.sleep(for: .milliseconds(30))
                fillLate(t)
            }
            view?.pages.warm()
        }
    }
    @ObservationIgnored private var unfilled: [Tab] = []
    private func fillLate(_ t: Tab) {
        guard let i = unfilled.firstIndex(of: t) else { return }
        unfilled.remove(at: i)
        show(t)
    }

    func fill(only some: [Tab] = Tab.allCases) {
        guard let v = view else { return }
        unfilled = []
        v.queue.isHidden = stage != .ready
        greet()
        (NSApp.delegate as? Delegate)?.retab()
        leaveMissingTab()
        showHome()
        for t in some where t != .home { show(t) }
        if some.count > 1 { v.pages.warm() }
    }

    private func show(_ t: Tab, moving: Bool = false) { for p in view?.pages.lists(t) ?? [] { p.show(moving: moving) } }

    override func reshown() { view?.pages.current.arrange() }

    override func retabbed() {
        (NSApp.delegate as? Delegate)?.retab()
        guard let v = view else { return }
        leaveMissingTab()
        home?.show(rows)
        v.pages.warm()
    }

    private func leaveMissingTab() {
        guard !tabs.contains(tab) else { return }
        let was = tab
        change(.home)
        view?.pages.clear(was)
    }

    private func open(list t: Tab) {
        if queueOpen { showQueue(false) }
        if menu != nil { menu = nil }
        if tab != .home { change(.home) }
        openPage {
            guard let v = view, (v.pages.current as? GridPage)?.list != t else { return }
            v.pages.push(t) { [weak self] in self?.back() }
        }
    }

    /// Home changes when you go to it, and after the library was read again. It doesn't follow each song, so nothing moves under your pointer.
    private func showHome(moving: Bool = false) {
        let now: [String: Any] = player.song.map { ["playing": $0.album.id] } ?? [:]
        guard let p = home, let h: HomeList = try? engine.now("home", now) else { return }
        let l = lists.home(h)
        p.show(here(l.again).enumerated().map { $0 == 0 ? $1.hero : $1 }, saved, offline ? [] : l.new, rows, moving: moving)
    }

    private var rows: [(Tab, [Entry])] {
        filledTabs.filter { !tabs.contains($0) }.map { t in
            (t, Array(here(entries(t.listing!, t == .albums ? sort : .played)).prefix(20)) + (t == .playlists && !offline ? [.new] : []))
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
        fillLate(t)
        // One you've just played has moved to the front.
        if t == .playlists, order(t) == .played { show(t) }
        tab = t
        origin = nil
        view?.pages.go(t)
    }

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
            open(r, first: e.picture, from: p.picture(s, i), plate: plate, radius: e.look == .hero ? 16 : coverCorner)
            s.away = i
        case .collection(.picked): v.pages.pushSongs { [weak self] in self?.back() }
        case .collection(let c): push(c, from: (s, i))
        case .artist(let a) where s.keeps: play(radio: a)
        case .artist(let a) where e.look == .face:
            let p = v.pages.current
            guard let f = p.face(a) else { return push(artist: a, from: nil) }
            fetch(a)
            push(artist: a, from: nil, face: f)
        case .artist(let a): push(artist: a, from: (s, i))
        case .new: v.pages.pushNew { [weak self] in self?.back() }
        }
    }

    private func push(_ c: Collection, from: (Shelf, Int)?) {
        view?.pages.push(Heading(title: c.title, back: { [weak self] in self?.back() }), .inside(c), from: from)
    }

    private func push(artist name: String, from: (Shelf, Int)?, face: CGImage? = nil) {
        view?.pages.push(artist: name, from: from, face: face, back: { [weak self] in self?.back() }, play: { [weak self] in self?.playPage() })
    }

    func back() { if view?.pages.isDeep == true { view?.pages.back() } }

    func openArtist(_ name: String, face: CGImage? = nil) {
        guard lists.library.albums.contains(where: { $0.artist == name }) else { return }
        openPage { if face != nil || (view?.pages.current as? ArtistPage)?.name != name { push(artist: name, from: nil, face: face) } }
    }

    func fetch(_ name: String) {
        let newest = entries(.by(name), .year).first?.covers.first, colours = newest.map(colours) ?? .plain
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
        let i = Self.sizes.firstIndex(of: coverSize) ?? 2
        zoom(to: Self.sizes[min(max(i + by, 0), Self.sizes.count - 1)])
    }
    static let sizes: [CGFloat] = [86, 104, 122, 150, 190, 240]
    func zoom(to size: CGFloat) {
        guard size != coverSize else { return }
        coverSize = size
        settings.set(coverSize, forKey: "covers")
        view?.pages.resize(coverSize)
    }

    private func open(_ r: Record, first: [Album], from rect: CGRect, plate: CGRect?, radius: CGFloat) {
        let song = player.song?.record == r ? player.song : nil
        let f = song?.album ?? inside(r) ?? first[0]
        // The cover sets off before anything else hears about it, so redrawing the bar can't hold it up.
        view?.open(first, to: picture(r, f), wash: f, from: rect, plate: plate ?? rect, radius: radius)
        shown = r
        face = f
        hushed = true
        isOpen = true
        view?.queue.restyle()
        read(after: 0.03)
    }

    /// Liked Songs has a picture of its own, so Room starts in its first song's colours.
    private func inside(_ r: Record) -> Album? { r.isLiked ? r.albums.first.flatMap { lists.byID[$0] } : nil }

    func openPlaying() {
        guard let s = player.song else { return }
        if isOpen {
            origin = nil
            fromBar = true
            view?.change(to: picture(s.record, s.album), wash: s.album, side: 1)
            shown = s.record
            face = s.album
            hushed = true
            return read(after: 0.11)
        }
        origin = nil
        fromBar = true
        let b = bar
        open(s.record, first: [s.album], from: b.cover, plate: b.pillFrame, radius: 29)
    }

    func close() {
        guard let v = view, let r = shown, face != nil, isOpen else { return }
        if queueOpen { showQueue(false) }
        // As with opening, the cover sets off before anything else hears about it.
        defer {
            isOpen = false
            v.queue.restyle()
        }
        let done = { [weak self] in
            guard let self else { return }
            self.words?.cancel()
            self.origin = nil
            self.shown = nil
            self.reading = nil
            self.face = nil
            self.lead = nil
            self.tracks = []
        }
        if origin == nil, !fromBar { origin = v.pages.current.find(r) }
        if let (s, i) = origin, s.entries.indices.contains(i) {
            let e = s.entries[i], to = v.pages.current.reveal(s, i)
            if s.selected != nil { s.selected = i }
            s.away = i
            let plate = e.look == .hero ? v.pages.current.convert(s.rect(i), from: s) : to
            v.close(to: to, plate: plate, radius: e.look == .hero ? 16 : coverCorner, as: e.picture, done: done)
        } else if player.song?.record == r {
            let b = bar
            v.close(to: b.cover, plate: b.pillFrame, radius: 29, as: [player.song!.album], done: done)
        } else { v.vanish(done: done) }
    }

    func step(_ by: Int) {
        guard isOpen, !queueOpen, let v = view, let r = shown else { return }
        guard let (s, i) = origin ?? v.pages.current.find(r) else { return }
        var j = i + by
        while s.entries.indices.contains(j), s.entries[j].look == .stack { j += by }
        guard s.entries.indices.contains(j), case .record(let to) = s.entries[j].go else { return }
        origin = (s, j)
        fromBar = false
        let f = player.song?.record == to ? player.song!.album : inside(to) ?? s.entries[j].covers[0]
        v.change(to: picture(to, f), wash: f, side: CGFloat(by.signum()))
        shown = to
        face = f
        if !hushed { hushed = true }
        read(after: 0.11)
        announce(s.entries[j].spoken)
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
        lead = face
        hushed = false
        tracks = songs(r)
        keys = fresh(tracks.count)
        pick = player.song?.record == r ? row(player.song!, in: tracks) : min(r.start, max(0, tracks.count - 1))
        // A playlist can start with a song from an album that isn't first in its picture.
        look(1)
    }

    private func look(_ side: CGFloat) {
        guard isOpen, let r = shown, tracks.indices.contains(pick), let a = lists.byID[tracks[pick].album], a != face else { return }
        view?.change(to: picture(r, a), wash: a, side: side)
        face = a
        lead = a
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
        // A song is started by its place, so the change before has to be done first.
        if isEditing { return soon { [self] in await edited(); if shown == r { play(i) } } }
        var at = min(max(0, i ?? pick), tracks.count - 1)
        if !canPlay(tracks[at]) {
            guard i == nil, let j = tracks[at...].firstIndex(where: canPlay) ?? tracks.firstIndex(where: canPlay) else { return announce(Say.notDownloaded) }
            at = j
        }
        play(tracks[at], at: at, in: r)
    }

    private func play(_ t: Track, at i: Int, in r: Record) {
        let (from, at) = place(t, i, in: r)
        if from != r { nowRecord = r }
        begin([from], at: at)
    }

    private func playPage() { start(view?.pages.current.shelves.first?.entries.compactMap(\.covers.first).map { Lists.record($0) } ?? []) }

    override func start(_ g: Go) {
        guard g == .collection(.picked) else { return super.start(g) }
        if let t = picked.first(where: canPlay) { play(t, among: picked) }
    }

    /// Plays everything a tile stands for. An artist among your downloads is a radio.
    func start(_ s: Shelf, _ i: Int) {
        guard s.entries.indices.contains(i) else { return }
        if s.keeps, case .artist(let a) = s.entries[i].go { play(radio: a) } else { start(s.entries[i].go) }
    }

    func enqueue(_ t: Track, next: Bool = false) { if let p = pick(t) { add([p], next: next, from: nil) } }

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
        guard was == shown else { return }
        origin = nil
        fromBar = false
        let p = picture(s.record, s.album)
        view?.change(to: p, wash: s.album, side: 1, flying: p == [s.album] ? from : nil)
        shown = s.record
        face = s.album
        hushed = true
        read(after: 0.11)
    }

    func showQueue(_ on: Bool) {
        guard on != queueOpen, stage == .ready, let v = view else { return }
        if on { endSearch() }
        speakers.show(false)
        if menu != nil { menu = nil }
        v.queue.toggle(on)
        queueOpen = on
    }

    private func add(_ l: [Portion], next: Bool = false, from: CGRect?) {
        guard let v = view, case let l = put(l, next: next), let first = l.first else { return }
        v.queue.landed(after: from == nil ? 0 : 0.3)
        v.queue.sync(arriving: Set(l.map(\.id)))
        if let from { v.queue.fly(first.album, from: from, to: v.queue.landing(first.id), sharp: false) }
        player.prepare()
        announce(next ? Say.playingNext : Say.addedToQueue)
    }

    func enqueue(_ s: Shelf, _ i: Int, next: Bool = false) {
        guard let page = view?.pages.current, s.entries.indices.contains(i) else { return }
        let l: [Portion] = switch s.entries[i].go {
        case .collection(.picked): picked.compactMap(pick)
        case .artist(let a) where s.keeps: downloads.songs(radio: a).compactMap(pick)
        case let g: records(g).map { Portion(record: $0) }
        }
        add(l, next: next, from: page.place(s, i))
    }

    func enqueue(song i: Int, next: Bool = false) {
        guard tracks.indices.contains(i), let r = reading else { return }
        let c = RoomPlace(size).cover
        let (from, at) = place(tracks[i], i, in: r)
        add([Portion(record: from, at: at)], next: next, from: queueOpen ? nil : CGRect(x: c.minX, y: c.minY, width: c.width / 3, height: c.width / 3))
    }

    func key(_ e: NSEvent) -> Bool {
        if let w = welcomeView { return w.key(e) }
        guard stage == .ready, let page = view?.pages.current else { return false }
        let m = e.modifierFlags.intersection([.command, .control, .option]), room = isOpen
        if let g = view?.moment.gather { g.go(); return !m.contains(.command) }
        if let q = question {
            if e.keyCode == 53 { question = nil; return true }
            if case .delete = q { if e.keyCode == 36 { answer(q, "", from: .zero) }; return !m.contains(.command) }
            return false
        }
        if let w = view?.window, w.firstResponder is NSText {
            guard e.keyCode == 53 else { return false }
            page.picking?.text = ""
            w.makeFirstResponder(nil)
            return true
        }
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
            for s in page.shelves { if let i = s.selected { start(s, i) } }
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

    private func type(_ e: NSEvent) -> Bool {
        guard let c = e.characters, !c.isEmpty, c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }) else { return false }
        if !searching, !isOpen, !queueOpen, let p = view?.pages.current.picking {
            p.finding += 1
            soon { [weak self] in
                for _ in 0..<40 {
                    if let w = self?.view?.window, w.firstResponder is NSText { return w.sendEvent(e) }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            return true
        }
        find((searching ? query : "") + c)
        return true
    }

    private func soon(_ f: @escaping () async -> Void) { Task { await f() } }

    private func searchKey(_ e: NSEvent, _ m: NSEvent.ModifierFlags) -> Bool {
        switch e.keyCode {
        case 53: endSearch()
        case 36, 76: pick(chosen, e.modifierFlags)
        case 125: chosen = min(chosen + 1, max(0, hits.count - 1)); tell()
        case 126: chosen = max(0, chosen - 1); tell()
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
        let most = SearchPlace(size: size).rows, l: [Hit] = (try? engine.now("search", ["text": text, "limit": offline ? 200 : most])) ?? []
        hits = Array(l.filter(can).prefix(most))
        query = text
        chosen = 0
        tell()
        guard !searching else { return }
        searching = true
        if menu != nil { menu = nil }
        speakers.show(false)
        if queueOpen { showQueue(false) }
        view?.search.show(true)
    }

    /// The keys that search aren't typed into a text field, so VoiceOver hears of what's found only from here.
    private func tell() { announce(hits.indices.contains(chosen) ? hits[chosen].spoken(lists) : noHits) }
    var noHits: String { offline ? Say.nothingDownloadedMatches : Say.nothingInLibraryMatches }

    private func can(_ h: Hit) -> Bool {
        guard offline else { return true }
        return switch h.kind {
        case .artist: can(.artist(h.source))
        case .record: downloads.some.contains(h.album)
        case .song: lists.byID[h.album].map { songs(Lists.record($0)) }.map { $0.indices.contains(h.n) && canPlay($0[h.n]) } ?? false
        case .playlist: lists.library.playlists.first { $0.id == h.source }.map { can(lists.record($0)) } ?? false
        case .collection: lists.library.collections.first { $0.id == h.source }.map { can(.collection($0)) } ?? false
        }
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
            guard !entries(.inside(c), .artist).isEmpty else { return }
            return openPage { push(c, from: nil) }
        case .playlist:
            guard let p = lists.library.playlists.first(where: { $0.id == h.source }) else { return }
            r = lists.record(p)
        case .record: break
        case .song: song = h.n
        }
        if f.contains(.shift) {
            return add([Portion(record: r, at: song)], from: from)
        }
        if song == nil, f.contains(.command) { return start([r]) }
        go(to: r, a, from: from)
        if let song { begin([r], at: song) }
    }

    private func go(to r: Record, _ a: Album, from: CGRect) {
        guard !isOpen || shown != r else { return }
        origin = nil
        fromBar = false
        if !isOpen { return open(r, first: [a], from: from, plate: from, radius: coverCorner) }
        let f = inside(r) ?? a
        view?.change(to: picture(r, f), wash: f, side: 1, flying: from)
        shown = r
        face = f
        hushed = true
        read(after: 0.11)
    }

    /// How far the playing song has been pulled down out of the bar.
    private(set) var sunk: CGFloat = 0
    /// Already stopped, and still on its way out of sight.
    private(set) var sinking: Queued?
    @ObservationIgnored private var pulling = false

    func pull(_ y: CGFloat) { if sinking == nil { sunk = max(0, y) } }
    func letGo(_ speed: CGFloat = 0) {
        guard sinking == nil else { return }
        if sunk > 34 || sunk > 8 && speed > 500 { sink() } else { withAnimation(.snappy46) { sunk = 0 } }
    }
    func sink() {
        guard let s = player.song, sinking == nil else { return }
        if bar.pill { sinking = s }
        putAway()
        guard sinking != nil else { return }
        withAnimation(.easeIn(duration: 0.16 * slow)) { sunk = 96 } completion: { [self] in
            sinking = nil
            sunk = 0
        }
    }

    @ObservationIgnored private var swipe: CGFloat?
    func scrolled(_ e: NSEvent) { scrolled(e, at: CGPoint(x: e.locationInWindow.x, y: size.height - e.locationInWindow.y)) }
    func scrolled(_ e: NSEvent, at p: CGPoint) {
        // Down is where the fingers go, whichever way the page would scroll.
        let y = e.isDirectionInvertedFromDevice ? e.scrollingDeltaY : -e.scrollingDeltaY
        if e.phase == .began { pulling = stage == .ready && bar.pill && !queueOpen && !searching && question == nil && bar.pillFrame.contains(p) && abs(e.scrollingDeltaY) >= abs(e.scrollingDeltaX) }
        if pulling {
            guard e.momentumPhase.isEmpty else { return }
            pull(sunk + y)
            if e.phase == .ended || e.phase == .cancelled { pulling = false; letGo() } else if sunk > 64 { pulling = false; sink() }
            return
        }
        if e.phase == .began { swipe = !queueOpen && !searching && (isOpen || view?.pages.isDeep == true) && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? 0 : nil }
        guard let s = swipe, e.momentumPhase.isEmpty else { return }
        swipe = s + e.scrollingDeltaX
        if swipe! > 70 { swipe = nil; isOpen ? close() : back() }
    }
}
