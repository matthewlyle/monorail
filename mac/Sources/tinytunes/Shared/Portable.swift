import AVFoundation
import Network
import Observation

/// Music that comes along: downloads, being offline, and what can play then. Each app's `Model` is built on this.
@Observable class Portable: Music {
    let downloads = Downloads()
    enum Net { case none, mobile, wifi }
    /// What this device is connected to, unless you chose to be offline.
    var net: Net { staysOffline ? .none : reach }
    private var reach = Net.wifi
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
    override var mayCover: Bool { net == .wifi }
    @ObservationIgnored private let paths = NWPathMonitor()
    @ObservationIgnored private var settling: Task<Void, Never>?

    override init() {
        super.init()
        player.source = { [weak self] t, at, plain in self?.source(t, at, plain) }
        downloads.start(self)
        paths.pathUpdateHandler = { [weak self] p in
            let n = p.status != .satisfied ? Net.none : p.usesInterfaceType(.cellular) ? .mobile : .wifi
            DispatchQueue.main.async { self?.reached(n) }
        }
        paths.start(queue: .main)
        player.around = { [weak self] in (self.map { "\($0.net)" } ?? "none", Device.isAway) }
        player.hurried = { [weak self] in self?.downloads.wait($0) }
        // Without a connection, songs that are here follow.
        player.stranded = { [weak self] in self.map { s in s.offline && (s.queue + s.after).contains { s.canPlay($0.track) } } ?? false }
    }

    // MARK: The connection

    /// A moment without one doesn't count: an iPhone moving from Wi-Fi to mobile data, or a Mac waking up.
    private func reached(_ n: Net) {
        settling?.cancel()
        guard n != reach else { return }
        settling = Task {
            if n == .none { try? await Task.sleep(for: .seconds(Device.wait)) }
            guard !Task.isCancelled else { return }
            reach = n
            player.log("moved")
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

    /// Checks say what to be connected to.
    func pretend(_ n: Net) {
        paths.cancel()
        reached(n)
    }

    func shifted() {
        if offline { rethink() } else {
            // The next song may have to be another size.
            player.moved()
            downloads.check()
            askAgain()
            coverRest()
        }
        speakers.find()
    }

    override func update() async {
        guard !staysOffline || lists.library.albums.isEmpty else { return }
        await super.update()
        downloads.check()
    }

    // MARK: Playing

    /// A song from this device. Nil for the one on the server.
    func source(_ t: Track, _ at: Double, _ plain: Bool) -> (item: AVPlayerItem, feed: Feed?)? {
        downloads.file(t).map { (AVPlayerItem(url: $0), nil) }
    }

    /// Without a connection, a song that has already loaded still plays. Choosing to be offline leaves that out.
    override func canPlay(_ t: Track) -> Bool { !offline || downloads.has(t) || !staysOffline && player.holds(t) }
    override var downloaded: Set<String> { downloads.whole }
    override var playable: (songs: [String], albums: [String])? {
        guard offline else { return nil }
        let held = staysOffline ? nil : (queue + after).first { player.holds($0.track) }
        return (downloads.here + (held.map { [$0.track.id] } ?? []), Array(downloads.some))
    }

    /// Plays a downloaded radio, from a different one of the artist's songs each time.
    func play(radio a: String) {
        let l = offline ? downloads.ready(radio: a) : downloads.songs(radio: a)
        guard !l.isEmpty else { return }
        let i = l.indices.filter { lists.byID[l[$0].album]?.artist == a }.randomElement() ?? 0
        startRadio(a, with: Array(l[i...] + l[..<i]))
    }

    override func startRadio(_ artist: String) {
        if offline, !downloads.ready(radio: artist).isEmpty { return play(radio: artist) }
        super.startRadio(artist)
    }

    // MARK: The log

    /// A file with how playback went, to share. Nothing leaves this device until then.
    func playbackLog() async -> URL? {
        let v = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        let about = "\(Device.name), \(ProcessInfo.processInfo.operatingSystemVersionString), Monorail \(v)"
        let f = URL.temporaryDirectory.appending(path: Say.playbackLogFile + ".txt")
        guard let t: String = try? await engine.call("log_text", ["about": about, "zone": TimeZone.current.secondsFromGMT()]), (try? t.write(to: f, atomically: true, encoding: .utf8)) != nil else { return nil }
        return f
    }

    // MARK: What's here

    func can(_ r: Record) -> Bool {
        guard offline else { return true }
        return r.kind == .album ? downloads.some.contains(r.id) : downloads.isWanted(r) ? downloads.progress(r) > 0 : r.albums.contains { downloads.some.contains($0) } && songs(r).contains(where: downloads.has)
    }
    func can(_ g: Go) -> Bool {
        switch g {
        case .record(let r): can(r)
        case .collection(.picked): !picked.isEmpty
        case .collection(let c): !offline || c.albums.contains { downloads.some.contains($0) }
        case .artist(let a): !offline || downloads.some.contains { lists.byID[$0]?.artist == a }
        case .new: !offline
        }
    }

    func here(_ l: [Entry]) -> [Entry] {
        guard offline else { return l }
        return l.compactMap { e in
            guard can(e.go) else { return nil }
            guard case .collection(let c) = e.go else { return e }
            let a = c.albums.filter(downloads.some.contains)
            return Entry(go: e.go, title: e.title, sub: Say.albums(a.count), covers: a.prefix(3).compactMap { lists.byID[$0] }, look: e.look)
        }
    }

    /// Everything you chose to download, newest first. The songs you picked one at a time share a tile, before the rest.
    var saved: [Entry] {
        let l = picked, albums = l.compactMap { lists.byID[$0.album] }.reduce(into: [Album]()) { a, b in if !a.contains(where: { $0.id == b.id }) { a.append(b) } }
        let songs = albums.isEmpty ? [] : [Entry(go: .collection(.picked), title: Collection.picked.title, sub: Say.songs(l.count), covers: albums.count == 1 ? albums : [0, 1, 2, 3].map { albums[albums.count == 2 && $0 > 1 ? 3 - $0 : $0 % albums.count] }, look: .mosaic)]
        return songs + downloads.wants.reversed().filter { $0.song == nil }.compactMap { w in
            if w.radio {
                let n = (offline ? downloads.ready(radio: w.id) : downloads.songs(radio: w.id)).count
                return n == 0 ? nil : lists.face(w.id).map { Entry(go: $0.go, title: $0.title, sub: Say.radio + dot + Say.songs(n), covers: $0.covers, look: .face, photo: $0.photo) }
            }
            let e = w.playlist ? lists.library.playlists.first { $0.id == w.id }.flatMap { lists.tile($0) }
                : lists.byID[w.id].map { Entry(go: .record(Lists.record($0)), title: $0.title, sub: $0.artist, covers: [$0], look: .cover) }
            return e.flatMap { here([$0]).first }
        }
    }
    /// The songs you picked one at a time, or the ones that are here when there's no connection.
    var picked: [Track] { offline ? downloads.picked.filter(downloads.has) : downloads.picked }

    /// How much of something you chose to download is still missing, and the words for that. Nil once it's all here.
    func arriving(_ g: Go) -> (left: Double, words: String?) {
        let d = downloads
        func left(_ s: Downloads.State, _ p: Double) -> (Double, String?) {
            let left = max(0.001, 1 - p)
            return switch s {
            case .none, .done: (0, nil)
            case .going(let n, let all): (left, Say.of(n, all))
            case .waiting: (left, d.needsWiFi ? Say.waitingWiFi : Say.waiting)
            case .stuck: (left, Say.couldntFinish)
            case .full: (left, Say.noSpace)
            }
        }
        switch g {
        case .artist(let a): return left(d.state(radio: a), d.progress(radio: a))
        case .record(let r): return left(d.state(r), d.progress(r))
        default:
            let l = picked, here = l.count { d.mark($0) == .here }
            return (0, here == l.count ? nil : Say.of(here, Say.songs(l.count)))
        }
    }

    // MARK: Keeping

    var canGetSongs: Bool { mayDownload && !offline }

    /// What a menu offers to do about a download.
    struct Keeping {
        let name: String, icon: String
        /// It starts one, which is felt on iPhone.
        var begins = false
        let act: () -> Void
    }

    func keeping(_ r: Record) -> [Keeping] {
        let d = downloads, stop = Keeping(name: Say.stopDownloading, icon: "xmark") { d.remove(r) }
        return switch d.state(r) {
        case .none: mayDownload ? [Keeping(name: Say.download, icon: "arrow.down", begins: true) { d.keep(r) }] : []
        case .done: [Keeping(name: Say.removeDownload, icon: "trash") { d.remove(r) }]
        case .stuck, .full: [again, stop]
        case .going, .waiting: [stop]
        }
    }

    /// The same for one song. One that comes with its album or a playlist is kept and removed with that.
    func keeping(_ t: Track) -> [Keeping] {
        let d = downloads, stop = Keeping(name: Say.stopDownloading, icon: "xmark") { d.remove(t) }
        if d.isCovered(t) { return [] }
        return switch d.mark(t) {
        case .none: mayDownload ? [Keeping(name: Say.download, icon: "arrow.down", begins: true) { d.keep(t) }] : []
        case .here: [Keeping(name: Say.removeDownload, icon: "trash") { d.remove(t) }]
        case .stuck, .full: [again, stop]
        case .coming, .waiting: [stop]
        }
    }

    func keeping(radio a: String, tile: Bool = false) -> [Keeping] {
        let d = downloads, stop = Keeping(name: tile ? Say.stopDownloading : Say.stopRadio, icon: "xmark") { d.remove(radio: a) }
        return switch d.state(radio: a) {
        case .none: !canGetSongs ? [] : [Keeping(name: Say.downloadRadio, icon: "arrow.down", begins: true) { self.download(radio: a) }]
        case .done: (tile && canGetSongs ? [Keeping(name: Say.getNewSongs, icon: "arrow.clockwise", begins: true) { self.download(radio: a, shown: true) }] : []) + [Keeping(name: tile ? Say.removeDownload : Say.removeRadio, icon: "trash") { d.remove(radio: a) }]
        case .stuck, .full: [again, stop]
        case .going, .waiting: [stop]
        }
    }

    private var again: Keeping { Keeping(name: Say.tryAgainMenu, icon: "arrow.clockwise") { self.downloads.retry() } }

    /// Its tile on Home and its artist's page show how far it is. From anywhere else, a few words say it has begun.
    func download(radio a: String, shown: Bool = false) {
        let waits = net == .mobile && !downloads.roams
        if !shown || waits { mention(waits ? Say.radioOnWiFi(a) : Say.downloadingRadioOf(a)) }
        Task { if await !downloads.keep(radio: a) { mention(Say.couldntDownloadRadio(a)) } }
    }

    /// Says something in passing.
    func mention(_ words: String) { say(Notice(text: words)) }

    // MARK: Changes that downloads follow

    override func relocated() { downloads.relocated() }
    override func perksChanged() { downloads.retry() }

    override func switched() {
        // Signing out leaves nothing behind. Another library shows its own downloads.
        if stage == .ready { downloads.open() } else { downloads.clear(); staysOffline = false }
    }

    override func likesChanged() {
        // With Liked Songs downloaded, a new one comes too. One that left goes when the library is next read, so a wrong tap costs nothing.
        if beat?.on == true, let p = lists.liked, downloads.state(lists.record(p)) != .none { downloads.check() }
    }
    override func playlistsChanged(_ id: String?, settled: Bool) { if settled { downloads.check() } }
}

extension Collection {
    /// Stands for the songs you picked one at a time.
    static let picked = Collection(id: "picked", title: Say.songsTitle, albums: [], added: 0)
}
