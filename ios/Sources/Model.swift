import AVFoundation
import MediaPlayer
import Observation
import SwiftUI

@Observable final class Model: Portable {
    @ObservationIgnored weak var window: UIWindow?
    @ObservationIgnored private var screens: Tabs?
    @ObservationIgnored weak var room: RoomController? { didSet { if room == nil { AboveState.shared.low = nil } } }
    @ObservationIgnored private var nowRecord: Record?
    @ObservationIgnored private var panel: SpeakerPanel?
    @ObservationIgnored private(set) var view: Above?
    /// Songs waiting for you to choose a playlist for them.
    var adding: [Track]?
    /// A new playlist is being saved, or is still coming together on screen.
    var making = false
    @ObservationIgnored private(set) var lock: LockScreen?
    @ObservationIgnored let widgets = Widgets()
    @ObservationIgnored let spotlight = Spotlight()
    /// A call or another app stopped the music, so it carries on afterwards.
    @ObservationIgnored private var interrupted = false

    var savesData = settings.object(forKey: "savesData") as? Bool ?? true { didSet { settings.set(savesData, forKey: "savesData"); player.moved() } }

    /// With Reduce Motion on, movement becomes a short fade.
    var calm: Bool { UIAccessibility.isReduceMotionEnabled }

    override init() {
        super.init()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        watchPhone()
        downloads.changed = { [weak self] in self?.screens?.kept() }
        downloads.landed = { t in
            guard UIApplication.shared.applicationState == .active else { return }
            Touch.done()
            announce(Say.downloadedThing(t.title))
        }
        speakers.stays = true
        player.starved = { [weak self] in self?.stayAwake($0) }
        player.kept = { [kept = player.kept, weak self] in kept(); self?.lock?.changed(); self?.widgets.changed() }
        speakers.places = { [weak self] in self?.net == .wifi ? await Nearby.look() : [] }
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

    override func shifted() {
        super.shifted()
        if !offline { spotlight.changed() }
    }

    /// The simulator has the Mac's connection, so checks against a pretend server say what to pretend.
    private func pretend() {
        guard testing else { return }
        Task { [weak self] in
            var last = "", asked = "", did = ""
            while let self {
                try? await Task.sleep(for: .milliseconds(200))
                // Siri can't be spoken to in the simulator, so checks leave the words here.
                let words = (try? String(contentsOf: URL.temporaryDirectory.appending(path: "ask"), encoding: .utf8)) ?? ""
                if words != asked {
                    asked = words
                    await Siri.check(words)
                }
                let order = (try? String(contentsOf: URL.temporaryDirectory.appending(path: "do"), encoding: .utf8)) ?? ""
                if order != did {
                    did = order
                    check(order.split(separator: "_").dropFirst().map(String.init))
                }
                let said = (try? String(contentsOf: URL.temporaryDirectory.appending(path: "net"), encoding: .utf8)) ?? ""
                guard said != last, let n = ["none": Net.none, "mobile": .mobile, "wifi": .wifi][said] else { continue }
                last = said
                pretend(n)
            }
        }
    }

    /// What `tools/bad_walk.py` asks for.
    private func check(_ l: [String]) {
        guard let what = l.first else { return }
        let r = l.count > 1 ? lists.byID[l[1]].map { Lists.record($0) } : nil
        switch what {
        case "play": if let r { begin([r], at: Int(l[2]) ?? 0) }
        case "seek": player.seek(Double(l[1]) ?? 0)
        case "next": skip(1)
        case "toggle": toggle()
        case "keep": if let r { downloads.keep(r) }
        case "covers": for a in lists.library.albums.prefix(Int(l[1]) ?? 0) { Task { _ = await art.load(a, ArtStore.small); _ = await art.load(a, ArtStore.large) } }
        default: break
        }
    }

    /// On mobile data, a smaller song than the server's own file.
    override func source(_ t: Track, _ at: Double, _ plain: Bool) -> (item: AVPlayerItem, feed: Feed?)? {
        if let here = super.source(t, at, plain) { return here }
        // Songs that are already that small are sent as they are.
        guard net == .mobile, savesData, !plain, t.kbps.map({ $0 > 330 }) ?? (lists.byID[t.album]?.lossless == true), let f = Feed(t, at: at, engine) else { return nil }
        return (AVPlayerItem(asset: f.asset), f)
    }

    func refuse(_ v: UIView?) {
        screens?.point()
        Touch.no()
        announce(Say.notDownloaded)
        guard let v, !calm else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = [0, -5, 4, 0]
        a.duration = 0.22 * slow
        v.layer.add(a, forKey: "refuse")
    }

    override func staged() {
        guard let window else { return }
        if stage == .ready {
            // The first library is about to be dealt out of the welcome.
            guard window.rootViewController == nil else { return }
            let t = screens ?? Tabs(model: self)
            screens = t
            window.rootViewController = t
            if panel == nil { panel = SpeakerPanel(in: window) }
            if view == nil { view = Above(in: window) }
        } else if welcoming == nil {
            screens = nil
            replace(WelcomeController())
        }
    }
    private var welcoming: WelcomeController? { window?.rootViewController as? WelcomeController }
    override func poured() async { await welcoming?.poured() }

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

    override func switched() {
        (nowRecord, interrupted) = (nil, false)
        spotlight.changed(after: stage == .ready ? 3 : 0)
        super.switched()
        guard stage == .ready else { return }
        let t = Tabs(model: self)
        screens = t
        if panel == nil, let window { panel = SpeakerPanel(in: window) }
        if view == nil, let window { view = Above(in: window) }
        guard let deal, let window else { return replace(t) }
        room = nil
        window.rootViewController?.dismiss(animated: false)
        window.rootViewController = t
        window.layoutIfNeeded()
        deal.go(to: t)
    }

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
    override func recoloured() { room?.recolour() }
    override func filled() { screens?.retab(); screens?.fill(); widgets.changed(); spotlight.changed() }

    /// The tabs beside search. Apple's bar fits four, and turns a fifth into a list of its own.
    var bar: [Tab] { Array(tabs.prefix(Self.most)) }
    static let most = 4
    override func likesChanged() {
        screens?.liked()
        spotlight.changed()
        super.likesChanged()
    }
    override func playlistsChanged(_ id: String?, settled: Bool) {
        guard !making else { return }
        screens?.relist()
        room?.changed(id, settled: settled)
        guard settled else { return }
        spotlight.changed()
        super.playlistsChanged(id, settled: true)
    }
    var picking: Start? { screens?.page?.picking }
    /// The page you picked songs on gives way to the one with the new playlist on it.
    func unveil() {
        guard making else { return }
        making = false
        screens?.dropNew()
        playlistsChanged(nil, settled: true)
    }
    func place(of r: Record) -> UIView? { room == nil ? screens?.page?.cover(r) : nil }
    override func retabbed() { screens?.retab(); screens?.freshen() }
    override func reshown() { screens?.reshow() }

    func open(_ r: Record, from page: (any Covers)?, bar: Bool = false, moving: Bool = true) {
        guard room == nil, let screens else { return }
        let c = RoomController(model: self, record: r, page: page ?? screens.covers, fromBar: bar)
        room = c
        screens.present(c, animated: moving)
    }

    private func shown() async -> Tabs? {
        for _ in 0..<80 where screens?.view.window == nil { try? await Task.sleep(for: .milliseconds(100)) }
        return screens
    }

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
            screens.push(c, from: nil)
        default: break
        }
    }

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

    func open(album id: String) async {
        guard await shown() != nil, let a = lists.byID[id] else { return }
        let h: HomeList? = try? engine.now("home"), left = h.map { lists.home($0).again.compactMap { e -> Record? in if case .record(let r) = e.go { r } else { nil } } } ?? []
        let r = player.song.flatMap { $0.album.id == a.id ? $0.record : nil } ?? left.first { $0.id == a.id } ?? Lists.record(a)
        bring(r)
    }

    func openPlaying() { if let r = (player.song ?? queue.first)?.record { open(r, from: nil, bar: true) } }

    /// An artist's page, from Room. One that's already there under Room is only uncovered.
    func openArtist(_ name: String) {
        guard lists.library.albums.contains(where: { $0.artist == name }) else { return }
        if (screens?.page as? ArtistPage)?.artist != name {
            screens?.push(artist: name, moving: room == nil)
            room?.preferredTransition = .crossDissolve
        }
        screens?.dismiss(animated: true)
    }

    var barCover: UIView? { screens?.bar.cover }

    static let waves = "dot.radiowaves.left.and.right"

    /// What holding a cover, an artist or a song offers.
    static func menu(keep r: Record? = nil, song t: Track? = nil, artist: String? = nil, play: @escaping () -> Void, add: @escaping (_ next: Bool) -> Void) -> UIMenu {
        func item(_ t: String, _ i: String, _ f: @escaping () -> Void) -> UIAction { UIAction(title: t, image: UIImage(systemName: i)) { _ in f() } }
        let last = r.map(keeping) ?? t.map(keeping) ?? artist.map { keeping(radio: $0) } ?? []
        let put = t.map { t in model.adding { [t] } } ?? r.map { r in r.kind == .album ? model.adding { model.songs(r) } : [] } ?? [], mine = r.map(model.editing) ?? []
        let radio = t.map { t in { model.startRadio(t) } } ?? artist.map { a in { model.startRadio(a) } }
        return UIMenu(children: [item(Say.play, "play.fill", play), item(Say.playNext, "text.insert") { add(true) }, item(Say.addToQueue, "text.append") { add(false) }] + (t.map { t in [model.isLiked(t) ? item(Say.unlike, "heart.slash") { Touch.tap(); model.like(t) } : item(Say.like, "heart") { Touch.tap(); model.like(t) }] } ?? []) + (radio.map { [item(Say.startRadio, Self.waves, $0)] } ?? []) + (put.isEmpty ? [] : [UIMenu(options: .displayInline, children: put)]) + (last.isEmpty ? [] : [UIMenu(options: .displayInline, children: last)]) + (mine.isEmpty ? [] : [UIMenu(options: .displayInline, children: mine)]))
    }

    static func keeping(_ r: Record) -> [UIAction] { model.keeping(r).map(action) }
    static func keeping(_ t: Track) -> [UIAction] { model.keeping(t).map(action) }
    static func keeping(radio a: String, tile: Bool = false) -> [UIAction] { model.keeping(radio: a, tile: tile).map(action) }
    private static func action(_ k: Keeping) -> UIAction { UIAction(title: k.name, image: UIImage(systemName: k.icon)) { _ in if k.begins { Touch.tap() }; k.act() } }

    override func mention(_ words: String) { screens?.say(words) }

    func add(_ l: [Portion], next: Bool, from: UIView?) {
        let l = put(l, next: next)
        guard let first = l.first else { return }
        Touch.tap()
        queueChanged()
        player.prepare()
        announce(next ? Say.playingNext : Say.addedToQueue)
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

    override func start(_ l: [Record]) {
        guard let r = l.first else { return }
        begin(l, at: r.start, from: r.from)
    }

    override func play(radio a: String) {
        Touch.tap()
        super.play(radio: a)
        announce(Say.radioOf(a))
    }

    override func startRadio(_ artist: String) {
        if offline, !downloads.ready(radio: artist).isEmpty { return play(radio: artist) }
        Touch.tap()
        super.startRadio(artist)
        announce(Say.radioOf(artist))
    }

    override func startRadio(_ t: Track) {
        Touch.tap()
        super.startRadio(t)
        announce(Say.radioOf(t.title))
    }

    override func follow() {
        let was = nowRecord
        nowRecord = player.song?.record
        super.follow()
        // The player starts right after this, and a call may have taken the sound away meanwhile.
        if player.song != nil, player.room == nil { try? AVAudioSession.sharedInstance().setActive(true) }
        interrupted = false
        room?.follow(from: was)
        dress()
    }

    override func toggle() {
        interrupted = false
        if !player.playing, player.room == nil { try? AVAudioSession.sharedInstance().setActive(true) }
        super.toggle()
    }

    private func dress() {
        guard let s = player.song else { return }
        Task {
            guard let i = await art.load(s.album, ArtStore.large), player.song?.album.id == s.album.id else { return }
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = Device.picture(i)
        }
    }

    @ObservationIgnored private var task = UIBackgroundTaskIdentifier.invalid
    /// iOS only leaves the app running out of sight while there's sound. This buys about half a minute to get more of it.
    private func stayAwake(_ on: Bool) {
        let was = task
        task = .invalid
        if on {
            task = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.stayAwake(false) } }
        }
        if was != .invalid { UIApplication.shared.endBackgroundTask(was) }
    }

    private func pause() {
        guard player.playing, player.room == nil else { return }
        player.toggle()
        player.log("taken")
    }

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
        MPRemoteCommandCenter.shared().changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let to = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            DispatchQueue.main.async { self?.player.seek(to) }
            return .success
        }
    }
}
