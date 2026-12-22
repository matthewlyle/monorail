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
            window.rootViewController = UIHostingController(rootView: SignIn(model: self))
        }
    }

    /// Apple's own browser view, inside the app. Leaving for Safari would pause the app while it waits for the answer.
    override func showSignIn(_ page: URL) { window?.rootViewController?.present(SFSafariViewController(url: page), animated: true) }
    override func filled() { tabs?.fill() }

    /// Opens a record from a page, or from the small player.
    func open(_ r: Record, from page: Page?, bar: Bool = false) {
        guard room == nil, let tabs else { return }
        let c = RoomController(model: self, record: r, page: page ?? tabs.page, fromBar: bar)
        room = c
        tabs.present(c, animated: true)
    }

    func openPlaying() { if let r = player.song?.record { open(r, from: nil, bar: true) } }

    /// Every record by an artist. Room closes first.
    func openArtist(_ name: String) {
        let e = lists.by(name)
        guard !e.isEmpty else { return }
        tabs?.dismiss(animated: true)
        tabs?.push(name, e, from: nil)
    }

    /// Where Room's cover goes back to.
    var barCover: UIView? { tabs?.bar.cover }

    func closed() {
        room = nil
        tabs?.freshen()
    }

    // MARK: Playing

    override func follow() {
        let was = nowRecord
        nowRecord = player.song?.record
        super.follow()
        // The player starts right after this, and a call may have taken the sound away meanwhile.
        if player.song != nil { try? AVAudioSession.sharedInstance().setActive(true) }
        broken = false
        interrupted = false
        tabs?.showBar(player.song != nil)
        room?.follow(from: was)
        dress()
    }

    override func toggle() {
        interrupted = false
        if !player.playing { try? AVAudioSession.sharedInstance().setActive(true) }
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

    private func pause() { if player.playing { player.toggle() } }

    /// Calls, other apps, headphones coming out, and dragging the time on the Lock Screen.
    private func watchPhone() {
        let c = NotificationCenter.default
        c.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main) { [weak self] n in
            let taken = (n.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext)?.source == .system
            MainActor.assumeIsolated {
                guard let self, taken, self.player.playing else { return }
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
            MainActor.assumeIsolated { self?.pause(); self?.broken = true }
        }
        MPRemoteCommandCenter.shared().changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let to = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            DispatchQueue.main.async { self?.player.seek(to) }
            return .success
        }
    }
}
