import ImageIO
import Network
import Observation
import OSLog
import Security
import UIKit

/// Timings and error codes only. Never addresses, keys or titles.
nonisolated let log = Logger(subsystem: "com.matthewlyle.tinytunes", category: "phone")

/// Signing in, the library, and what plays next. Stands in for the shared half of the Mac's `Model` until that's split out.
@Observable final class Phone {
    enum Stage { case signedOut, waiting, ready }
    private(set) var stage = Stage.ready
    private(set) var trouble: String?
    private(set) var albums: [Album]
    /// The first visit is still reading the library.
    private(set) var reading = false
    /// Plex's sign-in page, while it's open.
    var page: URL?

    let sound: Sound
    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private var account: Account?
    @ObservationIgnored private let covers = NSCache<NSString, UIImage>()
    @ObservationIgnored private let paths = NWPathMonitor()
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private let testing = ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]

    init() {
        let d = UserDefaults.standard, id = d.string(forKey: "clientID") ?? UUID().uuidString
        d.set(id, forKey: "clientID")
        let folder = URL.applicationSupportDirectory.appending(path: "tinytunes")
        engine = Engine(folder: folder, clientID: id)
        // Everything in it can be fetched again.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var f = folder, v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
        sound = Sound(engine: engine)
        albums = ((try? engine.now("library")) ?? Library()).albums
        covers.totalCostLimit = 120 << 20
        // A test server, so checks never touch a real account.
        account = testing.map { Account(token: "test", library: Server(id: "fake", name: "Test", url: $0, token: "test", section: "5")) } ?? Account.load()
        sound.heard = { [engine] t in Task { let _: Done? = try? await engine.call("heard", ["album": t.album, "track": t.id]) } }
        sound.cover = { [weak self] a in await self?.cover(a, 800) }
        if account == nil { stage = .signedOut } else { Task { await refresh() } }
        paths.pathUpdateHandler = { [weak self] _ in DispatchQueue.main.async { self?.wandered() } }
        paths.start(queue: .main)
    }

    // MARK: Plex

    /// Plex's page opens inside the app. Leaving for Safari would pause the app while it waits for the answer.
    func signIn() {
        nonisolated struct Pin: Decodable, Sendable { let id: Int, code: String, url: URL }
        trouble = nil
        stage = .waiting
        Task {
            do {
                let pin: Pin = try await engine.call("pin")
                guard stage == .waiting else { return }
                page = pin.url
                let end = ContinuousClock.now + .seconds(600)
                while ContinuousClock.now < end, stage == .waiting {
                    try await Task.sleep(for: .seconds(1.5))
                    // One missed answer, such as while switching networks, doesn't end it.
                    guard let token = try? await engine.call("pin_token", ["id": pin.id, "code": pin.code]) as String? else { continue }
                    account = Account(token: token, library: nil)
                    keep()
                    page = nil
                    stage = .ready
                    return await refresh()
                }
                page = nil
                if stage == .waiting { stage = .signedOut }
            } catch {
                stage = .signedOut
                trouble = "Couldn't reach Plex."
            }
        }
    }

    /// You closed Plex's page. It may have finished just before, so it's asked once more.
    func closedPage() {
        guard stage == .waiting else { return }
        Task {
            try? await Task.sleep(for: .seconds(3))
            if stage == .waiting { stage = .signedOut }
        }
    }

    private func keep() {
        guard testing == nil else { return }
        account?.save()
        // Readable while the phone is locked, but only on this phone.
        let q = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.matthewlyle.tinytunes", kSecAttrAccount: "plex"] as [CFString: Any]
        let s = SecItemUpdate(q as CFDictionary, [kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as CFDictionary)
        if s != errSecSuccess { log.error("keychain \(s)") }
    }

    func refresh() async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        let began = ContinuousClock.now
        do {
            if let s = account?.library {
                let _: Done? = try await engine.call("use_server", ["server": s.sendable])
                do { let _: Done? = try await engine.call("sync") } catch {
                    await locate()
                    do { let _: Done? = try await engine.call("sync") } catch { try await find() }
                }
            } else { try await find() }
            trouble = nil
            albums = (try await engine.call("library") as Library).albums
            log.notice("library: \(self.albums.count) records in \(ContinuousClock.now - began)")
        } catch let e as EngineError where e.code == "signed-out" && testing == nil {
            Account.forget()
            account = nil
            stage = .signedOut
        } catch {
            let code = (error as? EngineError)?.code ?? "unknown"
            log.error("refresh: \(code, privacy: .public)")
            trouble = code == "no-server" ? "There's no server with music on this account." : "Can't reach your Plex server."
        }
    }

    private func find() async throws {
        guard let token = account?.token, testing == nil else { throw EngineError(code: "unreachable") }
        account?.library = try await engine.call("find_server", ["account": token]) as Server
        keep()
        // Only plex.tv can end a sign-in. A server that says no is just out of reach.
        do { let _: Done? = try await engine.call("sync") } catch { throw EngineError(code: "unreachable") }
    }

    /// Uses the server's home address when it's there, and one that works from outside when it isn't.
    private func locate() async {
        guard let a = account, let old = a.library, testing == nil, let s: Server = try? await engine.call("locate", ["account": a.token]), account?.library?.id == s.id else { return }
        guard s.url != old.url || s.token != old.token || s.others != old.others else { return }
        account?.library = s
        keep()
        if s.url != old.url { sound.moved() }
    }

    /// The network changed, such as leaving home.
    private func wandered() {
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, stage == .ready, account != nil else { return }
            if trouble != nil { await refresh() } else if !reading { await locate() }
        }
    }

    /// Back in the app, perhaps after allowing it to use the home network.
    func returned() { if stage == .ready, trouble != nil { Task { await refresh() } } }

    // MARK: Records

    func songs(_ a: Album) -> [Track] { (try? engine.now("tracks", ["albums": [a.id]])) ?? [] }

    func ready(_ a: Album, _ size: Int) -> UIImage? { covers.object(forKey: "\(a.id)-\(size)" as NSString) }

    func cover(_ a: Album, _ size: Int) async -> UIImage? {
        if let i = ready(a, size) { return i }
        guard a.thumb != nil else { return nil }
        var path: String?
        // A server that's briefly too busy is asked again, so a cover doesn't stay blank.
        for wait in [0, 300, 1200, 4000] {
            if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
            if Task.isCancelled { return nil }
            path = try? await engine.call("cover", ["album": a.id, "size": size])
            if path != nil { break }
        }
        guard let path, let i = await Self.decode(path) else { return nil }
        covers.setObject(i, forKey: "\(a.id)-\(size)" as NSString, cost: Int(i.size.width * i.size.height) * 4)
        return i
    }

    @concurrent private static func decode(_ path: String) async -> UIImage? { UIImage(contentsOfFile: path)?.preparingForDisplay() }
}
