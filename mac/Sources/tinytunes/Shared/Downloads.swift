import Foundation
import Observation

/// Albums, playlists, artist radios and single songs kept on this device, with their songs' own files. Each library has its own folder, because servers reuse the same numbers.
/// The engine says which songs are needed, and the system does the fetching, so it carries on while the app is closed.
@Observable final class Downloads {
    /// Something you chose to keep.
    struct Want: Decodable, Hashable {
        let playlist: Bool, id: String
        /// Just this song of the album.
        var song: String?
        var radio = false
        init(_ r: Record) { (playlist, id) = (r.kind == .playlist, r.id) }
        init(_ t: Track) { (playlist, id, song) = (false, t.album, t.id) }
        init(radio a: String) { (playlist, id, radio) = (false, a, true) }
        var asked: [String: Any] { ["playlist": playlist, "id": id, "song": song as Any? ?? NSNull(), "radio": radio] }
    }
    private struct Now: Decodable {
        struct Line: Decodable {
            let want: Want, songs: [Track], old: [Track]
            enum Key: CodingKey { case songs, old }
            init(from d: any Decoder) throws {
                want = try Want(from: d)
                let c = try d.container(keyedBy: Key.self)
                (songs, old) = (try c.decode([Track].self, forKey: .songs), try c.decode([Track].self, forKey: .old))
            }
        }
        struct Lines: Decodable { let wants: [Line], picked: [Track], covered: Set<String> }
        let lines: Lines?, kept: Set<String>, some: Set<String>, whole: Set<String>, drop: [String]
    }
    enum State: Equatable {
        case none, going(done: Int, of: Int), done
        case waiting
        /// Some songs couldn't be fetched, or don't fit.
        case stuck, full
    }
    enum Mark { case none, coming, waiting, stuck, full, here }
    private struct File { let name: String, bytes: Int }

    private(set) var wants: [Want] = []
    private var files: [String: File] = [:]
    /// Songs arriving now, and how much of each is here.
    private var parts: [String: Double] = [:]
    private(set) var running: Set<String> = []
    private var failed: Set<String> = []
    private var full = false
    /// It ran out of space, but a radio's old songs are making room.
    @ObservationIgnored private var tight = false
    private(set) var some: Set<String> = []
    private(set) var whole: Set<String> = []
    /// Songs that are here because something you chose needs them.
    private var kept: Set<String> = []
    /// Only an iPhone has mobile data.
    var roams = !Device.roams || settings.bool(forKey: "mobileDownloads") { didSet { settings.set(roams, forKey: "mobileDownloads"); restart() } }
    @ObservationIgnored var changed: () -> Void = {}
    /// A song you picked by itself has arrived.
    @ObservationIgnored var landed: (Track) -> Void = { _ in }

    @ObservationIgnored private weak var owner: Portable?
    @ObservationIgnored private var songs: [Want: [Track]] = [:]
    /// Songs that come with something else you chose, so they can't be removed one at a time.
    @ObservationIgnored private var covered: Set<String> = []
    @ObservationIgnored private(set) var picked: [Track] = []
    /// The songs a radio had before, while new ones arrive.
    @ObservationIgnored private var old: [Want: [Track]] = [:]
    private var picking: Set<String> = []
    @ObservationIgnored private var shelf: Shelfmark?
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var tries: [String: Int] = [:]
    /// The system has said what it was still fetching.
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var feeding = false
    @ObservationIgnored private let base = (ProcessInfo.processInfo.environment["TINYTUNES_FOLDER"].map { URL(filePath: $0) } ?? URL.applicationSupportDirectory.appending(path: "tinytunes")).appending(path: "songs")
    @ObservationIgnored private var catcher: Catcher!
    @ObservationIgnored private var session: URLSession!

    func start(_ m: Portable) {
        owner = m
        // Everything in it can be fetched again, so it stays out of backups.
        var folder = base.deletingLastPathComponent(), v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? folder.setResourceValues(v)
        catcher = Catcher(base: base)
        catcher.moved = { [weak self] l in self?.moved(l) }
        catcher.ended = { [weak self] e in self?.ended(e) }
        let c = URLSessionConfiguration.background(withIdentifier: "com.matthewlyle.tinytunes.songs" + (testing ? ".test" : ""))
        c.httpMaximumConnectionsPerHost = 2
        c.sessionSendsLaunchEvents = Device.roams
        c.httpAdditionalHeaders = ["X-Plex-Product": Say.app]
        session = URLSession(configuration: c, delegate: catcher, delegateQueue: nil)
        open()
    }

    func has(_ t: Track) -> Bool { files[t.id] != nil }
    var here: [String] { Array(files.keys) }
    func file(_ t: Track) -> URL? { folder.flatMap { d in files[t.id].map { d.appending(path: $0.name) } } }
    func isWanted(_ r: Record) -> Bool { wants.contains(Want(r)) }
    var bytes: Int { files.values.reduce(0) { $0 + $1.bytes } }

    func state(_ r: Record) -> State {
        let w = Want(r)
        // Picking every song of an album comes to the same thing.
        if !wants.contains(w), r.kind == .album, let n = owner?.lists.byID[r.id]?.tracks, n > 0, wants.count(where: { $0.song.map(kept.contains) == true && $0.id == r.id }) >= n { return .done }
        return state(w)
    }
    func state(radio a: String) -> State { state(Want(radio: a)) }
    func isPicking(radio a: String) -> Bool { picking.contains(a) }

    private func state(_ w: Want) -> State {
        guard wants.contains(w), let l = songs[w], !l.isEmpty else { return .none }
        let missing = l.filter { files[$0.id] == nil }
        if missing.isEmpty { return .done }
        if full { return .full }
        if owner?.mayDownload != true || missing.allSatisfy({ failed.contains($0.id) }) { return .stuck }
        return idle ? .waiting : .going(done: l.count - missing.count, of: l.count)
    }

    func progress(_ r: Record) -> Double { progress(Want(r)) }
    func progress(radio a: String) -> Double { progress(Want(radio: a)) }
    private func progress(_ w: Want) -> Double {
        guard let l = songs[w], !l.isEmpty else { return 0 }
        return l.reduce(0) { $0 + (files[$1.id] != nil ? 1 : parts[$1.id] ?? 0) } / Double(l.count)
    }

    func mark(_ t: Track) -> Mark {
        if kept.contains(t.id) { return .here }
        if running.contains(t.id) { return .coming }
        guard wants.contains(Want(t)) else { return .none }
        return full ? .full : failed.contains(t.id) ? .stuck : idle ? .waiting : .coming
    }
    func isCovered(_ t: Track) -> Bool { covered.contains(t.id) }
    func songs(radio a: String) -> [Track] { songs[Want(radio: a)] ?? [] }
    func ready(radio a: String) -> [Track] {
        let w = Want(radio: a), new = songs[w] ?? []
        return (new + (old[w] ?? []).filter { !new.contains($0) }).filter(has)
    }
    /// Songs on their way, the ones you picked included before they've begun.
    var arriving: Set<String> {
        guard !idle, !full else { return running }
        return running.union(wants.compactMap(\.song).filter { !kept.contains($0) && !failed.contains($0) })
    }

    /// Wi-Fi is what a waiting song waits for, and not any connection at all.
    var needsWiFi: Bool { !roams && owner?.staysOffline == false }
    private var idle: Bool { owner.map { $0.net == .none || $0.net == .mobile && !roams } ?? true }

    func keep(_ r: Record) { add(Want(r)) }
    func keep(_ t: Track) { add(Want(t)) }

    /// Picks a radio's songs and keeps them. For one that's here already, it picks others.
    func keep(radio a: String) async -> Bool {
        guard let owner, picking.insert(a).inserted else { return true }
        defer { picking.remove(a) }
        if shelf != owner.shelfmark { open() }
        let at = shelf
        guard (try? await owner.engine.call("keep_radio", ["artist": a])) == true, shelf == at else { return false }
        tell("look")
        arrange(Want(radio: a))
        return true
    }

    private func add(_ w: Want) {
        guard !wants.contains(w), let owner else { return }
        if shelf != owner.shelfmark { open() }
        tell("add", ["want": w.asked])
        guard wants.contains(w) else { return }
        arrange(w)
    }

    private func arrange(_ w: Want) {
        guard let owner else { return }
        retry()
        changed()
        // The sharp covers too, for Room without a connection.
        let albums = Set((songs[w] ?? []).map(\.album)).compactMap { owner.lists.byID[$0] }
        Task { for a in albums { _ = await owner.art.load(a, ArtStore.large) } }
    }

    func remove(_ r: Record) { remove(Want(r)) }
    func remove(_ t: Track) { remove(Want(t)) }
    func remove(radio a: String) { remove(Want(radio: a)) }
    private func remove(_ w: Want) {
        tell("remove", ["want": w.asked])
        let needed = needed
        for id in Set(tasks.keys).union(failed) where !needed.contains(id) {
            tasks.removeValue(forKey: id)?.cancel()
            settle(id)
            failed.remove(id)
        }
        full = false
        feed()
        changed()
    }

    /// Asks the engine, takes in the answer, and deletes the files it says can go. The playing song and the next are left until later.
    @discardableResult private func tell(_ what: String, _ more: [String: Any] = [:]) -> Bool {
        guard let owner else { return false }
        var q = more
        (q["do"], q["have"], q["hold"]) = (what, Array(files.keys), [owner.player.song?.track.id, owner.player.upcoming()?.id].compactMap(\.self))
        guard let now: Now = try? owner.engine.now("keep", q) else { return false }
        if let l = now.lines {
            wants = l.wants.map(\.want)
            songs = Dictionary(uniqueKeysWithValues: l.wants.map { ($0.want, $0.songs) })
            old = Dictionary(uniqueKeysWithValues: l.wants.map { ($0.want, $0.old) })
            (picked, covered) = (l.picked, l.covered)
        }
        for id in now.drop { delete(id) }
        if now.kept != kept { kept = now.kept }
        if now.some != some { some = now.some }
        if now.whole != whole { whole = now.whole }
        return !now.drop.isEmpty
    }

    func retry() {
        (failed, tries, full, tight) = ([], [:], false, false)
        feed()
    }

    func clear() {
        session.getAllTasks { l in l.forEach { $0.cancel() } }
        try? FileManager.default.removeItem(at: base)
        (wants, files, songs, tasks, parts, running, failed, tries, full) = ([], [:], [:], [:], [:], [], [], [:], false)
        tell("open", ["folder": folder?.path as Any? ?? NSNull()])
        changed()
    }

    func measure() async -> Int {
        let base = base
        return await Task.detached {
            let l = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? []
            return l.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        }.value
    }

    private var folder: URL? { shelf.map { base.appending(path: Self.key($0)) } }
    private static func key(_ s: Shelfmark) -> String { "\(s.server)-\(s.section)".filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }

    /// Shows what's here from the library in use. Whatever is still arriving for another one carries on.
    func open() {
        shelf = owner?.shelfmark
        (wants, files, songs, tasks, parts, running, failed, tries, full, ready) = ([], [:], [:], [:], [:], [], [], [:], false, false)
        // A song can have an older file under another name. Only the newest is kept.
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let all = (folder.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: Array(keys)) } ?? []).map { ($0, try? $0.resourceValues(forKeys: keys)) }
        for (u, v) in all.sorted(by: { ($0.1?.contentModificationDate ?? .distantPast) > ($1.1?.contentModificationDate ?? .distantPast) }) {
            guard let id = u.lastPathComponent.firstIndex(of: "_").map({ String(u.lastPathComponent[..<$0]) }) else { continue }
            if files[id] == nil { files[id] = File(name: u.lastPathComponent, bytes: v?.fileSize ?? 0) } else { try? FileManager.default.removeItem(at: u) }
        }
        tell("open", ["folder": folder?.path as Any? ?? NSNull()])
        guard let shelf else { return }
        let key = Self.key(shelf)
        session.getTasksWithCompletionHandler { [weak self] _, _, l in
            DispatchQueue.main.async {
                guard let self, self.shelf == shelf else { return }
                for t in l where t.state == .running || t.state == .suspended {
                    guard let g = Tag(t.taskDescription), g.key == key else { continue }
                    if self.needed.contains(g.track), self.tasks[g.track] == nil {
                        self.tasks[g.track] = t
                        // The app can have ended while they waited for a song.
                        if !self.waits { t.resume() }
                    } else { t.cancel() }
                }
                if self.owner?.staysOffline == true { self.hold() }
                self.ready = true
                self.feed()
            }
        }
    }

    func check() {
        guard let owner else { return }
        if shelf != owner.shelfmark { return open() }
        let was = picked
        tell("check")
        retry()
        if picked != was { changed() }
    }

    private var needed: Set<String> { Set((Array(songs.values) + Array(old.values)).joined().map(\.id)) }

    private func delete(_ id: String) {
        guard let folder, let f = files[id] else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: f.name))
        files[id] = nil
    }

    /// Its file's name changes when the file on the server does.
    private static func name(_ t: Track) -> String {
        let end = (t.part as NSString).pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return "\(t.id)_\(t.part.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }).\(end.isEmpty ? "audio" : end)"
    }

    /// Hands the system the songs that are missing, a few at a time so nothing on screen waits.
    private func feed() {
        guard ready, !feeding, owner?.staysOffline == false, owner?.mayDownload == true, let shelf, shelf == owner?.shelfmark, !full, tasks.count < 200 else { return }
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
            if !waits { task.resume() }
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
        hold()
        retry()
    }

    @ObservationIgnored private var waits = false
    /// The song that's playing needs the connection more.
    func wait(_ on: Bool) {
        waits = on
        for t in tasks.values { if on { t.suspend() } else { t.resume() } }
    }

    /// Stops fetching. What's missing starts again later.
    func hold() {
        for t in tasks.values { t.cancel() }
        (tasks, parts, running) = ([:], [:], [])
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
            let was = (some, whole)
            tell("landed")
            if tight { tight = tell("swap") }
            if was != (some, whole) { changed() }
            if let t = wants.first(where: { $0.song == id }).flatMap({ songs[$0]?.first }), !isCovered(t) { landed(t) }
        case .stopped: break
        case .full where mine:
            log.error("no space for a song")
            tight = tell("swap")
            full = !tight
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

/// What a song on its way is, and where it goes. The system gives this back after the app was closed.
nonisolated struct Tag: Sendable {
    let key: String, track: String, name: String
    init(key: String, track: String, name: String) { (self.key, self.track, self.name) = (key, track, name) }
    init?(_ s: String?) {
        guard let l = s?.split(separator: "|").map(String.init), l.count == 3 else { return nil }
        (key, track, name) = (l[0], l[1], l[2])
    }
    var text: String { "\(key)|\(track)|\(name)" }
}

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
