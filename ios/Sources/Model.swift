import AVFoundation
import MediaPlayer
import Network
import Observation
import SwiftUI

/// The iPhone app: its tabs, Room and what a phone does to sound, on top of the shared `Music`.
@Observable final class Model: Music {
    @ObservationIgnored weak var window: UIWindow?
    @ObservationIgnored private var screens: Tabs?
    @ObservationIgnored weak var room: RoomController?
    @ObservationIgnored private var nowRecord: Record?
    @ObservationIgnored private var panel: SpeakerPanel?
    @ObservationIgnored private(set) var lock: LockScreen?
    @ObservationIgnored let widgets = Widgets()
    @ObservationIgnored let spotlight = Spotlight()
    /// A call or another app stopped the music, so it carries on afterwards.
    @ObservationIgnored private var interrupted = false
    /// The song broke off, so playing again has to load it again.
    @ObservationIgnored private var broken = false

    let downloads = Downloads()
    enum Net { case none, mobile, wifi }
    /// What this phone is connected to, unless you chose to be offline.
    var net: Net { staysOffline ? .none : reach }
    private var reach = Net.wifi
    /// Acts as if there's no connection.
    var staysOffline = settings.bool(forKey: "staysOffline") {
        didSet {
            guard staysOffline != oldValue else { return }
            settings.set(staysOffline, forKey: "staysOffline")
            if staysOffline { downloads.hold() }
            shifted()
            if !staysOffline { Task { await update() } }
        }
    }
    var offline: Bool { net == .none }
    /// On mobile data, the server sends smaller songs.
    var savesData = settings.object(forKey: "savesData") as? Bool ?? true { didSet { settings.set(savesData, forKey: "savesData"); player.moved() } }
    @ObservationIgnored private let paths = NWPathMonitor()
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// With Reduce Motion on, movement becomes a short fade.
    var calm: Bool { UIAccessibility.isReduceMotionEnabled }

    override init() {
        super.init()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        watchPhone()
        // Everything in it can be fetched again, so it stays out of backups.
        var folder = URL.applicationSupportDirectory.appending(path: "tinytunes"), v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? folder.setResourceValues(v)
        player.source = { [weak self] t, at, plain in self?.source(t, at, plain) }
        downloads.changed = { [weak self] in self?.screens?.kept() }
        downloads.start(self)
        speakers.stays = true
        player.kept = { [kept = player.kept, weak self] in kept(); self?.lock?.changed(); self?.widgets.changed() }
        speakers.places = { [weak self] in self?.net == .wifi ? await Nearby.look() : [] }
        paths.pathUpdateHandler = { [weak self] p in
            let n = p.status != .satisfied ? Net.none : p.usesInterfaceType(.cellular) ? .mobile : .wifi
            DispatchQueue.main.async { self?.reached(n) }
        }
        paths.start(queue: .main)
        pretend()
    }

    /// Also when iOS opens the app out of sight, for a button on the Lock Screen.
    func opened() {
        let l = LockScreen()
        lock = l
        RemotePress.act = { await l.press($0) }
        ShelfPress.act = { [widgets] in await widgets.press($0) }
        ShelfSwitch.act = { [widgets] in await widgets.play($0) }
        ShelfOpen.act = { [weak self] in await self?.open(album: $0) }
        widgets.changed()
        spotlight.start()
    }

    // MARK: Connection

    /// A moment without one, such as moving from Wi-Fi to mobile data, doesn't count.
    private func reached(_ n: Net) {
        settling?.cancel()
        guard n != reach else { return }
        settling = Task {
            if n == .none { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            reach = n
            shifted()
        }
    }

    /// Siri can open the app and ask for music before the connection has been looked at.
    func settle() {
        guard paths.currentPath.status == .unsatisfied, reach != .none else { return }
        settling?.cancel()
        reach = .none
        shifted()
    }

    private func shifted() {
        if offline { rethink() } else {
            // The next song may have to be another size.
            player.moved()
            downloads.check()
            spotlight.changed()
        }
        speakers.find()
    }

    /// The simulator has the Mac's connection, so checks against a pretend server say what to pretend.
    private func pretend() {
        guard ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"] != nil else { return }
        Task { [weak self] in
            var last = "", asked = ""
            while let self {
                try? await Task.sleep(for: .milliseconds(200))
                // Siri can't be spoken to in the simulator, so checks leave the words here.
                let words = (try? String(contentsOf: URL.temporaryDirectory.appending(path: "ask"), encoding: .utf8)) ?? ""
                if words != asked {
                    asked = words
                    await Siri.check(words)
                }
                let said = (try? String(contentsOf: URL.temporaryDirectory.appending(path: "net"), encoding: .utf8)) ?? ""
                guard said != last, let n = ["none": Net.none, "mobile": .mobile, "wifi": .wifi][said] else { continue }
                last = said
                paths.cancel()
                reached(n)
            }
        }
    }

    private nonisolated struct Stream: Decodable, Sendable { let url: URL, token: String }

    /// A song from this phone, or a smaller one on mobile data. Nil for its own file on the server.
    private func source(_ t: Track, _ at: Double, _ plain: Bool) -> (item: AVPlayerItem, from: Double?)? {
        if let u = downloads.file(t) { return (AVPlayerItem(url: u), nil) }
        // Songs that are already that small are sent as they are.
        guard net == .mobile, savesData, !plain, t.kbps.map({ $0 > 330 }) ?? (lists.byID[t.album]?.lossless == true),
              let s: Stream = try? engine.now("small_stream", ["track": t.id, "at": at]) else { return nil }
        return (AVPlayerItem(asset: AVURLAsset(url: s.url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["X-Plex-Token": s.token]])), at.rounded(.down))
    }

    /// Without a connection, a song that has already loaded still plays. Choosing to be offline leaves that out.
    override func canPlay(_ t: Track) -> Bool { !offline || downloads.has(t) || !staysOffline && player.holds(t) }
    override var within: [String]? { offline ? Array(downloads.some) : nil }
    override var withinSongs: [String]? { offline ? downloads.here : nil }

    /// Whether anything in it plays now.
    func can(_ r: Record) -> Bool {
        guard offline else { return true }
        return r.kind == .album ? downloads.some.contains(r.id) : downloads.isWanted(r) ? downloads.progress(r) > 0 : r.albums.contains { downloads.some.contains($0) } && songs(r).contains(where: downloads.has)
    }
    func can(_ g: Go) -> Bool {
        switch g {
        case .record(let r): can(r)
        case .collection(let c): !offline || c.albums.contains { downloads.some.contains($0) }
        case .artist(let a): !offline || downloads.some.contains { lists.byID[$0]?.artist == a }
        }
    }

    /// What there is to show. Without a connection, that's only what's on this phone.
    func here(_ l: [Entry]) -> [Entry] {
        guard offline else { return l }
        return l.compactMap { e in
            guard can(e.go) else { return nil }
            guard case .collection(let c) = e.go else { return e }
            let a = c.albums.filter(downloads.some.contains)
            return Entry(go: e.go, title: e.title, sub: Lists.count(a.count, "album"), covers: a.prefix(3).compactMap { lists.byID[$0] }, look: e.look)
        }
    }

    /// Everything you chose to download, newest first. The songs you picked one at a time share a tile, before the rest.
    var saved: [Entry] {
        let l = picked, albums = l.compactMap { lists.byID[$0.album] }.reduce(into: [Album]()) { a, b in if !a.contains(where: { $0.id == b.id }) { a.append(b) } }
        let songs = albums.isEmpty ? [] : [Entry(go: .collection(.picked), title: Collection.picked.title, sub: Lists.count(l.count, "song"), covers: albums.count == 1 ? albums : [0, 1, 2, 3].map { albums[albums.count == 2 && $0 > 1 ? 3 - $0 : $0 % albums.count] }, look: .mosaic)]
        let playlists = lists.playlists()
        let faces = downloads.wants.contains { $0.radio == true } ? lists.artists(.artist) : []
        return songs + downloads.wants.reversed().filter { $0.song == nil }.compactMap { w in
            if w.radio == true {
                let n = (offline ? downloads.ready(radio: w.id) : downloads.songs(radio: w.id)).count
                return n == 0 ? nil : faces.first { $0.title == w.id }.map { Entry(go: $0.go, title: $0.title, sub: "Radio, \(Lists.count(n, "song"))", covers: $0.covers, look: .face, photo: $0.photo) }
            }
            let e = w.playlist ? playlists.first { $0.go == .record(Record(kind: .playlist, id: w.id, title: "", line: "", artist: nil, albums: [])) }
                : lists.byID[w.id].map { Entry(go: .record(Lists.record($0)), title: $0.title, sub: $0.artist, covers: [$0], look: .cover) }
            return e.flatMap { here([$0]).first }
        }
    }
    /// The songs you picked one at a time, or the ones that are here when there's no connection.
    var picked: [Track] { offline ? downloads.picked.filter(downloads.has) : downloads.picked }

    /// You touched a song that can't play without a connection. It shakes, and the reason lights up.
    func refuse(_ v: UIView?) {
        screens?.point()
        Touch.no()
        announce("Not downloaded")
        guard let v, !calm else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = [0, -5, 4, 0]
        a.duration = 0.22 * slow
        v.layer.add(a, forKey: "refuse")
    }

    override func relocated() { downloads.relocated() }

    override func update() async {
        guard !staysOffline || lists.library.albums.isEmpty else { return }
        await super.update()
        downloads.check()
    }

    // MARK: Screens

    override func staged() {
        guard let window else { return }
        if stage == .ready {
            // The first library is about to be dealt out of the welcome.
            guard window.rootViewController == nil else { return }
            let t = screens ?? Tabs(model: self)
            screens = t
            window.rootViewController = t
            if panel == nil { panel = SpeakerPanel(in: window) }
        } else if welcoming == nil {
            screens = nil
            replace(WelcomeController())
        }
    }
    private var welcoming: WelcomeController? { window?.rootViewController as? WelcomeController }
    override func poured() async { await welcoming?.poured() }

    /// A few covers from every library, for Settings.
    @ObservationIgnored private(set) lazy var piles = Piles(engine: engine)
    @ObservationIgnored private var deal: Deal?
    override func renamed() { screens?.renamed() }

    override func leaving(for s: Shelfmark) {
        welcoming?.stop()
        guard !calm, UIApplication.shared.applicationState == .active, let window else { return }
        if let w = welcoming { return deal = Deal(window, w, s, piles) }
        guard let sheet = screens?.presentedViewController as? SettingsSheet, !sheet.isBeingDismissed else { return }
        deal = Deal(window, sheet, s, piles, title: screens?.page?.title(in: window))
    }
    override func settled() async { await deal?.finished(); deal = nil }

    /// Starts again on Home, with nothing left of the last library.
    override func switched() {
        (nowRecord, interrupted, broken) = (nil, false, false)
        // Signing out leaves nothing behind. Another library shows its own downloads.
        spotlight.changed(after: stage == .ready ? 3 : 0)
        if stage == .ready { downloads.open() } else { downloads.clear(); staysOffline = false }
        guard stage == .ready else { return }
        let t = Tabs(model: self)
        screens = t
        if panel == nil, let window { panel = SpeakerPanel(in: window) }
        guard let deal, let window else { return replace(t) }
        room = nil
        window.rootViewController?.dismiss(animated: false)
        window.rootViewController = t
        window.layoutIfNeeded()
        deal.go(to: t)
    }

    /// Everything on screen, sheets too, fades into something new.
    private func replace(_ c: UIViewController) {
        guard let window else { return }
        let was = window.snapshotView(afterScreenUpdates: false)
        room = nil
        window.rootViewController?.dismiss(animated: false)
        window.rootViewController = c
        guard let was else { return }
        window.addSubview(was)
        UIView.animate(withDuration: 0.3 * slow) { was.alpha = 0 } completion: { _ in was.removeFromSuperview() }
    }

    /// The iPhone's text size changed. Every screen is laid out again, on the same tab with the same album open.
    func resized() {
        TitleFlight.resize()
        guard window != nil else { return }
        guard stage == .ready, let was = screens else { welcoming?.resized(); return }
        let t = Tabs(model: self), r = room?.record
        screens = t
        let w = was.words
        if w == nil { t.select(was) }
        replace(t)
        // Apple only puts the field at the bottom when search is opened from another tab that's on screen.
        if let w {
            window?.layoutIfNeeded()
            t.search(w)
        }
        if let r { open(r, from: nil, moving: false) }
    }

    /// Apple's own browser view, inside the app. Leaving for Safari would pause the app while it waits for the answer.
    override func showSignIn(_ page: URL) { welcoming?.show(page) }
    override func filled() { screens?.retab(); screens?.fill(); widgets.changed(); spotlight.changed() }

    /// The tabs beside search. Apple's bar fits four, and turns a fifth into a list of its own.
    var bar: [Tab] { Array(tabs.prefix(Self.most)) }
    static let most = 4
    override func likesChanged() {
        screens?.liked()
        spotlight.changed()
        // With Liked Songs downloaded, a new one comes too. One that left goes when the library is next read, so a wrong tap costs nothing.
        if beat?.on == true, let p = lists.liked, downloads.state(lists.record(p)) != .none { downloads.check() }
    }
    override func retabbed() { screens?.retab(); screens?.freshen() }

    /// Opens a record from a page, or from the small player.
    func open(_ r: Record, from page: (any Covers)?, bar: Bool = false, moving: Bool = true) {
        guard room == nil, let screens else { return }
        let c = RoomController(model: self, record: r, page: page ?? screens.covers, fromBar: bar)
        room = c
        screens.present(c, animated: moving)
    }

    /// The app may still be opening.
    private func shown() async -> Tabs? {
        for _ in 0..<80 where screens?.view.window == nil { try? await Task.sleep(for: .milliseconds(100)) }
        return screens
    }

    /// Something was picked in Spotlight.
    func open(found id: String) async {
        let p = id.split(separator: "/", maxSplits: 1).map(String.init)
        guard p.count == 2 else { return }
        if p[0] == "album" { return await open(album: p[1]) }
        guard let screens = await shown() else { return }
        switch p[0] {
        case "artist": openArtist(p[1])
        case "playlist": if let l = lists.library.playlists.first(where: { $0.id == p[1] }) { bring(lists.record(l)) }
        case "collection":
            guard let c = lists.library.collections.first(where: { $0.id == p[1] }) else { return }
            uncover()
            screens.push(c.title, lists.inside(c), from: nil)
        default: break
        }
    }

    /// Spotlight's own words, carried over into search.
    func search(_ words: String) async {
        guard let screens = await shown() else { return }
        uncover()
        screens.search(words)
    }

    private func uncover() {
        guard let screens, screens.presentedViewController != nil else { return }
        screens.dismiss(animated: false)
        room = nil
    }

    private func bring(_ r: Record) {
        guard room?.record != r else { return }
        uncover()
        open(r, from: nil)
    }

    /// A widget was tapped.
    func open(album id: String) async {
        guard await shown() != nil, let a = lists.byID[id] else { return }
        let h: HomeList? = try? engine.now("home"), left = h.map { lists.home($0).again.compactMap { e -> Record? in if case .record(let r) = e.go { r } else { nil } } } ?? []
        let r = player.song.flatMap { $0.album.id == a.id ? $0.record : nil } ?? left.first { $0.id == a.id } ?? Lists.record(a)
        bring(r)
    }

    func openPlaying() { if let r = (player.song ?? queue.first)?.record { open(r, from: nil, bar: true) } }

    /// An artist's page, from Room. One that's already there under Room is only uncovered.
    func openArtist(_ name: String) {
        guard !lists.by(name).isEmpty else { return }
        if (screens?.page as? ArtistPage)?.artist != name {
            // Their page is put there first, and Room fades away over it.
            screens?.push(artist: name, moving: room == nil)
            room?.preferredTransition = .crossDissolve
        }
        screens?.dismiss(animated: true)
    }

    /// Where Room's cover goes back to.
    var barCover: UIView? { screens?.bar.cover }

    static let waves = "dot.radiowaves.left.and.right"

    /// What holding a cover, an artist or a song offers.
    static func menu(keep r: Record? = nil, song t: Track? = nil, artist: String? = nil, play: @escaping () -> Void, add: @escaping (_ next: Bool) -> Void) -> UIMenu {
        func item(_ t: String, _ i: String, _ f: @escaping () -> Void) -> UIAction { UIAction(title: t, image: UIImage(systemName: i)) { _ in f() } }
        let last = r.map(keeping) ?? t.map(keeping) ?? artist.map { keeping(radio: $0) } ?? []
        let radio = t.map { t in { model.startRadio(t) } } ?? artist.map { a in { model.startRadio(a) } }
        return UIMenu(children: [item("Play", "play.fill", play), item("Play Next", "text.insert") { add(true) }, item("Add to Queue", "text.append") { add(false) }] + (t.map { t in [model.isLiked(t) ? item("Unlike", "heart.slash") { Touch.tap(); model.like(t) } : item("Like", "heart") { Touch.tap(); model.like(t) }] } ?? []) + (radio.map { [item("Start Radio", Self.waves, $0)] } ?? []) + (last.isEmpty ? [] : [UIMenu(options: .displayInline, children: last)]))
    }

    /// Downloading something, stopping that, or removing it.
    static func keeping(_ r: Record) -> [UIAction] {
        func item(_ t: String, _ i: String, _ f: @escaping () -> Void) -> UIAction { UIAction(title: t, image: UIImage(systemName: i)) { _ in f() } }
        let d = model.downloads, stop = item("Stop Downloading", "xmark") { d.remove(r) }
        return switch d.state(r) {
        case .none: [item("Download", "arrow.down") { Touch.tap(); d.keep(r) }]
        case .done: [item("Remove Download", "trash") { d.remove(r) }]
        case .stuck, .full: [item("Try Again", "arrow.clockwise") { d.retry() }, stop]
        case .going, .waiting: [stop]
        }
    }

    /// The same for one song. One that comes with its album or a playlist is kept and removed with that.
    static func keeping(_ t: Track) -> [UIAction] {
        func item(_ n: String, _ i: String, _ f: @escaping () -> Void) -> UIAction { UIAction(title: n, image: UIImage(systemName: i)) { _ in f() } }
        let d = model.downloads, stop = item("Stop Downloading", "xmark") { d.remove(t) }
        if d.isCovered(t) { return [] }
        return switch d.mark(t) {
        case .none: [item("Download", "arrow.down") { Touch.tap(); d.keep(t) }]
        case .here: [item("Remove Download", "trash") { d.remove(t) }]
        case .stuck, .full: [item("Try Again", "arrow.clockwise") { d.retry() }, stop]
        case .coming, .waiting: [stop]
        }
    }

    /// The same for an artist's radio. Away from its own tile, the words say it's the radio.
    static func keeping(radio a: String, tile: Bool = false) -> [UIAction] {
        func item(_ n: String, _ i: String, _ f: @escaping () -> Void) -> UIAction { UIAction(title: n, image: UIImage(systemName: i)) { _ in f() } }
        let d = model.downloads, stop = item(tile ? "Stop Downloading" : "Stop Downloading Radio", "xmark") { d.remove(radio: a) }
        return switch d.state(radio: a) {
        case .none: model.offline ? [] : [item("Download Radio", "arrow.down") { model.download(radio: a) }]
        case .done: (tile && !model.offline ? [item("Get New Songs", "arrow.clockwise") { model.download(radio: a, shown: true) }] : []) + [item(tile ? "Remove Download" : "Remove Downloaded Radio", "trash") { d.remove(radio: a) }]
        case .stuck, .full: [item("Try Again", "arrow.clockwise") { d.retry() }, stop]
        case .going, .waiting: [stop]
        }
    }

    /// Its tile on Home and its artist's page show how far it is. From anywhere else, a few words say it has begun.
    func download(radio a: String, shown: Bool = false) {
        Touch.tap()
        let waits = net == .mobile && !downloads.roams
        if !shown || waits { screens?.say(waits ? "\(a) radio will download on Wi-Fi" : "Downloading \(a) radio") }
        Task { if await !downloads.keep(radio: a) { screens?.say("Couldn't download \(a) radio") } }
    }

    /// Fifty songs for an artist's radio, starting with one of theirs. `not` has the ones it had before, which come back only when there's too little else.
    func pick(radio a: String, not: [String]) async -> [[String]] {
        guard let first: [String] = (try? engine.now("radio_start", ["artist": a])) ?? nil else { return [] }
        func more(_ not: [String]) async -> [[String]] {
            (try? await engine.call("radio", ["artist": a, "not": not + [first[1]], "last": [a], "count": 49, "ask": true])) ?? []
        }
        var l = await more(not)
        if l.count < 49, !not.isEmpty { l = await more([]) }
        return [first] + l
    }

    /// Adds songs to the queue. Their cover drops into the small player, or into Room's queue button.
    func add(_ l: [Queued], next: Bool, from: UIView?) {
        guard let first = l.first else { return }
        let l = l.map { var q = $0; q.mine = true; return q }
        queue = next ? l + queue : queue + l
        Touch.tap()
        changed()
        announce(next ? "Playing next" : "Added to the queue")
        let to = room?.landing ?? screens?.bar.cover, landed = { [weak self] in
            if let r = self?.room { r.added(l.count) } else if let c = self?.screens?.bar.cover, self?.calm == false { c.layer.spring("transform.scale", 1.28, 1, time: 0.5, bounce: 0.35) }
        }
        guard !calm, let window, let from, from.window != nil, let to, to.window != nil else { return landed() }
        let a = from.convert(from.bounds, to: window), b = to.convert(to.bounds, to: window), side = min(a.width, 120), c = CoverView()
        c.show(first.album)
        c.frame = CGRect(x: a.midX - side / 2, y: a.midY - side / 2, width: side, height: side)
        window.addSubview(c)
        let fly = UIViewPropertyAnimator(duration: 0.46 * slow, controlPoint1: CGPoint(x: 0.4, y: 0), controlPoint2: CGPoint(x: 0.3, y: 1)) {
            c.center = CGPoint(x: b.midX, y: b.midY)
            c.transform = CGAffineTransform(scaleX: 30 / side, y: 30 / side)
        }
        fly.addCompletion { _ in
            landed()
            UIView.animate(withDuration: 0.08) { c.alpha = 0 } completion: { _ in c.removeFromSuperview() }
        }
        fly.startAnimation()
    }

    override func queueChanged(arriving: Set<Int> = [], turning: Bool = false) {
        screens?.showBar(player.song != nil || !queue.isEmpty)
        room?.queueChanged(turning: turning)
    }

    func closed() {
        room = nil
        screens?.freshen()
    }

    // MARK: Playing

    override func start(_ l: [Record]) {
        guard let r = l.first else { return }
        begin(l, at: r.start, from: r.from)
    }

    /// Plays one song, then the rest of its record.
    func play(_ t: Track) {
        guard let (r, i) = home(of: t) else { return }
        begin([r], at: i)
    }

    /// Songs still to come from a list you're playing. They go when you play something else.
    @ObservationIgnored private var trailing: Set<Int> = []

    /// Plays one song, then the ones after it in a list.
    func play(_ t: Track, among l: [Track]) {
        guard let i = l.firstIndex(of: t), let first = l[i...].firstIndex(where: canPlay) else { return }
        play(l[first])
        let rest = l[(first + 1)...].flatMap(waiting).map { var q = $0; q.mine = true; return q }
        trailing = Set(rest.map(\.id))
        queue = rest + queue.filter(\.mine)
        changed()
    }

    override func begin(_ l: [Record], at i: Int, from second: Double = 0) {
        dropTrailing()
        super.begin(l, at: i, from: second)
    }

    private func dropTrailing() {
        queue.removeAll { trailing.contains($0.id) }
        trailing = []
    }

    /// Plays a downloaded radio, from a different one of the artist's songs each time.
    func play(radio a: String) {
        let l = offline ? downloads.ready(radio: a) : downloads.songs(radio: a)
        guard !l.isEmpty else { return }
        let i = l.indices.filter { lists.byID[l[$0].album]?.artist == a }.randomElement() ?? 0
        Touch.tap()
        dropTrailing()
        startRadio(a, with: Array(l[i...] + l[..<i]))
        announce("\(a) radio")
    }

    override func startRadio(_ artist: String) {
        if offline, !downloads.ready(radio: artist).isEmpty { return play(radio: artist) }
        Touch.tap()
        dropTrailing()
        super.startRadio(artist)
        announce("\(artist) radio")
    }

    override func startRadio(_ t: Track) {
        Touch.tap()
        dropTrailing()
        super.startRadio(t)
        announce("\(t.title) radio")
    }

    /// One song, ready to queue.
    func waiting(_ t: Track) -> [Queued] {
        guard let (r, i) = home(of: t) else { return [] }
        return waiting(r).filter { $0.index == i }
    }

    private func home(of t: Track) -> (Record, Int)? {
        guard let a = lists.byID[t.album] else { return nil }
        let r = Lists.record(a)
        return songs(r).firstIndex { $0.id == t.id }.map { (r, $0) }
    }

    override func follow() {
        let was = nowRecord
        nowRecord = player.song?.record
        super.follow()
        // The player starts right after this, and a call may have taken the sound away meanwhile.
        if player.song != nil, player.room == nil { try? AVAudioSession.sharedInstance().setActive(true) }
        broken = false
        interrupted = false
        room?.follow(from: was)
        dress()
    }

    override func toggle() {
        interrupted = false
        if !player.playing, player.room == nil { try? AVAudioSession.sharedInstance().setActive(true) }
        super.toggle()
        if broken, player.playing { broken = false; player.moved() }
    }

    /// The Lock Screen gets the sharp cover as soon as it's here.
    private func dress() {
        guard let s = player.song else { return }
        Task {
            guard let i = await art.load(s.album, ArtStore.large), player.song?.album.id == s.album.id else { return }
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = Device.picture(i)
        }
    }

    /// Something happened to this phone's sound. A room plays on regardless.
    private func pause() { if player.playing, player.room == nil { player.toggle() } }

    /// Calls, other apps, headphones coming out, and dragging the time on the Lock Screen.
    private func watchPhone() {
        let c = NotificationCenter.default
        c.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main) { [weak self] n in
            let taken = (n.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext)?.source == .system
            MainActor.assumeIsolated {
                guard let self, taken, self.player.playing, self.player.room == nil else { return }
                self.pause()
                self.interrupted = true
            }
        }
        c.addObserver(forName: AVAudioSession.resumptionRecommendationNotification, object: nil, queue: .main) { [weak self] n in
            let resume = (n.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext)?.recommendation == .shouldResume
            MainActor.assumeIsolated { if let self, self.interrupted, resume, !self.player.playing { self.toggle() } }
        }
        c.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let gone = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            MainActor.assumeIsolated { if gone { self?.pause() } }
        }
        c.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            let code = (n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError)?.code ?? 0
            log.error("song broke off: \(code)")
            MainActor.assumeIsolated {
                guard let self, self.player.room == nil else { return }
                // Without a connection, a song that's here takes over.
                if self.offline, (self.queue + self.after).contains(where: { self.canPlay($0.track) }) { return self.player.skip(1) }
                self.pause()
                self.broken = true
            }
        }
        MPRemoteCommandCenter.shared().changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let to = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            DispatchQueue.main.async { self?.player.seek(to) }
            return .success
        }
    }
}

extension Collection {
    /// Stands for the songs you picked one at a time.
    static let picked = Collection(id: "picked", title: "Songs", albums: [], added: 0)
}
