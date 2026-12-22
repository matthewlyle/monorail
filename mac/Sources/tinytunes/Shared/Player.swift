import AVFoundation
import MediaPlayer
import Observation
import SwiftUI

/// Plays one song at a time, on this device or in a room. The next one waits in a second player with its start already loaded, so skipping doesn't wait.
@Observable final class Player {
    private(set) var song: Queued? { didSet { if song?.id != oldValue?.id { told = false } } }
    private(set) var playing = false
    private(set) var seconds = 0.0 { didSet { tally(seconds - oldValue) } }
    /// Which way the last change went, so digits roll the right way.
    private(set) var forward = true
    /// Milliseconds from asking for a song to hearing it.
    @ObservationIgnored private(set) var startTimes: [Double] = []

    @ObservationIgnored var changed: () -> Void = {}
    /// Move along the queue, forward or back, and say what to play. `upcoming` only looks.
    @ObservationIgnored var next: () -> Queued? = { nil }
    @ObservationIgnored var previous: () -> Queued? = { nil }
    @ObservationIgnored var upcoming: () -> Track? = { nil }
    @ObservationIgnored var heard: (Track) -> Void = { _ in }
    /// Enough of a song has been heard for Plex to count it as played.
    @ObservationIgnored var counted: (Track) -> Void = { _ in }
    @ObservationIgnored private var told = false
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
    /// This device's own volume. A room has its own.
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
    /// Where the music still plays while the new place gets ready.
    @ObservationIgnored private var old: Place?
    /// A room that's handing the song on to another.
    @ObservationIgnored private var giving: Room?
    /// Sound is coming out of this device.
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

    func play(_ s: Queued, forward: Bool = true) {
        asked = .now
        self.forward = forward
        if room != nil {
            song = s
            playing = true
            send(s, at: 0)
            publish()
            return changed()
        }
        leave()
        if nextID == s.track.id {
            swap(&now, &after)
        } else if let item = item(s.track) {
            now.replaceCurrentItem(with: item)
        }
        after.replaceCurrentItem(with: nil)
        nextID = nil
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
        // Previous goes to the song's start first, as everywhere else on the Mac.
        if seconds <= 3, let p = previous() { play(p, forward: false) } else { seek(0) }
    }

    func seek(_ to: Double) {
        seconds = to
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
        jumping += 1
        now.seek(to: CMTime(seconds: to, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.jumping -= 1 }
        }
    }

    private func stop() {
        settle()
        if room != nil { drop(room!) } else { leave() }
        now.replaceCurrentItem(with: nil)
        song = nil
        playing = false
        changed()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func item(_ t: Track) -> AVPlayerItem? {
        nonisolated struct Stream: Decodable, Sendable { let url: URL, token: String }
        guard let s: Stream = try? engine.now("stream", ["part": t.part]) else { return nil }
        // The token goes in a header, never in the address.
        return AVPlayerItem(asset: AVURLAsset(url: s.url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["X-Plex-Token": s.token]]))
    }

    private func leave() {
        if let ticker { now.removeTimeObserver(ticker) }
        ticker = nil
        if let ending { NotificationCenter.default.removeObserver(ending) }
        ending = nil
        watch = []
        now.pause()
    }

    private func follow() {
        ticker = now.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { if let self, self.playing, self.jumping == 0 { self.seconds = max(0, t.seconds) } }
        }
        ending = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: now.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(1) }
        }
        watch = [now.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            let started = p.timeControlStatus == .playing
            DispatchQueue.main.async { if started { self?.began() } }
        }]
    }

    private func began() {
        guard let asked else { return }
        let d = ContinuousClock.now - asked
        startTimes.append(Double(d.components.seconds) * 1e3 + Double(d.components.attoseconds) / 1e15)
        self.asked = nil
        guard let s = song else { return }
        heard(s.track)
        prepare()
    }

    /// A song counts once nine tenths of it has gone by, the same as in Plex's own apps. A jump on its own doesn't count.
    private func tally(_ by: Double) {
        guard !told, playing, by > 0, by < 5, let s = song, s.track.ms > 0, seconds >= Double(s.track.ms) / 1000 * 0.9 else { return }
        told = true
        counted(s.track)
    }

    /// Loads the start of whatever comes next. Called again when the queue changes.
    func prepare() {
        guard song != nil, asked == nil else { return }
        let t = upcoming()
        guard t?.id != nextID else { return }
        if room != nil {
            guard !cold, !waiting else { return }
            nextID = t?.id
            return order("room_next", t.map { ["song": payload($0)] } ?? [:]) { [weak self] e in if e != nil { self?.nextID = nil } }
        }
        after.replaceCurrentItem(with: t.flatMap(item))
        nextID = t?.id
    }

    // MARK: Rooms

    /// The music carries on somewhere else. Where it is now keeps playing until the new place is ready, so there's no silence.
    func move(to r: Room?) {
        guard r != room else { return }
        let was = playing, over = was && r != nil && (old != nil || room == nil || !cold && !waiting) && aim == nil && left > 15
        if let o = old {
            // Changed your mind on the way.
            let tried = room!
            Task { [engine] in let _: Done? = try? await engine.call("room_leave", ["room": tried.id]) }
            drop(tried)
            if o == (r.map(Place.room) ?? .here) { return stay(o) }
            if !over { settle() }
        } else {
            // A jump that hasn't landed yet still counts.
            if room == nil, song != nil, now.currentItem != nil, jumping == 0 { seconds = max(0, now.currentTime().seconds) }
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
        turn += 1
        aim?.cancel()
        aim = nil
        waiting = false
        cold = true
        nextID = nil
        listener?.cancel()
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        // Hidden behind other windows, macOS would slow the timers that follow the room.
        awake = r == nil ? nil : ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Playing in another room")
        if r != nil { listen() }
    }

    /// Silences the place the music came from.
    private func settle() {
        switch old {
        case .here:
            leave()
            for p in [now, after] { p.replaceCurrentItem(with: nil) }
        case .room(let r): release(r)
        case nil: break
        }
        old = nil
    }

    /// The move didn't happen, and the music never stopped.
    private func stay(_ o: Place) {
        old = nil
        if case .room(let r) = o { enter(r) } else { enter(nil) }
        cold = false
        prepare()
        publish()
    }

    private func load(_ s: Queued, at: Double) {
        leave()
        now.replaceCurrentItem(with: item(s.track))
        jump(at)
        follow()
        if playing { now.playImmediately(atRate: 1) }
        prepare()
    }

    /// The server is at another address now.
    func moved() {
        nextID = nil
        if room == nil, playing, let s = song, now.timeControlStatus != .playing { load(s, at: seconds) } else { prepare() }
    }

    /// Before quitting. The room stops, and the key is taken off it.
    func quit() {
        guard let room else { return }
        if let giving { let _: Done? = try? engine.now("room_leave", ["room": giving.id]) }
        if case .room(let r) = old { let _: Done? = try? engine.now("room_leave", ["room": r.id]) }
        let _: Done? = try? engine.now("room_leave", ["room": room.id])
    }

    private func payload(_ t: Track) -> [String: any Sendable] {
        let a = record(t)
        return ["id": t.id, "part": t.part, "title": t.title, "artist": t.artist ?? a?.artist ?? "", "album": a?.title ?? ""]
    }
    /// The record a song is on.
    @ObservationIgnored var record: (Track) -> Album? = { _ in nil }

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
            do { let _: Done? = try await engine.call(op, args.merging(["room": room.id]) { $1 }) } catch { failed = (error as? EngineError)?.code ?? "refused" }
            if ProcessInfo.processInfo.environment["TINYTUNES_BENCH"] != nil, let failed { print("  \(op): \(failed)") }
            if mine == turn { then(failed) }
        }
    }

    private func send(_ s: Queued, at: Double, moving: Bool = false) {
        if !moving { settle() }
        turn += 1
        aim?.cancel()
        aim = nil
        nextID = nil
        waiting = true
        cold = false
        seconds = at
        order("room_play", ["song": payload(s.track), "at": at, "moving": moving]) { [weak self] e in
            guard let self else { return }
            if let e, let o = old, let r = room {
                drop(r)
                stay(o)
                return lost(e == "no-speaker" ? "Can't reach \(r.name)." : "\(r.name) couldn't play this song.")
            }
            waiting = false
            settle()
            if let e { return trouble(e) }
            mark = (seconds, .now)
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
        nextID = nil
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
                // Something else was chosen meanwhile.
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
        case "no-speaker": giveUp("Can't reach \(r.name). Paused on this \(Device.name).")
        case "no-key": giveUp("Your Plex server wouldn't let \(r.name) in. Paused on this \(Device.name).")
        default:
            playing = false
            cold = true
            publish()
            lost(code == "unreachable" ? "Can't reach your Plex server." : "\(r.name) couldn't play this song.")
        }
    }

    private func giveUp(_ why: String) {
        playing = false
        move(to: nil)
        lost(why)
    }

    /// Keeps up with the room: the time, the next song, and anything done from the Sonos app.
    private func listen() {
        listener = Task { [weak self] in
            var missed = 0, last = ContinuousClock.now, n = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let room, !Task.isCancelled else { return }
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
                    missed += 1
                    if missed > 3, mine == turn { return trouble("no-speaker") }
                }
            }
        }
    }

    private nonisolated struct RoomState: Decodable, Sendable { let state: String, track: String?, other: Bool, at: Double, lead: String? }

    private func heard(_ s: RoomState, after gap: Duration) {
        if let old = room, let id = s.lead, let new = heir(old, id) {
            let songs = (nextID, mark)
            enter(new)
            (nextID, mark) = songs
            cold = false
            // It can't pick up a converted song partway, so it has gone on to the next one. This brings the song back.
            if let now = song, s.track != nil, s.track == nextID, nextID != now.track.id, left > 5 { return send(now, at: seconds) }
        }
        guard let r = room, let now = song else { return }
        if s.other { return giveUp("\(r.name) is playing something else. Paused on this \(Device.name).") }
        if let t = s.track, t == nextID, t != now.track.id {
            // It went straight on to the next song by itself.
            guard let n = next() else { return }
            turn += 1
            nextID = nil
            forward = true
            mark = (s.at, .now)
            withAnimation(.snappy46) {
                song = n
                seconds = s.at
                changed()
            }
            playing = s.state != "paused"
            publish()
            heard(n.track)
            return prepare()
        }
        switch s.state {
        case "playing":
            // It only answers in whole seconds, so small differences are left alone.
            if !playing || abs(s.at - seconds) > 1.6 { mark = (s.at, .now); seconds = s.at; playing = true; publish() }
        case "paused": if playing { playing = false; seconds = s.at; publish() }
        case "stopped":
            // After a long silence, such as this device sleeping, nothing starts by itself.
            if playing, left < 4, gap < .seconds(20) { return withAnimation(.snappy46) { skip(1) } }
            playing = false
            cold = true
            publish()
        default: break
        }
    }

    /// Seconds until the next song.
    var left: Double { song.map { max(0, Double($0.track.ms) / 1000 - seconds) } ?? 0 }

    private func publish() {
        guard let s = song else { return }
        let c = MPNowPlayingInfoCenter.default()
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
