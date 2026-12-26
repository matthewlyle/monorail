import ActivityKit
import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Keeps the Lock Screen up to date while a speaker plays. Apple's own controls there only belong to an app that makes sound itself.
final class LockScreen {
    private var sending: Task<Void, Never>?, resting = UIBackgroundTaskIdentifier.invalid
    private var cover: (id: String, data: Data)?, quiet = false

    init() {
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.linger() } }
        watch()
    }

    private func watch() {
        withObservationTracking { _ = (model.speakers.playing, model.player.room) } onChange: { [weak self] in
            Task { @MainActor in self?.changed(); self?.watch() }
        }
    }

    func changed() {
        sending?.cancel()
        sending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { await self?.send() }
        }
    }

    private func send() async {
        let p = model.player
        guard let q = p.song, p.room != nil else {
            quiet = false
            // The app was closed while a speaker played, and is still finding it again.
            if model.finding {
                try? await Task.sleep(for: .seconds(3))
                return Task.isCancelled ? () : changed()
            }
            for a in Activity<Remote>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            return
        }
        // The phone itself is quiet now, so other apps can have its sound.
        if !p.isHere, !quiet {
            quiet = true
            await Task.detached { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }.value
        }
        if cover?.id != q.album.id { cover = await model.art.load(q.album, ArtStore.small).flatMap(Self.small).map { (q.album.id, $0) } }
        let c = model.colours(q.album), long = Double(q.track.ms) / 1000, start = Date.now - p.seconds
        let parts = { (x: Color) in let (r, g, b) = Device.parts(x); return [r, g, b].map { ($0 * 1000).rounded() / 1000 } }
        func cut(_ s: String) -> String { String(s.prefix(80)) }
        let s = Remote.ContentState(title: cut(q.track.title), artist: cut(q.track.artist ?? q.album.artist), room: cut(ListFormatter.localizedString(byJoining: model.speakers.playing.map(model.speakers.name))),
                                    record: cut(q.record.title), by: cut(q.record.line), playing: p.playing, start: start, end: start + long, at: p.seconds, back: parts(c.wash.last ?? c.key), ink: parts(c.ink), cover: cover?.id == q.album.id ? cover?.data : nil)
        // Once the song is over, iOS shows it as out of date, and the card falls back to the album.
        let content = ActivityContent(state: s, staleDate: p.playing ? s.end + 2 : nil)
        await Self.put(content, resting: !p.playing && UIApplication.shared.applicationState == .background)
    }

    /// Nobody may be awake to take a paused one down, so iOS is told when to. Its buttons work until then.
    nonisolated private static func put(_ content: ActivityContent<Remote.ContentState>, resting: Bool) async {
        var live = false
        for a in Activity<Remote>.activities {
            if live || (a.activityState != .active && a.activityState != .stale) {
                if !resting { await a.end(nil, dismissalPolicy: .immediate) }
            } else if resting {
                await a.end(content, dismissalPolicy: .after(.now + 600))
            } else {
                live = true
                await a.update(content)
            }
        }
        guard !live, !resting else { return }
        do { _ = try Activity.request(attributes: Remote(), content: content) } catch { log.error("lock screen: \(String(describing: error))") }
    }

    private static func small(_ i: CGImage) -> Data? {
        let side = 120.0, f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        guard let u = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image(actions: { _ in UIImage(cgImage: i).draw(in: CGRect(x: 0, y: 0, width: side, height: side)) }).cgImage else { return nil }
        for q in stride(from: 0.7, through: 0.05, by: -0.08) {
            let d = NSMutableData()
            guard let to = CGImageDestinationCreateWithData(d, UTType.heic.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(to, u, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
            if CGImageDestinationFinalize(to), d.length < 2200 { return d as Data }
        }
        return nil
    }

    private func linger() {
        guard model.player.room != nil, resting == .invalid else { return }
        resting = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.rest() } }
        changed()
        Task { try? await Task.sleep(for: .seconds(20)); rest() }
    }

    private func rest() {
        guard resting != .invalid else { return }
        UIApplication.shared.endBackgroundTask(resting)
        resting = .invalid
    }

    /// A button on the Lock Screen. The app may have been asleep or closed, so it first finds out what the speaker is doing.
    func press(_ k: RemotePress.Key) async {
        for _ in 0..<80 where model.player.room == nil && model.finding { try? await Task.sleep(for: .milliseconds(100)) }
        let p = model.player
        guard p.room != nil else { return await send() }
        await p.catchUp()
        switch k {
        case .play: if !p.playing { model.toggle() }
        case .pause: if p.playing { model.toggle() }
        case .next: model.skip(1)
        case .previous: model.skip(-1)
        }
        await p.done()
        sending?.cancel()
        await send()
    }
}
