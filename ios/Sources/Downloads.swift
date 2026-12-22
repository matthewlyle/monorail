import Observation
import UIKit

/// Albums and playlists kept on this phone, with their songs' own files. Each library has its own folder, because servers reuse the same numbers.
/// iOS does the fetching, so it carries on while the app is closed.
@Observable final class Downloads {
    /// Something you chose to keep.
    struct Want: Codable, Hashable {
        let playlist: Bool, id: String
        init(_ r: Record) { (playlist, id) = (r.kind == .playlist, r.id) }
    }
    enum State: Equatable {
        case none, going(done: Int, of: Int), done
        /// There's no connection it may use.
        case waiting
        /// Some songs couldn't be fetched, or don't fit.
        case stuck, full
    }
    private struct File { let name: String, bytes: Int }

    private(set) var wants: [Want] = []
    private var files: [String: File] = [:]
    /// Songs arriving now, and how much of each is here.
    private var parts: [String: Double] = [:]
    private(set) var running: Set<String> = []
    private var failed: Set<String> = []
    private var full = false
    /// Albums with a song here, and with all of them.
    private(set) var some: Set<String> = []
    private(set) var whole: Set<String> = []
    /// Downloads may use mobile data.
    var roams = settings.bool(forKey: "mobileDownloads") { didSet { settings.set(roams, forKey: "mobileDownloads"); restart() } }
    /// Goes up when an album or playlist comes or goes, so pages can follow.
    @ObservationIgnored var changed: () -> Void = {}

    @ObservationIgnored private weak var owner: Model?
    @ObservationIgnored private var songs: [Want: [Track]] = [:]
    @ObservationIgnored private var shelf: Shelfmark?
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var tries: [String: Int] = [:]
    /// iOS has said what it was still fetching.
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var feeding = false
    @ObservationIgnored private let base = (ProcessInfo.processInfo.environment["TINYTUNES_FOLDER"].map { URL(filePath: $0) } ?? URL.applicationSupportDirectory.appending(path: "tinytunes")).appending(path: "songs")
    @ObservationIgnored private var catcher: Catcher!
    @ObservationIgnored private var session: URLSession!

    func start(_ m: Model) {
        owner = m
        catcher = Catcher(base: base)
        catcher.moved = { [weak self] l in self?.moved(l) }
        catcher.ended = { [weak self] e in self?.ended(e) }
        let c = URLSessionConfiguration.background(withIdentifier: "com.matthewlyle.tinytunes.songs")
        c.httpMaximumConnectionsPerHost = 2
        c.sessionSendsLaunchEvents = true
        c.httpAdditionalHeaders = ["X-Plex-Product": "tinytunes"]
        session = URLSession(configuration: c, delegate: catcher, delegateQueue: nil)
        open()
    }

    // MARK: What's here

    func has(_ t: Track) -> Bool { files[t.id] != nil }
    func file(_ t: Track) -> URL? { folder.flatMap { d in files[t.id].map { d.appending(path: $0.name) } } }
    func isWanted(_ r: Record) -> Bool { wants.contains(Want(r)) }
    var bytes: Int { files.values.reduce(0) { $0 + $1.bytes } }

    func state(_ r: Record) -> State {
        let w = Want(r)
        guard wants.contains(w), let l = songs[w], !l.isEmpty else { return .none }
        let missing = l.filter { files[$0.id] == nil }
        if missing.isEmpty { return .done }
        if full { return .full }
        if missing.allSatisfy({ failed.contains($0.id) }) { return .stuck }
        return idle ? .waiting : .going(done: l.count - missing.count, of: l.count)
    }

    /// From 0 to 1.
    func progress(_ r: Record) -> Double {
        guard let l = songs[Want(r)], !l.isEmpty else { return 0 }
        return l.reduce(0) { $0 + (files[$1.id] != nil ? 1 : parts[$1.id] ?? 0) } / Double(l.count)
    }

    private var idle: Bool { owner.map { $0.net == .none || $0.net == .mobile && !roams } ?? true }

    // MARK: Keeping and removing

    func keep(_ r: Record) {
        guard !isWanted(r), let owner else { return }
        if shelf != owner.shelfmark { open() }
        guard let folder else { return }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { full = true }
        wants.append(Want(r))
        save()
        resolve()
        retry()
        changed()
        // The sharp covers too, for Room without a connection.
        let albums = Set((songs[Want(r)] ?? []).map(\.album)).compactMap { owner.lists.byID[$0] }
        Task { for a in albums { _ = await owner.art.load(a, ArtStore.large) } }
    }

    func remove(_ r: Record) {
        guard let i = wants.firstIndex(of: Want(r)) else { return }
        let l = songs[wants[i]] ?? []
        wants.remove(at: i)
        save()
        resolve()
        let needed = needed
        for t in l where !needed.contains(t.id) {
            tasks.removeValue(forKey: t.id)?.cancel()
            settle(t.id)
            failed.remove(t.id)
            delete(t.id)
        }
        full = false
        count()
        feed()
        changed()
    }

    /// Tries again with whatever couldn't be fetched.
    func retry() {
        (failed, tries, full) = ([], [:], false)
        feed()
    }

    /// Removes everything, in every library.
    func clear() {
        session.getAllTasks { l in l.forEach { $0.cancel() } }
        try? FileManager.default.removeItem(at: base)
        (wants, files, songs, tasks, parts, running, failed, tries, full) = ([], [:], [:], [:], [:], [], [], [:], false)
        count()
        changed()
    }

    /// What every library's songs take up.
    func measure() async -> Int {
        let base = base
        return await Task.detached {
            let l = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? []
            return l.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        }.value
    }

    // MARK: Which library

    private var folder: URL? { shelf.map { base.appending(path: Self.key($0)) } }
    private static func key(_ s: Shelfmark) -> String { "\(s.server)-\(s.section)".filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }

    /// Shows what's here from the library in use. Whatever is still arriving for another one carries on.
    func open() {
        shelf = owner?.shelfmark
        (wants, files, songs, tasks, parts, running, failed, tries, full, ready) = ([], [:], [:], [:], [:], [], [], [:], false, false)
        guard let folder, let shelf else { return count() }
        wants = (try? Data(contentsOf: folder.appending(path: "wants.json"))).flatMap { try? JSONDecoder().decode([Want].self, from: $0) } ?? []
        for u in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [] {
            guard let id = u.lastPathComponent.firstIndex(of: "_").map({ String(u.lastPathComponent[..<$0]) }) else { continue }
            files[id] = File(name: u.lastPathComponent, bytes: (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        resolve()
        count()
        let key = Self.key(shelf)
        session.getTasksWithCompletionHandler { [weak self] _, _, l in
            DispatchQueue.main.async {
                guard let self, self.shelf == shelf else { return }
                for t in l where t.state == .running || t.state == .suspended {
                    guard let g = Tag(t.taskDescription), g.key == key else { continue }
                    if self.needed.contains(g.track), self.tasks[g.track] == nil { self.tasks[g.track] = t } else { t.cancel() }
                }
                self.ready = true
                self.feed()
            }
        }
    }

    /// The library was just read, or there's a connection again.
    func check() {
        guard let owner else { return }
        if shelf != owner.shelfmark { return open() }
        resolve()
        // Songs that left a playlist go. An album the library doesn't have just now is left alone.
        if wants.allSatisfy({ songs[$0]?.isEmpty == false }) {
            let needed = needed
            for id in Array(files.keys) where !needed.contains(id) { delete(id) }
        }
        count()
        retry()
    }

    private func resolve() {
        guard let owner else { return }
        songs = [:]
        for w in wants {
            let r = w.playlist ? owner.lists.library.playlists.first { $0.id == w.id }.map(owner.lists.record) : owner.lists.byID[w.id].map { Lists.record($0) }
            songs[w] = r.map(owner.songs) ?? []
        }
    }

    private var needed: Set<String> { Set(songs.values.joined().map(\.id)) }

    private func save() {
        guard let folder else { return }
        try? JSONEncoder().encode(wants).write(to: folder.appending(path: "wants.json"), options: .atomic)
    }

    /// The playing song and the next are left until later.
    private func delete(_ id: String) {
        guard let folder, let f = files[id], let owner, id != owner.player.song?.track.id, id != owner.player.upcoming()?.id else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: f.name))
        files[id] = nil
    }

    private func count() {
        var n: [String: Int] = [:], seen: Set<String> = []
        for t in songs.values.joined() where files[t.id] != nil && seen.insert(t.id).inserted { n[t.album, default: 0] += 1 }
        let a = Set(n.keys), b = Set(n.filter { id, k in owner?.lists.byID[id].map { k >= $0.tracks } ?? false }.keys)
        if a != some { some = a }
        if b != whole { whole = b }
    }

    // MARK: Fetching

    /// Its file's name changes when the file on the server does.
    private static func name(_ t: Track) -> String {
        let end = (t.part as NSString).pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return "\(t.id)_\(t.part.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }).\(end.isEmpty ? "audio" : end)"
    }

    /// Hands iOS the songs that are missing, a few at a time so nothing on screen waits.
    private func feed() {
        guard ready, !feeding, let shelf, shelf == owner?.shelfmark, !full, tasks.count < 200 else { return }
        let l = songs(missing: min(12, 200 - tasks.count))
        guard !l.isEmpty, let owner, let s: Address = try? owner.engine.now("stream", ["part": "/"]) else { return }
        for t in l {
            guard let u = URL(string: s.url + t.part.dropFirst()) else { failed.insert(t.id); continue }
            var q = URLRequest(url: u)
            q.setValue(s.token, forHTTPHeaderField: "X-Plex-Token")
            q.allowsCellularAccess = roams
            let task = session.downloadTask(with: q)
            task.taskDescription = Tag(key: Self.key(shelf), track: t.id, name: Self.name(t)).text
            if let b = t.bytes { task.countOfBytesClientExpectsToReceive = Int64(b) }
            tasks[t.id] = task
            task.resume()
        }
        feeding = true
        Task { try? await Task.sleep(for: .milliseconds(30)); feeding = false; feed() }
    }

    private nonisolated struct Address: Decodable, Sendable { let url: String, token: String }

    private func songs(missing n: Int) -> [Track] {
        var l: [Track] = [], seen: Set<String> = []
        for w in wants {
            for t in songs[w] ?? [] where tasks[t.id] == nil && !failed.contains(t.id) && files[t.id]?.name != Self.name(t) && seen.insert(t.id).inserted {
                l.append(t)
                if l.count == n { return l }
            }
        }
        return l
    }

    /// The server is somewhere else now. Songs on their way from the old address start again.
    func relocated() {
        guard let owner, let s: Address = try? owner.engine.now("stream", ["part": "/"]) else { return }
        if tasks.values.contains(where: { $0.originalRequest?.url?.absoluteString.hasPrefix(s.url) != true || $0.originalRequest?.value(forHTTPHeaderField: "X-Plex-Token") != s.token }) { restart() }
    }

    private func restart() {
        for t in tasks.values { t.cancel() }
        (tasks, parts, running) = ([:], [:], [])
        retry()
    }

    private func settle(_ id: String) { parts[id] = nil; running.remove(id) }

    private func moved(_ l: [Int: (Tag, Double)]) {
        guard let shelf else { return }
        let key = Self.key(shelf)
        for (id, (g, p)) in l where g.key == key && tasks[g.track]?.taskIdentifier == id {
            parts[g.track] = p
            if !running.contains(g.track) { running.insert(g.track) }
        }
    }

    private func ended(_ e: Catcher.End) {
        // Another library's songs are found when it's opened again.
        guard let shelf, e.tag.key == Self.key(shelf) else { return }
        let id = e.tag.track, mine = tasks[id]?.taskIdentifier == e.id
        if mine { tasks[id] = nil; settle(id) }
        switch e.how {
        case .landed(let n):
            guard needed.contains(id) else {
                if let folder { try? FileManager.default.removeItem(at: folder.appending(path: e.tag.name)) }
                break
            }
            if let folder, let old = files[id], old.name != e.tag.name { try? FileManager.default.removeItem(at: folder.appending(path: old.name)) }
            files[id] = File(name: e.tag.name, bytes: n)
            let was = whole
            count()
            if was != whole { changed() }
        case .stopped: break
        case .full where mine:
            log.error("no space for a song")
            full = true
        case .failed(let code) where mine:
            log.error("a song didn't arrive: \(code)")
            tries[id, default: 0] += 1
            if tries[id]! > 2 { failed.insert(id) } else {
                Task { try? await Task.sleep(for: .seconds(3)); feed() }
                return
            }
        default: break
        }
        feed()
    }

    /// iOS opened the app because songs have arrived.
    func woken(_ done: @escaping () -> Void) { catcher.woken(done) }
}

/// What a song on its way is, and where it goes. iOS gives this back after the app was closed.
nonisolated struct Tag: Sendable {
    let key: String, track: String, name: String
    init(key: String, track: String, name: String) { (self.key, self.track, self.name) = (key, track, name) }
    init?(_ s: String?) {
        guard let l = s?.split(separator: "|").map(String.init), l.count == 3 else { return nil }
        (key, track, name) = (l[0], l[1], l[2])
    }
    var text: String { "\(key)|\(track)|\(name)" }
}

/// Takes what iOS has fetched, on its own thread.
private nonisolated final class Catcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum How: Sendable { case landed(Int), stopped, full, failed(Int) }
    struct End: Sendable { let id: Int, tag: Tag, how: How }

    let base: URL
    @MainActor var moved: ([Int: (Tag, Double)]) -> Void = { _ in }
    @MainActor var ended: (End) -> Void = { _ in }
    @MainActor private var finish: (() -> Void)?
    private let lock = NSLock()
    private var heard: [Int: (Tag, Double)] = [:], hows: [Int: How] = [:], telling = false

    init(base: URL) { self.base = base }

    @MainActor func woken(_ done: @escaping () -> Void) { finish = done }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData n: Int64, totalBytesWritten got: Int64, totalBytesExpectedToWrite all: Int64) {
        guard let g = Tag(t.taskDescription) else { return }
        let size = all > 0 ? all : t.countOfBytesClientExpectsToReceive, p = size > 0 ? min(1, Double(got) / Double(size)) : 0
        lock.lock()
        heard[t.taskIdentifier] = (g, p)
        let first = !telling
        telling = true
        lock.unlock()
        // Ten times a second is plenty.
        if first { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in MainActor.assumeIsolated { tell() } } }
    }

    @MainActor private func tell() {
        lock.lock()
        let l = heard
        (heard, telling) = ([:], false)
        lock.unlock()
        moved(l)
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
        guard let g = Tag(t.taskDescription) else { return }
        let code = (t.response as? HTTPURLResponse)?.statusCode ?? 0, f = FileManager.default, folder = base.appending(path: g.key)
        var how = How.failed(code)
        if (200..<300).contains(code), let n = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, n > 0 {
            let to = folder.appending(path: g.name)
            if !f.fileExists(atPath: folder.path) { how = .stopped } else {
                try? f.removeItem(at: to)
                do { try f.moveItem(at: u, to: to); how = .landed(n) } catch { how = Self.reason(error) }
            }
        }
        lock.withLock { hows[t.taskIdentifier] = how }
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: (any Error)?) {
        guard let g = Tag(t.taskDescription) else { return }
        let known = lock.withLock { heard[t.taskIdentifier] = nil; return hows.removeValue(forKey: t.taskIdentifier) }
        let end = End(id: t.taskIdentifier, tag: g, how: e.map(Self.reason) ?? known ?? .failed(0))
        DispatchQueue.main.async { [self] in MainActor.assumeIsolated { ended(end) } }
    }

    private static func reason(_ e: any Error) -> How {
        let n = e as NSError, under = n.userInfo[NSUnderlyingErrorKey] as? NSError
        if n.domain == NSURLErrorDomain, n.code == NSURLErrorCancelled { return .stopped }
        let none = n.domain == NSCocoaErrorDomain && n.code == NSFileWriteOutOfSpaceError || [n, under].contains { $0?.domain == NSPOSIXErrorDomain && $0?.code == Int(ENOSPC) }
        return none ? .full : .failed(n.code)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) {
        DispatchQueue.main.async { [self] in MainActor.assumeIsolated { finish?(); finish = nil } }
    }
}
