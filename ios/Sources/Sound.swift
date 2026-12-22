import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// Plays a record on this phone, locked or not. The next song waits in a second player with its start already loaded, as on the Mac.
@Observable final class Sound {
    struct Song { let track: Track, album: Album }

    private(set) var line: [Song] = []
    private(set) var at = 0
    private(set) var playing = false
    private(set) var seconds = 0.0
    private(set) var trouble: String?
    var song: Song? { line.indices.contains(at) ? line[at] : nil }

    @ObservationIgnored var heard: (Track) -> Void = { _ in }
    @ObservationIgnored var cover: (Album) async -> UIImage? = { _ in nil }

    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private var now = AVPlayer()
    @ObservationIgnored private var after = AVPlayer()
    @ObservationIgnored private var nextID: String?
    @ObservationIgnored private var ticker: Any?
    @ObservationIgnored private var status: NSKeyValueObservation?
    @ObservationIgnored private var ends: [any NSObjectProtocol] = []
    /// When this song was asked for, until it's heard.
    @ObservationIgnored private var asked: ContinuousClock.Instant?
    @ObservationIgnored private var jumping = 0
    @ObservationIgnored private var picture: (id: String, art: MPMediaItemArtwork)?
    /// A call or another app stopped the music, so it carries on afterwards.
    @ObservationIgnored private var interrupted = false

    init(engine: Engine) {
        self.engine = engine
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        commands()
        watchPhone()
    }

    func play(_ l: [Song], from i: Int) {
        line = l
        start(i)
    }

    private func start(_ i: Int) {
        guard line.indices.contains(i) else { return stop() }
        do { try AVAudioSession.sharedInstance().setActive(true) } catch { log.error("audio session: \((error as NSError).code)") }
        asked = .now
        trouble = nil
        interrupted = false
        leave()
        at = i
        let t = line[i].track, waiting = nextID == t.id
        if waiting { swap(&now, &after) } else { now.replaceCurrentItem(with: item(t)) }
        after.replaceCurrentItem(with: nil)
        nextID = nil
        seconds = 0
        playing = true
        log.notice("song \(i + 1): \(waiting ? "was ready" : "loading", privacy: .public), \(Self.scene, privacy: .public)")
        follow()
        now.playImmediately(atRate: 1)
        publish()
    }

    /// Locked and hidden look the same from here.
    private static var scene: String { UIApplication.shared.applicationState == .background ? "in the background" : "on screen" }

    func toggle() { set(!playing) }

    private func set(_ on: Bool) {
        guard song != nil, on != playing else { return }
        playing = on
        interrupted = false
        if on {
            try? AVAudioSession.sharedInstance().setActive(true)
            // A song that failed is asked for again.
            if now.currentItem == nil || now.currentItem?.status == .failed { let s = seconds; start(at); if s > 0 { seek(s) }; return }
            now.play()
        } else { now.pause() }
        publish()
    }

    func skip(_ by: Int) {
        guard song != nil else { return }
        if by < 0, seconds > 3 || at == 0 { return seek(0) }
        start(at + by)
    }

    func seek(_ to: Double) {
        seconds = to
        jumping += 1
        now.seek(to: CMTime(seconds: to, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.jumping -= 1; self?.publish() }
        }
        publish()
    }

    /// The server is at another address now.
    func moved() {
        nextID = nil
        after.replaceCurrentItem(with: nil)
        if playing, now.timeControlStatus != .playing { let s = seconds; start(at); seek(s) } else { prepare() }
    }

    private func stop() {
        leave()
        now.replaceCurrentItem(with: nil)
        line = []
        at = 0
        playing = false
        seconds = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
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
        status = nil
        ends.forEach(NotificationCenter.default.removeObserver)
        ends = []
        now.pause()
    }

    private func follow() {
        ticker = now.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { if let self, self.playing, self.jumping == 0 { self.seconds = max(0, t.seconds) } }
        }
        let c = NotificationCenter.default
        ends = [
            c.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: now.currentItem, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { self.start(self.at + 1) } }
            },
            c.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: now.currentItem, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.failed() }
            },
        ]
        status = now.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            let started = p.timeControlStatus == .playing
            DispatchQueue.main.async { if started { self?.began() } }
        }
        if now.currentItem == nil { failed() }
    }

    private func failed() {
        log.error("song failed: \((self.now.currentItem?.error as NSError?)?.code ?? 0), \(Self.scene, privacy: .public)")
        playing = false
        trouble = "Can't play this song."
        publish()
    }

    private func began() {
        guard let asked, let s = song else { return }
        log.notice("heard after \(ContinuousClock.now - asked), \(Self.scene, privacy: .public)")
        self.asked = nil
        heard(s.track)
        prepare()
    }

    /// Loads the start of the next song, so a locked phone never goes quiet between two.
    private func prepare() {
        guard line.indices.contains(at + 1), asked == nil else { return }
        let t = line[at + 1].track
        guard t.id != nextID else { return }
        after.replaceCurrentItem(with: item(t))
        nextID = t.id
    }

    // MARK: The phone

    /// Calls, other apps, and headphones coming out.
    private func watchPhone() {
        let c = NotificationCenter.default
        c.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main) { [weak self] n in
            let taken = (n.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext)?.source == .system
            MainActor.assumeIsolated {
                guard let self, taken, self.playing else { return }
                self.set(false)
                self.interrupted = true
            }
        }
        c.addObserver(forName: AVAudioSession.resumptionRecommendationNotification, object: nil, queue: .main) { [weak self] n in
            let resume = (n.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext)?.recommendation == .shouldResume
            MainActor.assumeIsolated { if let self, self.interrupted, resume { self.set(true) } }
        }
        c.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let gone = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            MainActor.assumeIsolated { if gone { self?.set(false) } }
        }
    }

    // MARK: Lock Screen

    private func publish() {
        guard let s = song else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: s.track.title, MPMediaItemPropertyArtist: s.track.artist ?? s.album.artist,
            MPMediaItemPropertyAlbumTitle: s.album.title, MPMediaItemPropertyPlaybackDuration: Double(s.track.ms) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: seconds, MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if picture?.id == s.album.id { info[MPMediaItemPropertyArtwork] = picture!.art } else {
            Task {
                guard let i = await cover(s.album), song?.album.id == s.album.id, picture?.id != s.album.id else { return }
                picture = (s.album.id, Self.artwork(i))
                publish()
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// The system asks for the picture on its own queue.
    nonisolated private static func artwork(_ i: UIImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: i.size) { _ in i } }

    private func commands() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ k: MPRemoteCommand, _ f: @escaping @MainActor (Sound) -> Void) {
            k.addTarget { [weak self] _ in
                DispatchQueue.main.async { if let self { f(self) } }
                return .success
            }
        }
        on(c.togglePlayPauseCommand) { $0.toggle() }
        on(c.playCommand) { $0.set(true) }
        on(c.pauseCommand) { $0.set(false) }
        on(c.nextTrackCommand) { $0.skip(1) }
        on(c.previousTrackCommand) { $0.skip(-1) }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let to = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            DispatchQueue.main.async { self?.seek(to) }
            return .success
        }
    }
}
