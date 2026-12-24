import AppKit
import Sparkle

/// Keeps a friend's copy up to date. A copy built without an address to look at never checks, so it can't replace itself.
@Observable final class Updates: NSObject, SPUUpdaterDelegate {
    private(set) var isReady = false
    var canCheck: Bool { updater != nil }
    @ObservationIgnored var remind: () -> Void = {}
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var install: (() -> Void)?
    @ObservationIgnored private var since = Date.now
    private static let patience: TimeInterval = 7 * 86400

    func start() {
        guard updater == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let u = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: self)
        do { try u.start() } catch { return NSLog("Updates can't start: \(error.localizedDescription)") }
        updater = u
    }

    func check() { updater?.checkForUpdates() }
    func restart() { install?() }

    /// It installs when you quit. If that takes a week, a message offers it.
    func returned() {
        guard isReady, Date.now.timeIntervalSince(since) > Self.patience else { return }
        since = .now
        remind()
    }

    func updater(_ u: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock now: @escaping () -> Void) -> Bool {
        (install, since, isReady) = (now, .now, true)
        return true
    }
}
