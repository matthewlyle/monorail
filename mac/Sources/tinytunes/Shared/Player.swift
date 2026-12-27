import AVFoundation
import MediaPlayer
import Observation
import SwiftUI

/// Plays one song at a time, on this device or in a room. The next one waits in a second player with its start already loaded, so skipping doesn't wait.
@Observable final class Player {
    private(set) var song: Queued? { didSet { if song?.id != oldValue?.id { told = false } } }
    private(set) var playing = false
    private(set) var seconds = 0.0 { didSet { tally(seconds - oldValue); if song != nil, abs(seconds - noted) >= 10 { note(); tell() } } }
    private(set) var forward = true
    /// Milliseconds from asking for a song to hearing it.
    @ObservationIgnored private(set) var startTimes: [Double] = []

    @ObservationIgnored var changed: () -> Void = {}
    /// Move along the queue, forward or back, and say what to play. `upcoming` only looks.
    @ObservationIgnored var next: () -> Queued? = { nil }
    @ObservationIgnored var previous: () -> Queued? = { nil }
    @ObservationIgnored var upcoming: () -> Track? = { nil }
    /// Everything that follows, which a room is given so it can play on without the app.
    @ObservationIgnored var ahead: () -> [Queued] = { [] }
    /// The room went to a song in the list by itself. It returns that song, and whether it was further on.
    @ObservationIgnored var reached: (Int) -> (Queued, Bool)? = { _ in nil }
    /// The room came to the end of the list by itself.
    @ObservationIgnored var over: () -> Void = {}
    @ObservationIgnored var kept: () -> Void = {}
    @ObservationIgnored var heard: (Queued, Double) -> Void = { _, _ in }
    @ObservationIgnored var noting: (Queued, Double) -> Void = { _, _ in }
    @ObservationIgnored private var noted = 0.0
    /// Enough of a song has been heard for Plex to count it as played.
    /// `live` is false for one that was over before the app knew.
    @ObservationIgnored var counted: (_ s: Queued, _ live: Bool) -> Void = { _, _ in }
    @ObservationIgnored private(set) var told = false
    /// The room it plays in, or nil for this device.
    private(set) var room: Room?
    /// The room has been asked for a song and isn't playing it yet.
    private(set) var waiting = false
    /// The room can't be used any more, and why. The music is paused on this device by then.
    @ObservationIgnored var lost: (String) -> Void = { _ in }
    /// A room has been let go of, with the ones that joined it.
    @ObservationIgnored var parted: (Room) -> Void = { _ in }
    /// The Sonos app took the first room out, and another carries on: which one was it, and which is it now?
    @ObservationIgnored var heir: (Room, String) -> Room? = { _, _ in nil }
    /// Another way to get a song than its own file on the server, from a given second.
    /// `plain` asks for one that isn't made smaller, because that didn't work.
    @ObservationIgnored var source: (_ t: Track, _ at: Double, _ plain: Bool) -> (item: AVPlayerItem, feed: Feed?)? = { _, _, _ in nil }
    /// There has been no sound for a while. It says whether something else can play instead.
    @ObservationIgnored var stranded: () -> Bool = { false }
    /// The song has run out of sound and waits for more, or no longer does.
    @ObservationIgnored var starved: (Bool) -> Void = { _ in }
    /// The song, and the next one, when the server makes them smaller.
    @ObservationIgnored private var feed: Feed?
    @ObservationIgnored private var nextFeed: Feed?
    private var base: Double? { feed?.from }
    @ObservationIgnored private var minder: Task<Void, Never>?
    /// How much of the song had arrived, when that last changed, and how long to wait for more before asking again.
    @ObservationIgnored private var got = (0.0, when: ContinuousClock.now, patience: 6.0)
    /// Seconds to have in hand before it goes on. Each time it runs out, more.
    @ObservationIgnored private var enough = 3.0
    @ObservationIgnored private var silent: ContinuousClock.Instant? { didSet { if (silent == nil) != (oldValue == nil) { starved(silent != nil) } } }
    @ObservationIgnored private var plain: Set<String> = []
    /// The song has little in hand, so nothing else should use the connection. Said whenever it changes.
    @ObservationIgnored var hurried: (Bool) -> Void = { _ in }
    @ObservationIgnored private var hurry = false { didSet { if hurry != oldValue { hurried(hurry) } } }
    /// What the device is connected to, and whether the app is out of sight, for the log.
    @ObservationIgnored var around: () -> (net: String, away: Bool) = { ("wifi", false) }
    /// The sound isn't there though it should be: since when, why, where in the song, and whether the log has it.
    @ObservationIgnored private var hush: (since: ContinuousClock.Instant, why: String, second: Double, said: Bool)?
    @ObservationIgnored private var jumped = ContinuousClock.now - .seconds(60)
    @ObservationIgnored var volume: Float { didSet { now.volume = volume; after.volume = volume; settings.set(volume, forKey: "volume") } }
    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private let art: ArtStore
    @ObservationIgnored private var now = AVPlayer()
    @ObservationIgnored private var after = AVPlayer()
    @ObservationIgnored private var nextID: String?
    /// Jumps on this device that haven't landed. Until then its clock still shows the old place.
    @ObservationIgnored private var jumping = 0
    @ObservationIgnored private var ticker: Any?
    @ObservationIgnored private var watch: [NSKeyValueObservation] = []
    @ObservationIgnored private var ending: (any NSObjectProtocol)?
    @ObservationIgnored private var asked: ContinuousClock.Instant?
    private enum Place: Equatable { case here, room(Room) }
    @ObservationIgnored private var old: Place?
    @ObservationIgnored private var giving: Room?
    var isHere: Bool { now.timeControlStatus == .playing }
    /// Goes up with each new song or place, so an answer about an old one is ignored.
    @ObservationIgnored private var turn = 0
    /// Orders for the room, one after another.
    @ObservationIgnored private var orders: Task<Void, Never>?
    @ObservationIgnored private var busy = 0
    @ObservationIgnored private var aim: Task<Void, Never>?
    /// The room doesn't have this song, so playing means sending it.
    @ObservationIgnored private var cold = true
    @ObservationIgnored private var mark: (at: Double, when: ContinuousClock.Instant) = (0, .now)
    /// The list the room was given last. Nil when that has to be looked at again.
    @ObservationIgnored private var given: [Int]?
    /// The room was sent a song and hasn't been seen playing it.
    @ObservationIgnored private var fresh = false
    @ObservationIgnored private var word = ContinuousClock.now
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var awake: (any NSObjectProtocol)?

    init(engine: Engine, art: ArtStore) {
        self.engine = engine
        self.art = art
        volume = settings.object(forKey: "volume") as? Float ?? 1
        now.volume = volume
        after.volume = volume
        commands()
    }

    func play(_ s: Queued, forward: Bool = true, from: Double = 0) {
        if let song, song.track.album != s.track.album { note() }
        heardAgain("left")
        noted = from
        asked = .now
        self.forward = forward
        if room != nil {
            song = s
            playing = true
            send(s, at: from)
            publish()
            return changed()
        }
        if from > 0 {
            song = s
            seconds = from
            playing = true
            load(s, at: from)
            publish()
            return changed()
        }
        leave()
        if nextID == s.track.id {
            swap(&now, &after)
            feed = nextFeed
        } else if let (item, f) = item(s.track) {
            now.replaceCurrentItem(with: item)
            feed = f
        }
        dropNext()
        song = s
        seconds = 0
        playing = true
        follow()
        now.playImmediately(atRate: 1)
        publish()
        changed()
    }

    func toggle() {
        guard song != nil else { return }
        playing.toggle()
        // The time spent paused isn't part of the wait.
        if playing, asked != nil { asked = .now }
        if !playing { note(); heardAgain("left") }
        if room != nil {
            settle()
            if !playing { order("room_pause") } else if cold { send(song!, at: seconds) } else {
                mark = (seconds, .now)
                order("room_resume") { [weak self] e in if e == "refused", let self, let s = song { send(s, at: seconds) } else if let e { self?.trouble(e) } }
            }
            return publish()
        }
        playing ? now.play() : now.pause()
        publish()
    }

    func skip(_ by: Int) {
        guard song != nil else { return }
        if by > 0 { if let n = next() { play(n) } else { stop() }; return }
        if seconds <= 3, let p = previous() { play(p, forward: false) } else { seek(0) }
    }

    func seek(_ to: Double) {
        seconds = to
        jumped = .now
        if room != nil {
            settle()
            mark = (to, .now)
            // Dragging sends only where it ends up.
            aim?.cancel()
            aim = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(180))
                guard let self, !Task.isCancelled else { return }
                aim = nil
                publish()
                if cold { return }
                order("room_seek", ["to": to]) { [weak self] e in
                    guard let self, let e else { return }
                    guard e == "refused", let s = song else { return trouble(e) }
                    // A song the server converts is sent again from there. Paused, that waits for Play.
                    playing ? send(s, at: to) : (cold = true)
                }
            }
            return
        }
        jump(to)
        publish()
    }

    private func jump(_ to: Double) {
        // Past what has arrived, it's asked for again from there.
        if let f = feed, let s = song, to < f.from || to > f.from + (f.fed?.seconds ?? 0) - 1 { return load(s, at: to) }
        jumping += 1
        let item = now.currentItem
        now.seek(to: CMTime(seconds: to - (base ?? 0), preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { if let self, self.now.currentItem === item { self.jumping = max(0, self.jumping - 1) } }
        }
    }

    /// Stops, and remembers how far the song got.
    func putAway() {
        note()
        stop()
    }

    /// Goes on with a song that was put away. `told` is whether it already counted as played.
    func bringBack(_ s: Queued, at: Double, told: Bool, playing on: Bool) {
        if room != nil, !on {
            song = s
            seconds = at
            noted = at
            cold = true
            publish()
            changed()
        } else {
            play(s, from: at)
            if !on { toggle() }
        }
        self.told = told
    }

    func stop() {
        heardAgain("left")
        settle()
        if room != nil { drop(room!) } else { leave() }
        now.replaceCurrentItem(with: nil)
        feed = nil
        hurry = false
        dropNext()
        song = nil
        playing = false
        kept()
        changed()
        tell()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func item(_ t: Track, at: Double = 0) -> (AVPlayerItem, Feed?)? {
        if let s = source(t, at, plain.contains(t.id)) { return s }
        nonisolated struct Stream: Decodable, Sendable { let url: URL, token: String }
        guard let s: Stream = try? engine.now("stream", ["part": t.part]) else { return nil }
        // The token goes in a header, never in the address.
        return (AVPlayerItem(asset: AVURLAsset(url: s.url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["X-Plex-Token": s.token]])), nil)
    }

    private func leave() {
        if let ticker { now.removeTimeObserver(ticker) }
        ticker = nil
        if let ending { NotificationCenter.default.removeObserver(ending) }
        ending = nil
        watch = []
        minder?.cancel()
        silent = nil
        // One on a connection that's gone may never land.
        jumping = 0
        now.pause()
    }

    private func dropNext() {
        after.replaceCurrentItem(with: nil)
        (nextFeed, nextID) = (nil, nil)
    }

    private func follow() {
        ticker = now.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { if let self, self.playing, self.jumping == 0 { self.seconds = max(0, t.seconds + (self.base ?? 0)) } }
        }
        ending = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: now.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(1) }
        }
        (got, enough) = ((0, .now, 6), 3)
        minder = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.mind()
            }
        }
        watch = [now.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            let started = p.timeControlStatus == .playing
            DispatchQueue.main.async {
                guard let self, self.now === p else { return }
                if started { self.heardAgain("back"); self.began() } else { self.hushed() }
            }
        }]
        guard feed != nil, let item = now.currentItem else { return }
        watch.append(item.observe(\.status, options: [.initial, .new]) { [weak self] i, _ in
            let failed = i.status == .failed, code = (i.error as NSError?)?.code ?? 0
            DispatchQueue.main.async { if failed, let self, self.now.currentItem === i { self.log("failed", ["code": code]); self.unmake() } }
        })
    }

    /// The server couldn't make it smaller, so its own file has to do.
    private func unmake() {
        guard let s = song, plain.insert(s.track.id).inserted else { return skip(1) }
        load(s, at: seconds)
    }

    /// How far into a song is here, by the song's own clock, and whether that's to its end.
    private func here(_ p: AVPlayer, _ f: Feed?, _ ms: Int) -> (to: Double, whole: Bool) {
        if let f { return f.fed.map { (f.from + $0.seconds, $0.done) } ?? (0, false) }
        guard let i = p.currentItem else { return (0, false) }
        if (i.asset as? AVURLAsset)?.url.isFileURL == true { return (Double(ms) / 1000, true) }
        let to = loaded(i)
        return (to, to > Double(ms) / 1000 - 1)
    }

    private func loaded(_ i: AVPlayerItem) -> Double {
        let at = i.currentTime().seconds
        return i.loadedTimeRanges.map(\.timeRangeValue).last { $0.start.seconds <= at + 1 }?.end.seconds ?? 0
    }

    /// Once a second. Apple's player tries a broken connection once more and then stays silent, without saying so, so this asks for the song again.
    private func mind() {
        guard let s = song, room == nil, playing else {
            hurry = false
            return silent = nil
        }
        prepare()
        let has = here(now, feed, s.track.ms)
        hurry = (try? engine.now("ahead", ["seconds": max(0, has.to - seconds), "whole": has.whole])) ?? false
        if let h = hush, !h.said, .now - h.since > .seconds(1) {
            hush?.said = true
            log("quiet", ["why": h.why, "second": h.second])
        }
        let to = has.to
        if to != got.0 { got = (to, .now, 6) }
        if now.timeControlStatus == .playing { return silent = nil }
        let i = now.currentItem, hand = i?.status == .readyToPlay ? loaded(i!) - i!.currentTime().seconds : 0
        // Something other than this app paused it, so it isn't this app's to start again.
        if now.timeControlStatus == .paused, hand > 1 {
            if hush != nil { log("taken") }
            hush = nil
            return silent = nil
        }
        let since = silent ?? .now
        silent = since
        // Left alone, it can wait for most of the song.
        if hand > max(0.5, min(enough, left - 1)) {
            enough = min(20, enough * 2)
            return now.playImmediately(atRate: 1)
        }
        if .now - since > .seconds(15), stranded() {
            heardAgain("next")
            return skip(1)
        }
        // Music that comes back much later would be a surprise.
        if .now - since > .seconds(120) {
            heardAgain("paused")
            return toggle()
        }
        // A connection that was refused costs little to try again. One that's only slow would have to begin again.
        let refused = i?.status == .failed
        guard feed == nil, .now - since > .seconds(1.5), .now - got.when > .seconds(refused ? 1.5 : got.patience) else { return }
        let patience = refused ? got.patience : min(20, got.patience * 1.5), was = silent
        load(s, at: seconds)
        got.patience = patience
        silent = was
    }

    private func hushed() {
        guard hush == nil, playing, room == nil, song != nil else { return }
        hush = (.now, asked != nil ? "start" : .now - jumped < .seconds(2) ? "jump" : "dry", seconds, false)
    }

    private func heardAgain(_ end: String) {
        guard let h = hush else { return }
        hush = nil
        let after = (ContinuousClock.now - h.since) / .seconds(1)
        // A start is logged by itself, and nobody hears a moment.
        guard h.said || h.why == "dry" && after > 0.3, h.why != "start" || end != "back" else { return }
        log("heard", ["why": h.why, "second": h.second, "after": after, "end": end])
    }

    func log(_ what: String, _ more: [String: any Sendable] = [:]) {
        let a = around(), kind = feed != nil ? "smaller" : (now.currentItem?.asset as? AVURLAsset)?.url.isFileURL == true ? "here" : "whole"
        let e: [String: any Sendable] = ["what": what, "at": Int(Date.now.timeIntervalSince1970 * 1000), "net": a.net, "kind": kind, "away": a.away]
        Task { [engine] in let _: Done? = try? await engine.call("log", e.merging(more) { $1 }) }
    }

    /// Whether the next song is already loaded nearly to its end, so it plays without a connection.
    func holds(_ t: Track) -> Bool { nextID == t.id && here(after, nextFeed, t.ms).to > Double(t.ms) / 1000 * 0.9 }

    private func began() {
        guard let asked else { return }
        let d = ContinuousClock.now - asked
        startTimes.append(Double(d.components.seconds) * 1e3 + Double(d.components.attoseconds) / 1e15)
        log("began", ["after": d / .seconds(1)])
        self.asked = nil
        guard let s = song else { return }
        heard(s, seconds)
        prepare()
    }

    /// A song that's all but over is left at its start.
    private func note() {
        guard let s = song else { return }
        noted = seconds
        noting(s, Double(s.track.ms) / 1000 - seconds < 10 ? 0 : seconds)
    }

    /// A song counts once nine tenths of it has gone by, the same as in Plex's own apps. A jump on its own doesn't count.
    private func tally(_ by: Double) {
        guard !told, playing, by > 0, by < 5, let s = song, s.track.ms > 0, seconds >= Double(s.track.ms) / 1000 * 0.9 else { return }
        told = true
        counted(s, true)
    }

    /// Loads whatever comes next. Called again when the queue changes, and while a song plays.
    /// On a weak signal two at once are more than it can carry, so the song that's playing goes first.
    /// A file can be shorter than Plex says, and never look whole, so the last seconds don't wait for that.
    func prepare() {
        guard let s = song, asked == nil else { return }
        if room != nil { return fill() }
        let t = upcoming(), (to, whole) = here(now, feed, s.track.ms), ahead = to - seconds
        if nextID != nil, t?.id != nextID || after.currentItem?.status == .failed { dropNext() }
        if let t, nextID != nil, !whole, ahead < 10, left > 5, !here(after, nextFeed, t.ms).whole { dropNext() }
        guard let t, nextID == nil, whole || ahead > 60 || left < 5, let (i, f) = item(t) else { return }
        after.replaceCurrentItem(with: i)
        (nextFeed, nextID) = (f, t.id)
    }

    /// Gives the room everything that follows. A long list goes in parts, with other orders in between.
    private func fill() {
        kept()
        guard !cold, !waiting else { return }
        let l = ahead(), ids = l.map(\.id)
        guard ids != given else { return }
        given = ids
        order("room_fill", ["songs": l.map(payload)]) { [weak self] e in
            guard let self, let e else { return }
            given = nil
            // Anything else is tried again by `listen`.
            if e == "more" { fill() }
        }
    }

    /// The music carries on somewhere else. Where it is now keeps playing until the new place is ready, so there's no silence.
    func move(to r: Room?) {
        guard r != room else { return }
        let was = playing, over = was && r != nil && (old != nil || room == nil || !cold && !waiting) && aim == nil && left > 15
        if let o = old {
            let tried = room!
            Task { [engine] in let _: Done? = try? await engine.call("room_leave", ["room": tried.id]) }
            drop(tried)
            if o == (r.map(Place.room) ?? .here) { return stay(o) }
            if !over { settle() }
        } else {
            // A jump that hasn't landed yet still counts.
            if room == nil, song != nil, now.currentItem != nil, jumping == 0 { seconds = max(0, now.currentTime().seconds + (base ?? 0)) }
            old = room.map(Place.room) ?? .here
            if !over { settle() }
        }
        asked = nil
        enter(r)
        guard let s = song else { return }
        if r == nil { load(s, at: seconds) } else if was { send(s, at: seconds, moving: over) }
        publish()
    }

    private func enter(_ r: Room?) {
        room = r
        if r != nil { hurry = false }
        turn += 1
        aim?.cancel()
        aim = nil
        waiting = false
        cold = true
        dropNext()
        given = nil
        listener?.cancel()
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        // Hidden behind other windows, macOS would slow the timers that follow the room.
        awake = r == nil ? nil : ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: Say.playingInAnotherRoom)
        if r != nil { listen() }
    }

    private func settle() {
        switch old {
        case .here:
            leave()
            now.replaceCurrentItem(with: nil)
            feed = nil
            dropNext()
        case .room(let r): release(r)
        case nil: break
        }
        old = nil
    }

    private func stay(_ o: Place) {
        old = nil
        if case .room(let r) = o { enter(r) } else { enter(nil) }
        cold = false
        prepare()
        publish()
    }

    private func load(_ s: Queued, at: Double) {
        leave()
        let i = item(s.track, at: at)
        now.replaceCurrentItem(with: i?.0)
        feed = i?.1
        if feed == nil { jump(at) }
        follow()
        if playing { now.playImmediately(atRate: 1) }
        prepare()
    }

    /// The server is somewhere else, or songs have to be another size.
    func moved() {
        let _: Done? = try? engine.now("feed_again")
        // One that's all here stays, whatever its size.
        if let t = upcoming(), nextID == t.id, here(after, nextFeed, t.ms).whole {} else { dropNext() }
        if room == nil, playing, feed == nil, let s = song, now.timeControlStatus != .playing { load(s, at: seconds) } else { prepare() }
    }

    /// Before quitting. A room that's playing carries on with everything that follows. One that isn't is let go of, and the key comes off it.
    func quit() {
        tell(quitting: true)
        guard let room else { return }
        if let giving { let _: Done? = try? engine.now("room_leave", ["room": giving.id]) }
        if case .room(let r) = old { let _: Done? = try? engine.now("room_leave", ["room": r.id]) }
        guard playing, !cold, !waiting, old == nil else {
            let _: Done? = try? engine.now("room_leave", ["room": room.id])
            self.room = nil
            return kept()
        }
        kept()
        // Whatever hasn't been sent yet goes now. A speaker that's slow to answer doesn't keep the app open.
        let l = ahead(), end = ContinuousClock.now + .seconds(3)
        guard busy > 0 || l.map(\.id) != given else { return }
        while ContinuousClock.now < end, (try? engine.now("room_fill", ["room": room.id, "songs": l.map(payload)]) as Bool) == true {}
    }

    func pickUp(_ r: Room, _ s: Queued, at: Double, ago: Double, told: Bool, playing on: Bool, _ now: RoomState) {
        enter(r)
        song = s
        self.told = told
        playing = on
        cold = false
        mark = (at, .now - .seconds(ago))
        heard(now, after: .seconds(max(ago, 60)))
        if song?.id == s.id, !playing || now.at < Double(s.track.ms) / 1000 { seconds = now.at }
        publish()
        changed()
        prepare()
    }

    private func payload(_ q: Queued) -> [String: any Sendable] {
        ["item": q.id, "id": q.track.id, "part": q.track.part, "title": q.track.title, "artist": q.artist, "album": q.album.title]
    }

    /// Sends something to the room after whatever was sent before. If the song has changed by then, it isn't sent.
    private func order(_ op: String, _ args: [String: any Sendable] = [:], then: @escaping (String?) -> Void = { _ in }) {
        guard let room else { return }
        let before = orders, mine = turn
        busy += 1
        orders = Task {
            await before?.value
            defer { busy -= 1 }
            guard mine == turn else { return }
            var failed: String?
            do {
                let args = args.merging(["room": room.id]) { $1 }
                if op == "room_fill" { if try await engine.call(op, args) as Bool { failed = "more" } } else { let _: Done? = try await engine.call(op, args) }
            } catch { failed = (error as? EngineError)?.code ?? "refused" }
            if ProcessInfo.processInfo.environment["TINYTUNES_BENCH"] != nil, let failed, failed != "more" { print("  \(op): \(failed)") }
            if mine == turn { then(failed) }
        }
    }

    private func send(_ s: Queued, at: Double, moving: Bool = false) {
        if !moving { settle() }
        turn += 1
        aim?.cancel()
        aim = nil
        given = nil
        waiting = true
        cold = false
        seconds = at
        order("room_play", ["song": payload(s), "at": at, "moving": moving]) { [weak self] e in
            guard let self else { return }
            if let e, let o = old, let r = room {
                drop(r)
                stay(o)
                return lost(e == "no-speaker" ? Say.cantReachRoom(r.name) : Say.cantPlaySong(r.name))
            }
            waiting = false
            settle()
            if let e { return trouble(e) }
            mark = (seconds, .now)
            fresh = true
            if asked != nil { began() } else { prepare() }
        }
    }

    /// Lets go of a room, whatever else is going on.
    private func drop(_ r: Room) {
        turn += 1
        aim?.cancel()
        aim = nil
        waiting = false
        cold = true
        given = nil
        release(r)
    }

    /// Another room plays along, or stops. It says whether that worked.
    func join(_ r: Room, _ on: Bool) async -> Bool {
        guard let lead = room else { return false }
        let before = orders
        busy += 1
        let t = Task {
            await before?.value
            defer { busy -= 1 }
            guard room == lead else { return false }
            do { let _: Done? = try await engine.call(on ? "room_join" : "room_part", ["room": lead.id, "with": r.id]) } catch { return false }
            return true
        }
        orders = Task { _ = await t.value }
        return await t.value
    }

    /// The first room leaves, and one that plays along takes over. It says whether that worked, and nil means it can't be done now.
    func hand(to r: Room) -> Task<Bool, Never>? {
        guard let o = room, playing, !waiting, !cold, old == nil, aim == nil, busy == 0 else { return nil }
        func take(_ r: Room) { let at = mark; enter(r); mark = at; cold = false }
        take(r)
        let mine = turn
        giving = o
        busy += 1
        let t = Task {
            var ok = true
            do { let _: Done? = try await engine.call("room_hand", ["room": o.id, "to": r.id]) } catch { ok = false }
            busy -= 1
            giving = nil
            if mine != turn {
                if !ok { release(o) }
                return true
            }
            if ok { prepare() } else { take(o) }
            return ok
        }
        orders = Task { _ = await t.value }
        return t
    }

    private func release(_ r: Room) {
        parted(r)
        let before = orders
        busy += 1
        orders = Task {
            await before?.value
            var left = true
            do { let _: Done? = try await engine.call("room_leave", ["room": r.id]) } catch { left = false }
            busy -= 1
            if !left { stop(r) }
        }
    }

    /// A room that didn't answer may still be playing. It's stopped as soon as it can be reached.
    private func stop(_ r: Room) {
        Task { [weak self] in
            for _ in 0..<100 {
                try? await Task.sleep(for: .seconds(3))
                guard let self, room != r else { return }
                do { let _: Done? = try await engine.call("room_leave", ["room": r.id]); return } catch {}
            }
        }
    }

    private func trouble(_ code: String) {
        guard let r = room else { return }
        switch code {
        case "no-speaker": giveUp(Say.cantReachRoomPaused(r.name, Device.name))
        case "no-key": giveUp(Say.wontLetIn(r.name, Device.name))
        default:
            playing = false
            cold = true
            publish()
            lost(code == "unreachable" ? Say.cantReachServerNow : Say.cantPlaySong(r.name))
        }
    }

    private func giveUp(_ why: String) {
        playing = false
        move(to: nil)
        lost(why)
    }

    private func listen() {
        listener = Task { [weak self] in
            var missed = 0, last = ContinuousClock.now, n = 0, tick = last, patient = last
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let room, !Task.isCancelled else { return }
                // After sleeping, the network takes a while to come back. The room is playing on meanwhile, so it isn't given up on.
                if .now - tick > .seconds(10) { patient = .now + .seconds(45) }
                tick = .now
                if n % 20 == 19, given == nil, busy == 0 { prepare() }
                if playing, aim == nil, let s = song, old.map({ $0 != .here }) ?? !waiting {
                    let d = ContinuousClock.now - mark.when
                    seconds = min(Double(s.track.ms) / 1000, mark.at + Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18)
                }
                n += 1
                guard n % (playing ? 2 : 6) == 0, busy == 0, aim == nil, song != nil, !cold else { continue }
                let mine = turn
                do {
                    let s: RoomState = try await engine.call("room_state", ["room": room.id])
                    let gap = ContinuousClock.now - last
                    last = .now
                    missed = 0
                    if mine == turn, busy == 0, aim == nil, !Task.isCancelled { heard(s, after: gap) }
                } catch {
                    missed += .now < patient ? 0 : 1
                    if missed > 3, mine == turn { return trouble("no-speaker") }
                }
            }
        }
    }

    nonisolated struct RoomState: Decodable, Sendable { let state: String, track: String?, item: Int?, place: Int, other: Bool, at: Double, lead: String?
        var ended: Bool { state == "stopped" && place == 1 }
    }

    /// Songs a room finished while nobody was following it. They count as played only if enough time went by for all of them,
    /// because someone may have skipped them in the Sonos app.
    @discardableResult private func finished(_ l: [Queued], then at: Double) -> Bool {
        let d = ContinuousClock.now - mark.when, due = l.reduce(0) { $0 + Double($1.track.ms) / 1000 } - mark.at + at
        guard Double(d.components.seconds) >= due - 5 else { return false }
        for (i, s) in l.enumerated() where i > 0 || !told {
            if i > 0 { heard(s, 0) }
            counted(s, false)
        }
        return true
    }

    func finished(_ l: [Queued], at: Double, ago: Double, told: Bool) {
        mark = (at, .now - .seconds(ago))
        self.told = told
        finished(l, then: 0)
    }

    func catchUp() async {
        guard room != nil, !cold else { return }
        let asked = ContinuousClock.now
        while word < asked, .now - asked < .seconds(6) { try? await Task.sleep(for: .milliseconds(100)) }
    }

    func done() async { await orders?.value }

    private func heard(_ s: RoomState, after gap: Duration) {
        word = .now
        var moved = false
        if let old = room, let id = s.lead, let new = heir(old, id) {
            let was = mark
            enter(new)
            mark = was
            cold = false
            // It can't pick up a converted song partway, so it has gone on to the next one. This brings the song back.
            if let now = song, let i = s.item, i == ahead().first?.id, left > 5 { return send(now, at: seconds) }
            moved = true
        }
        guard let r = room, let now = song else { return }
        if s.other { return giveUp(Say.playingElse(r.name, Device.name)) }
        if s.state != "stopped", let i = s.item, i != now.id {
            // It went to another song by itself, or someone chose one in the Sonos app.
            let l = [now] + ahead(), n = l.firstIndex { $0.id == i } ?? 0
            if n > 0, gap >= .seconds(20) { finished(Array(l[..<n]), then: s.at) }
            guard let (q, on) = reached(i) else {
                // It was just taken out of the list here.
                return left < 5 ? skip(1) : send(now, at: seconds)
            }
            turn += 1
            given = n > 0 ? given.map { Array($0.dropFirst(n)) } : nil
            fresh = false
            forward = on
            mark = (s.at, .now)
            withAnimation(.snappy46) {
                song = q
                seconds = s.at
                changed()
            }
            playing = s.state != "paused"
            publish()
            heard(q, 0)
            return prepare()
        }
        switch s.state {
        case "playing":
            fresh = false
            // It only answers in whole seconds, so small differences are left alone.
            if !playing || abs(s.at - seconds) > 1.6 { mark = (s.at, .now); seconds = s.at; playing = true; publish() }
        case "paused": fresh = false; if playing { playing = false; seconds = s.at; publish() }
        case "stopped":
            // After a long silence, such as this device sleeping, nothing starts by itself.
            if playing, left < 4, gap < .seconds(20) { return withAnimation(.snappy46) { skip(1) } }
            let d = ContinuousClock.now - mark.when
            if fresh, playing { return d > .seconds(2) ? trouble("refused") : () }
            // It came to the end while nobody was following it.
            let all = [now] + ahead()
            if playing, gap >= .seconds(20), s.ended, finished(all, then: 0) {
                over()
                return stop()
            }
            playing = false
            cold = true
            publish()
        default: break
        }
        if moved { prepare() }
    }

    var left: Double { song.map { max(0, Double($0.track.ms) / 1000 - seconds) } ?? 0 }

    /// Keeps the server's dashboard up to date. Stopped from there, the music pauses.
    private func tell(quitting: Bool = false) {
        var a: [String: Any] = ["quitting": quitting]
        if !quitting, let s = song {
            a["song"] = ["play": s.id, "track": s.track.id, "ms": s.track.ms, "at": Int(max(0, seconds) * 1000), "playing": playing, "device": Device.name]
        }
        if (try? engine.now("playing", a) as Bool) == true, playing { toggle() }
    }

    private func publish() {
        kept()
        guard let s = song else { return }
        tell()
        let c = MPNowPlayingInfoCenter.default()
        #if !os(macOS)
        // A phone only offers these controls for its own sound.
        if room != nil, old == nil { return c.nowPlayingInfo = nil }
        #endif
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: s.track.title, MPMediaItemPropertyArtist: s.track.artist ?? s.album.artist,
            MPMediaItemPropertyAlbumTitle: s.album.title, MPMediaItemPropertyPlaybackDuration: Double(s.track.ms) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: seconds, MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let i = art.ready(s.album, ArtStore.large) ?? art.ready(s.album, ArtStore.small) { info[MPMediaItemPropertyArtwork] = Device.picture(i) }
        c.nowPlayingInfo = info
        c.playbackState = playing ? .playing : .paused
    }

    private func commands() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ k: MPRemoteCommand, _ f: @escaping @MainActor (Player) -> Void) {
            k.addTarget { [weak self] _ in
                DispatchQueue.main.async { if let self { f(self) } }
                return .success
            }
        }
        on(c.togglePlayPauseCommand) { $0.toggle() }
        on(c.playCommand) { if !$0.playing { $0.toggle() } }
        on(c.pauseCommand) { if $0.playing { $0.toggle() } }
        on(c.nextTrackCommand) { $0.skip(1) }
        on(c.previousTrackCommand) { $0.skip(-1) }
    }
}
