import AVFoundation
import MediaPlayer
import Observation
import SafariServices
import SwiftUI

/// The iPhone app: its tabs, Room and what a phone does to sound, on top of the shared `Music`.
@Observable final class Model: Music {
    @ObservationIgnored weak var window: UIWindow?
    @ObservationIgnored private var tabs: Tabs?
    @ObservationIgnored weak var room: RoomController?
    @ObservationIgnored private var nowRecord: Record?
    /// A call or another app stopped the music, so it carries on afterwards.
    @ObservationIgnored private var interrupted = false
    /// The song broke off, so playing again has to load it again.
    @ObservationIgnored private var broken = false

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
    }

    // MARK: Screens

    override func staged() {
        guard let window else { return }
        if stage == .ready {
            guard tabs == nil else { return }
            window.rootViewController?.dismiss(animated: false)
            let t = Tabs(model: self)
            tabs = t
            window.rootViewController = t
        } else if !(window.rootViewController is UIHostingController<SignIn>) {
            tabs = nil
            replace(UIHostingController(rootView: SignIn(model: self)))
        }
    }

    /// Starts again on Home, with nothing left of the last library.
    override func switched() {
        (nowRecord, interrupted, broken) = (nil, false, false)
        guard stage == .ready else { return }
        let t = Tabs(model: self)
        tabs = t
        replace(t)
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

    /// Apple's own browser view, inside the app. Leaving for Safari would pause the app while it waits for the answer.
    override func showSignIn(_ page: URL) { window?.rootViewController?.present(SFSafariViewController(url: page), animated: true) }
    override func filled() { tabs?.fill() }

    /// Opens a record from a page, or from the small player.
    func open(_ r: Record, from page: (any Covers)?, bar: Bool = false) {
        guard room == nil, let tabs else { return }
        let c = RoomController(model: self, record: r, page: page ?? tabs.covers, fromBar: bar)
        room = c
        tabs.present(c, animated: true)
    }

    func openPlaying() { if let r = (player.song ?? queue.first)?.record { open(r, from: nil, bar: true) } }

    /// An artist's page, from Room. One that's already there under Room is only uncovered.
    func openArtist(_ name: String) {
        guard !lists.by(name).isEmpty else { return }
        tabs?.dismiss(animated: true)
        if (tabs?.page as? ArtistPage)?.artist != name { tabs?.push(artist: name, from: nil) }
    }

    /// Where Room's cover goes back to.
    var barCover: UIView? { tabs?.bar.cover }

    /// What holding a cover or a song offers.
    static func menu(play: @escaping () -> Void, add: @escaping (_ next: Bool) -> Void) -> UIMenu {
        func item(_ t: String, _ i: String, _ f: @escaping () -> Void) -> UIAction { UIAction(title: t, image: UIImage(systemName: i)) { _ in f() } }
        return UIMenu(children: [item("Play", "play.fill", play), item("Play Next", "text.insert") { add(true) }, item("Add to Queue", "text.append") { add(false) }])
    }

    /// Adds songs to the queue. Their cover drops into the small player, or into Room's queue button.
    func add(_ l: [Queued], next: Bool, from: UIView?) {
        guard let first = l.first else { return }
        let l = l.map { var q = $0; q.mine = true; return q }
        queue = next ? l + queue : queue + l
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        changed()
        let to = room?.landing ?? tabs?.bar.cover, landed = { [weak self] in
            if let r = self?.room { r.added(l.count) } else if let c = self?.tabs?.bar.cover, self?.calm == false { c.layer.spring("transform.scale", 1.28, 1, time: 0.5, bounce: 0.35) }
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
        tabs?.showBar(player.song != nil || !queue.isEmpty)
        room?.queueChanged(turning: turning)
    }

    func closed() {
        room = nil
        tabs?.freshen()
    }

    // MARK: Playing

    /// Plays one song, then the rest of its record.
    func play(_ t: Track) {
        guard let (r, i) = home(of: t) else { return }
        begin([r], at: i)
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
            MainActor.assumeIsolated { guard let self, self.player.room == nil else { return }; self.pause(); self.broken = true }
        }
        MPRemoteCommandCenter.shared().changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let to = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            DispatchQueue.main.async { self?.player.seek(to) }
            return .success
        }
    }
}
