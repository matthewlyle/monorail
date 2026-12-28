import AVFoundation
import AppKit
import SwiftUI

/// Drives the app and times every frame. Only runs when TINYTUNES_BENCH is set.
final class Bench: NSObject {
    private static var running: Bench?
    private var last = 0.0, gaps: [Double] = [], due = 0.0

    @objc private func tick(_ l: CADisplayLink) {
        if last > 0 { gaps.append((l.timestamp - last) * 1000) } else { Bench.note("first frame") }
        last = l.timestamp
        due = l.duration * 1000
    }

    /// When things happened while the app opened, in ms since macOS started it.
    private static var notes: [(String, Double)] = []
    static func note(_ n: String) {
        guard ProcessInfo.processInfo.environment["TINYTUNES_BENCH"] != nil else { return }
        var i = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &i, &size, nil, 0) == 0 else { return }
        let t = i.kp_proc.p_starttime
        notes.append((n, (Date.now.timeIntervalSince1970 - Double(t.tv_sec) - Double(t.tv_usec) / 1e6) * 1000))
    }
    private static func memory() -> Int {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Int(i.phys_footprint >> 20)
    }

    private func part(_ name: String, _ f: () async -> Void) async {
        gaps = []
        await f()
        let g = gaps.sorted(by: >)
        print("\(name): \(g.count) frames, screen \(String(format: "%.1f", due)) ms, late \(g.filter { $0 > due * 1.5 }.count), worst \(g.prefix(4).map { String(format: "%.0f", $0) })")
    }

    /// Every stretch the main thread was busy for longer than a frame, counted from the last mark.
    private static var stretches: [(at: Double, ms: Double)] = [], woke = 0.0, marked = 0.0
    private static func watch() {
        let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.afterWaiting, .beforeWaiting, .entry, .exit]).rawValue, true, .max) { _, a in
            let now = CACurrentMediaTime()
            if a == .beforeWaiting || a == .exit { if woke > 0, now - woke > 0.008 { stretches.append(((woke - marked) * 1000, (now - woke) * 1000)) }; woke = 0 } else { woke = now }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
    }
    private func hold(_ name: String, _ rest: Int, _ f: () -> Void) async {
        await Bench.wait(rest); (gaps, Bench.stretches) = ([], []); Bench.marked = CACurrentMediaTime(); f(); let took = (CACurrentMediaTime() - Bench.marked) * 1000
        await Bench.wait(rest)
        print("\(name): answers in \(String(format: "%.1f", took)) ms, late \(gaps.filter { $0 > due * 1.5 }.map { Int($0) }), busy \(Bench.stretches.map { "\(Int($0.ms)) at \(Int($0.at))" })")
    }

    static func run(_ m: Model, _ w: NSWindow) {
        setbuf(stdout, nil)
        let b = Bench()
        running = b
        let link = w.displayLink(target: b, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        print("window \(w.windowNumber)")
        Task { await drive(m, w, b) }
    }

    private static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    /// How long opening takes, what it's made of, and what the main thread does while the library is checked.
    /// Run it twice: the first run has nothing saved.
    @_optimize(none) private static func launch(_ m: Model, _ b: Bench) async {
        watch(); marked = CACurrentMediaTime()
        func since(_ t: Double) -> String { String(format: "%.1f", (CACurrentMediaTime() - t) * 1000) }
        let limit = CACurrentMediaTime() + 60
        while m.isEmptyLibrary, CACurrentMediaTime() < limit { await wait(5) }
        note("albums in memory")
        let first = m.view!.pages.current.shelves.first?.entries.prefix(6).compactMap(\.covers.first).filter { $0.thumb != nil } ?? []
        while !first.allSatisfy({ m.art.ready($0, ArtStore.small) != nil }), CACurrentMediaTime() < limit { await wait(5) }
        note("Home's first covers")
        await wait(500)
        while m.isUpdating, CACurrentMediaTime() < limit { await wait(20) }
        note("checked with the server")
        await wait(2500)
        for (n, t) in notes { print("  \(n): \(Int(t)) ms") }
        print("busy after opening \(stretches.map { "\(Int($0.ms)) at \(Int($0.at))" }), late \(b.gaps.filter { $0 > b.due * 1.5 }.count) of \(b.gaps.count), memory \(memory()) MB")
        func cost(_ n: String, _ f: () -> Void) { var l: [Double] = []; for _ in 0..<5 { let t = CACurrentMediaTime(); f(); l.append((CACurrentMediaTime() - t) * 1000) }; print("  \(n): \(String(format: "%.1f", l.sorted()[2])) ms") }
        cost("reading the library from the engine") { _ = try? m.engine.now("library") as Library }
        cost("indexing it") { _ = Lists(m.lists.library) }
        cost("comparing it") { let l = m.lists.library; _ = l == (try? m.engine.now("library")) }
        cost("colours") { _ = try? m.engine.now("palettes") as [String: String] }
        cost("Home") { _ = try? m.engine.now("home") as HomeList }
        for (n, l) in [("albums", PageList.albums), ("artists", .artists), ("playlists", .playlists), ("collections", .collections)] { cost("listing \(n)") { _ = m.entries(l, .artist) } }
        cost("albums by last played") { _ = m.entries(.albums, .played) }
        cost("filling every page") { m.fill() }
        NSApp.terminate(nil)
    }

    /// Not optimised: it only gives orders, and optimising something this long makes every build take minutes.
    @_optimize(none) private static func drive(_ m: Model, _ w: NSWindow, _ b: Bench) async {
            if ProcessInfo.processInfo.environment["TINYTUNES_PART"] == "launch" { return await launch(m, b) }
            await wait(3500)
            let only = ProcessInfo.processInfo.environment["TINYTUNES_PART"] ?? "all", v = m.view!, mark = ProcessInfo.processInfo.environment["TINYTUNES_BENCH"]!
            print("albums \(m.lists.library.albums.count), trouble \(m.trouble ?? "none")")
            @MainActor func still(_ n: String) async { picture(w, "\(mark)/\(n).png"); await wait(100) }
            var answers: [Double] = []
            @MainActor func timed(_ f: () -> Void) { let t = CACurrentMediaTime(); f(); answers.append((CACurrentMediaTime() - t) * 1000) }
            @MainActor func said(_ n: String) { let a = answers.sorted(); answers = []; if !a.isEmpty { print("  \(n) answers in \(String(format: "%.1f", a[a.count / 2])) ms, worst \(String(format: "%.1f", a.last!))") } }
            @MainActor func open(_ i: Int, _ shelf: Int = 0) { timed { let s = v.pages.current.shelves[shelf]; _ = v.pages.current.reveal(s, i); m.go(s, i) } }
            @MainActor func rest(_ n: String) { print("\(n): layers \(v.layerCount), shown \(m.shown?.title ?? "none"), open \(m.isOpen), deep \(v.pages.isDeep), tab \(m.tab), hidden tiles \(v.pages.current.shelves.filter { $0.away != nil }.count), pages \(v.pages.subviews.filter { !$0.isHidden }.count) of \(v.pages.subviews.count)") }
            func ms(_ n: Double) async { await wait(Int(n * slow)) }
            if m.stage != .ready, !only.hasPrefix("welcome") { await still("signin"); return NSApp.terminate(nil) }
                /// A real click or key, sent through the app's own event queue. Places count from the top left.
                @MainActor func click(_ x: CGFloat, _ y: CGFloat) async {
                    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        NSApp.postEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: v.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                        await wait(40)
                    }
                    await wait(800)
                }
                @MainActor func key(_ code: UInt16, _ c: String = "", _ f: NSEvent.ModifierFlags = []) async {
                    NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false)
                    await wait(700)
                }
                @MainActor func check(_ n: String, _ ok: Bool) { print("\(ok ? "ok  " : "FAIL") \(n)") }
                @MainActor func middle(_ i: Int, _ shelf: Int = 0) -> CGPoint { let r = v.pages.current.place(v.pages.current.shelves[shelf], i); return CGPoint(x: r.midX, y: r.midY) }
                @MainActor func tabX(_ i: Int) -> CGFloat { m.bar.frame.minX + 5 + 82 * (CGFloat(i) + 0.5) }
            @discardableResult @MainActor func until(_ t: Double, _ f: () -> Bool) async -> Bool { let end = CACurrentMediaTime() + t; while CACurrentMediaTime() < end { if f() { return true }; await wait(40) }; return f() }
            @MainActor func pull(_ from: CGPoint, _ to: CGPoint) async {
                func send(_ t: NSEvent.EventType, _ p: CGPoint) { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
                send(.leftMouseDown, from)
                for i in 1...20 { await wait(12); send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * CGFloat(i) / 20, y: from.y + (to.y - from.y) * CGFloat(i) / 20)) }
                await wait(12); send(.leftMouseUp, to); await wait(700)
            }
            @MainActor func mid(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
            @MainActor func names() -> [String] { m.queue.map(\.track.title) }
            @MainActor func right(_ p: CGPoint) -> [String] { v.queue.menu(for: NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)?.items.map(\.title) ?? [] }
            @MainActor func found() async { for _ in 0..<40 where m.after.isEmpty { await wait(50) } }
            @_optimize(none) @MainActor func part28() async {
                let n = w.windowNumber, scenes = ProcessInfo.processInfo.environment["TINYTUNES_SCENES"]?.split(separator: ",").map(String.init)
                func film(_ name: String, _ secs: Double = 1.1, _ f: () -> Void) async {
                    if let scenes, !scenes.contains(name) { f(); await wait(1500); return }
                    let t = Reel.start(n, "\(mark)/\(name)", secs)
                    await wait(60); f(); await t.value; await wait(500)
                }
                func hit(_ q: String, _ k: Hit.Kind) async -> Int? { for c in q { NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: 0)!, atStart: false); await wait(30) }; await wait(500); return m.hits.firstIndex { $0.kind == k } }
                await until(5) { !m.isEmptyLibrary }; await wait(800)
                for sh in v.pages.current.shelves { for (i, e) in sh.entries.enumerated() { if case .artist = e.go { await film("home-artist", 1.8) { m.go(sh, i) }; await film("home-artist-back", 1.4) { m.back() }; break } } }
                if scenes?.contains("queue-in") == true {
                    let few = m.lists.library.albums.filter { $0.tracks > 3 && $0.tracks < 6 }, was = m.similar; if was { m.toggleSimilar() }
                    m.start([Lists.record(few[0])]); await wait(900); await film("queue-in") { m.showQueue(true) }
                    m.go(to: .albums); await wait(900); m.showQueue(true); await wait(900)
                    await film("queue-grow") { m.enqueue(v.pages.current.shelves[0], 1) }; await film("queue-shrink") { m.remove(Set(m.queue.dropFirst(2).map(\.id))) }; await film("queue-out") { m.showQueue(false) }
                    if was { m.toggleSimilar() }
                }
                await film("tab-albums") { m.go(to: .albums) }; await film("tab-playlists") { m.go(to: .playlists) }; await film("open-playlist") { open(0) }; await film("close-playlist") { m.back() }
                await film("tab-collections") { m.go(to: .collections) }; await film("open-collection") { open(0) }; await film("close-collection") { m.back() }
                m.go(to: .albums); await wait(700); v.pages.current.scroll(to: 6000); await wait(900); await film("open-album") { open(0) }; await film("close-album") { m.back() }
                let names = Array(Set(m.lists.library.albums.map(\.artist))).sorted(), known = names.filter { n in ((try? m.engine.now("artist", ["name": n, "ask": false])) as Artist?)?.similar.isEmpty == false }
                print("artists \(names.count), with similar ones \(known.count)")
                let one = known.first ?? names[3]
                await film("artist-first", 2.4) { m.openArtist(one) }
                func near() -> String { (v.pages.current as? ArtistPage)?.look.words.artist?.similar.first?.name ?? names[7] }
                let p = v.pages.current; p.scroll(to: 99999); await wait(600); let two = near(); print("from \(one) to \(two)")
                let ap = p as! ArtistPage; check("the photo is known", ap.face(two) != nil); await film("artist-artist", 2.4) { m.openArtist(two, face: ap.face(two)) }; await film("artist-back") { m.back() }
                v.pages.current.scroll(to: 99999); await wait(400); await film("artist-again", 1.6) { m.openArtist(two, face: (v.pages.current as? ArtistPage)?.face(two)) }
                await film("artist-album") { open(0) }; await film("album-artist") { m.openArtist(two) }; m.go(to: .home); await wait(900)
                if let i = await hit("love", .record) { await film("search-album") { m.pick(i, []) } }; m.back(); await wait(900)
                if let i = await hit("ken", .artist) { await film("search-artist", 2) { m.pick(i, []) } }; m.go(to: .home); await wait(900); print("deep \(v.pages.isDeep)")
                open(0); await wait(900); await film("play") { m.play() }; await wait(900); await film("queue-open") { m.showQueue(true) }; await film("queue-close") { m.showQueue(false) }; await film("home-back") { m.back() }
                NSApp.terminate(nil)
            }
            @_optimize(none) @MainActor func part27() async {
                let home = Shelfmark(server: "fake", section: "5"), cabin = Shelfmark(server: "cabin", section: "5"), P = m.piles
                func both(_ n: String) async { let sw = SettingsWindow.open; print("frames \(n) \(w.frame) \(sw?.frame ?? w.frame)"); await still(n + "-main"); if let sw { picture(sw, "\(mark)/\(n)-set.png"); if let o = sw.childWindows?.first { picture(o, "\(mark)/\(n)-over.png") } } }
                await until(5) { !m.isEmptyLibrary }; await wait(500)
                SettingsWindow.show(m, quiet: true, choosing: true); let sw = SettingsWindow.open!
                check("every library gets a stack", await until(10) { [home, cabin, Shelfmark(server: "fake", section: "3")].allSatisfy { P.cards[$0]?.count == 3 } }); await wait(500); await both("rest")
                let top = P.cards[cabin]!.last!.id; 
                m.change(to: cabin); check("a slow one grows a pile", await until(5) { P.growing == cabin }); await wait(1600); await both("grow1"); let n = P.cards[cabin]!.count, a = P.arrived; await wait(1500); await both("grow2")
                check("more covers and a higher count (\(n) → \(P.cards[cabin]!.count), \(Int(a * 100))% → \(Int(P.arrived * 100))%)", P.cards[cabin]!.count >= n && P.arrived >= a)
                m.change(to: home); check("changing your mind puts it back", await until(3) { P.growing == nil && P.cards[cabin]?.count == 3 && m.heading == nil }); await wait(500); await both("back")
                m.change(to: cabin); await until(5) { P.growing == cabin }; await wait(600); sw.keys.turn(false); await wait(700); await both("coming"); check("the first page carries on fetching it", m.heading == cabin && sw.places[cabin] != nil && sw.places[home] == nil); sw.keys.turn(true); await wait(500); check("then it flies", await until(30) { m.flight != nil || m.calm && m.shelfmark == cabin }); check("every cover is ready before it sets off (\(m.flight?.bare ?? 0) weren't)", m.flight?.bare ?? 0 == 0); let went = CACurrentMediaTime()
                for (i, at) in [0.12, 0.3, 0.5, 0.75, 1.0, 1.25].enumerated() { let left = at * slow - (CACurrentMediaTime() - went); if left > 0 { await wait(Int(left * 1000)) }; await both("fly\(i)") }
                check("and lands (\(top))", await until(10 * slow) { m.flight == nil }); await still("landed"); await wait(700); await still("after"); check("Settings is gone", SettingsWindow.open == nil && P.cards.isEmpty)
                let p = m.view!.pages.current; check("every tile is where it belongs", p.shelves.allSatisfy { $0.stray == 0 }); check("the cover on top is Home's first (\(p.shelves.compactMap { $0.entries.first?.covers.first?.id }))", p.shelves.contains { $0.entries.first?.covers.first?.id == top })
                m.go(to: .albums); await wait(700); SettingsWindow.show(m, quiet: true, choosing: true); await until(5) { P.cards[home]?.count == 3 }; await wait(400); let asked = CACurrentMediaTime(); m.change(to: home); check("ready at once, no pile", await until(3) { m.flight != nil || m.calm && m.shelfmark == home } && P.growing == nil); check("and every cover is ready (\(m.flight?.bare ?? 0) weren't, after \(Int((CACurrentMediaTime() - asked) * 1000)) ms)", m.flight?.bare ?? 0 == 0); await wait(Int(120 * slow)); await both("quick0"); await wait(Int(300 * slow)); await both("quick1"); m.flight?.end(); check("a click lands it early", m.flight == nil && SettingsWindow.open == nil && m.view!.pages.current.shelves.allSatisfy { $0.stray == 0 }); await still("early")
                open(2); await wait(Int(900 * slow)); SettingsWindow.show(m, quiet: true, choosing: true); await until(5) { P.cards[cabin]?.count == 3 }; m.change(to: cabin); check("from an album", await until(8) { m.flight != nil } || m.calm); await wait(Int(130 * slow)); await both("album0"); await wait(Int(500 * slow)); await both("album1"); await until(9 * slow) { m.flight == nil }; await wait(500); await still("album2"); check("Home, with nothing left over", !m.isOpen && m.tab == .home && m.view!.subviews.filter { $0 is StageView }.isEmpty && NSApp.windows.filter { $0.isVisible }.count == 1)
                SettingsWindow.show(m, quiet: true, choosing: true); await until(5) { P.cards[home]?.count == 3 }; m.change(to: home); await until(5) { m.shelfmark == home && m.flight == nil }; await wait(300)
                SettingsWindow.show(m, quiet: true); await until(5) { P.cards[cabin]?.count == 3 }; m.change(to: cabin); check("it flies from the first page too", await until(3) { m.flight != nil } || m.calm); await wait(Int(300 * slow)); await both("first"); check("and lands", await until(5 * slow) { m.flight == nil && m.shelfmark == cabin && SettingsWindow.open == nil }); await wait(400); SettingsWindow.show(m, quiet: true, choosing: true); await until(5) { P.cards[home]?.count == 3 }; m.change(to: home); await until(5) { m.shelfmark == home && m.flight == nil }; await wait(300)
                SettingsWindow.show(m, quiet: true, choosing: true); m.change(to: cabin); SettingsWindow.open?.close(); check("closed Settings just fades", await until(5) { m.shelfmark == cabin } && m.flight == nil); await wait(500); await still("closed")
                b.gaps = []; SettingsWindow.show(m, quiet: true, choosing: true); await until(5) { P.cards[home]?.count == 3 }; await b.part("a flight") { m.change(to: home); await until(3) { m.flight != nil }; await until(5 * slow) { m.flight == nil } }
                await until(5) { m.shelfmark == home && m.flight == nil }; await wait(400)
                func reel(_ n: String, _ to: Shelfmark) async {
                    SettingsWindow.show(m, quiet: true, choosing: true); await until(5) { P.cards[to]?.count == 3 }; await wait(900); let s = SettingsWindow.open!; picture(s, "\(mark)/\(n)-set.png"); print("  settings \(s.frame) over \(w.frame), the one in use at \(s.places[m.shelfmark!]!.midY)"); check("Settings opens over the middle", abs(s.frame.midY - w.frame.midY) < 2 && abs(s.frame.midX - w.frame.midX) < 2)
                    let t = Reel.start(w.windowNumber, "\(mark)/\(n)", 2); await wait(60); s.keys.at = .library(to); s.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: s.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 36)!); check("Return changes library", await until(2) { m.flight != nil || m.calm && m.shelfmark == to }); if n == "far", let o = s.childWindows?.first { await wait(300); picture(o, "\(mark)/far-over.png") }; await t.value; await until(5) { m.flight == nil }; await wait(400)
                }
                for (n, mid) in [("veil", 700), ("veilquick", 120)] {
                    await wait(300); let t = Reel.start(w.windowNumber, "\(mark)/\(n)", 1.6)
                    await b.part("the blur \(n)") { await wait(60); SettingsWindow.show(m, quiet: true); await wait(mid); if n == "veil" { let c = NSPoint(x: 30, y: 200), v = w.contentView!.hitTest(c); check("the page takes no clicks", v === m.view!.veil); v?.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: c, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) } else { let s = SettingsWindow.open!; s.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: s.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!) }; await wait(500) }
                    await t.value; check("closed, and sharp again", SettingsWindow.open == nil && m.view!.veil.isHidden)
                }
                await reel("near", cabin); check("the title is the library's name", m.libraryName == "Music"); await reel("far", home)
                NSApp.terminate(nil); _ = sw
            }
            @_optimize(none) @MainActor func part31() async {
                func film(_ name: String, _ secs: Double = 1.3, _ f: () -> Void) async { let t = Reel.start(w.windowNumber, "\(mark)/\(name)", secs); await wait(60); f(); await t.value; await wait(400) }
                await until(5) { !m.isEmptyLibrary }; m.go(to: .artists); await wait(900)
                let s = v.pages.current.shelves[0], who = ProcessInfo.processInfo.environment["TINYTUNES_SCENES"]?.split(separator: ",").map(String.init) ?? ["Charli xcx", "Mogwai", "LUCKI", "Lil Wayne"]
                for n in who {
                    guard let i = s.entries.firstIndex(where: { $0.title == n }) else { print("no \(n)"); continue }
                    v.pages.current.scroll(to: max(0, s.rect(i).minY - 200)); await wait(1500); await until(12) { v.pages.current.face(n) != nil }
                    let q = n.filter(\.isLetter); await film(q, 2) { m.go(s, i) }; await wait(900); await still("\(q)-open"); await film("\(q)-back") { m.back() }
                }
                NSApp.terminate(nil)
            }
            @_optimize(none) @MainActor func part30() async {
                await until(5) { !m.isEmptyLibrary }
                func artist() -> ArtistPage? { v.pages.current as? ArtistPage }
                func keys(_ n: Int) -> String? { NSApp.mainMenu?.item(withTitle: "View")?.submenu?.items[n].keyEquivalent }
                check("all five are on at first", m.tabs == Tab.allCases); m.choose(.artists); await wait(500); check("Artists switches off", m.tabs == [.home, .albums, .playlists, .collections]); await still("home")
                v.pages.current.scroll(to: 99999); await wait(300); await still("home-end")
                check("Command-3 is Playlists", keys(3) == "3" && keys(2) == "")
                let hp = v.pages.current, row = hp.paper.frame.height
                let faces = hp.shelves[2]; check("Home has a row of round photos", hp.shelves.count == 3 && faces.entries.count == 20 && faces.entries.allSatisfy { $0.look == .face } && faces.stray == 0)
                m.go(faces, 1); await wait(900); check("one opens their page", artist()?.name == faces.entries[1].title); m.back(); await wait(900); check("and closes back into the row", v.pages.current === hp && faces.away == nil && faces.stray == 0)
                m.go(to: .artists); await wait(700); check("without a tab it opens over Home", m.tab == .home && v.pages.isDeep && (v.pages.current as? GridPage)?.list == .artists); await still("from-home")
                let deep = v.pages.current.shelves[0]; m.order(.artists, by: .added); await wait(700); check("and sorts there too", deep.stray == 0 && m.order(.artists) == .added); m.order(.artists, by: .artist); await wait(700)
                open(4); await wait(1400); check("an artist opens from there", artist()?.name == deep.entries[4].title); m.back(); await wait(900); check("back to the list", v.pages.current.shelves[0] === deep && deep.away == nil); m.back(); await wait(600); check("back to Home", !v.pages.isDeep && v.pages.current === hp)
                m.choose(.artists); await wait(700); check("switched on, it's the third tab", m.tabs == Tab.allCases && keys(2) == "3" && keys(4) == "5"); check("and Home has no row for it", hp.paper.frame.height < row && hp.shelves.count == 2); await still("five")
                await click(m.bar.frame.minX + 5 + m.bar.tab * 2.5, v.bounds.height - 45); check("a click goes there", m.tab == .artists); await wait(500); await still("artists")
                let p = v.pages.current as! GridPage, s = p.shelf, names = Set(m.lists.library.albums.map(\.artist))
                check("everyone is there once (\(s.entries.count))", s.entries.count == names.count && Set(s.entries.map(\.title)) == names)
                check("in the library's order", s.entries.map(\.title) == m.entries(.albums, .artist).map { if case .record(let r) = $0.go { r.artist! } else { "" } }.reduce(into: []) { if $0.last != $1 { $0.append($1) } })
                let newest = Dictionary(grouping: m.lists.library.albums, by: \.artist).mapValues { $0.map(\.added).max()! }
                m.order(.artists, by: .added); await wait(900); let a = s.entries.map { newest[$0.title]! }; check("Newly added goes by their newest", a == a.sorted(by: >) && s.stray == 0); await still("added")
                for _ in 0..<6 { for o in [Sort.played, .artist, .added] { m.order(.artists, by: o); await wait(600); if s.stray != 0 { check("sorting \(o) \(s.why)", false) } } }
                m.order(.artists, by: .played); await wait(900); check("Last played works \(s.stray == 0 ? "" : s.why)", s.stray == 0); m.sorting = true; await wait(500); await still("sort"); m.sorting = false; m.order(.artists, by: .artist); await wait(900)
                let i = s.entries.firstIndex { $0.title == "Charli xcx" }!; _ = p.reveal(s, i); await wait(900); let c = middle(i)
                await click(c.x, c.y); await wait(700); check("a photo opens the artist", artist()?.name == "Charli xcx"); await still("artist"); check("nothing is missing from the grid", s.away == nil)
                await key(53); await wait(500); check("Escape goes back, and the photo is home", v.pages.current === p && s.away == nil && s.stray == 0); await still("back")
                for (t, first) in [(Tab.playlists, Sort.played), (.collections, .artist)] {
                    m.go(to: t); await wait(700); let g = (v.pages.current as! GridPage).shelf, all = Set(g.entries.map(\.title)); check("\(t.name) starts in its usual order", m.order(t) == first)
                    for o in [Sort.artist, .added, .played] {
                        m.order(t, by: o); await wait(900); check("\(t.name) by \(o.rawValue): \(g.entries.prefix(3).map(\.title)) \(g.stray == 0 ? "" : g.why)", g.stray == 0 && Set(g.entries.map(\.title)) == all)
                        if o == .artist { let l = g.entries.map(\.title).filter { $0 != "Liked Songs" }; check("in name order", l == l.sorted { $0.localizedStandardCompare($1) == .orderedAscending }) }
                    }
                    m.sorting = true; await wait(500); await still("sort-\(t)"); m.sorting = false; await wait(300)
                    if t == .playlists { let last = g.entries.last!; m.start(last.go); await wait(600); m.toggle(); m.go(to: .home); await wait(600); m.go(to: t); await wait(700); check("one you've just played comes first", g.entries.first { $0.title != "Liked Songs" }?.title == last.title) }
                    m.order(t, by: first); await wait(700)
                }
                m.go(to: .artists); await wait(700)
                for gap in [0, 60, 150, 260, 380, 520] { m.go(s, i); await wait(100 + gap); m.back(); await wait(900); check("back after \(gap) ms", v.pages.current === p && s.away == nil && s.stray == 0 && v.pages.subviews.count { $0 is ArtistPage } == 0) }
                m.go(s, i); await wait(900); artist()?.scroll(to: 300); await wait(200); m.back(); await wait(700); check("scrolled down it fades", v.pages.current === p && s.away == nil)
                m.go(s, i); await wait(1200); if let n = artist()?.look.words.artist?.similar.first?.name { await until(4) { artist()?.face(n) != nil || { artist()?.scroll(to: 99999); return false }() }; let was = artist()!; was.look.words.visit(n); await wait(1300); check("a similar artist opens too", artist()?.name == n); m.back(); await wait(900); check("and closes", artist() === was) }
                m.go(to: .artists); await wait(700); check("the tab again goes back to the list", v.pages.current === p && s.away == nil)
                b.gaps = []; await b.part("opening") { for _ in 0..<5 { timed { m.go(s, i) }; await wait(1000); timed { m.back() }; await wait(800) } }; said("a photo")
                await b.part("scrolling") { for y in stride(from: 0, to: 4000, by: 40) as StrideTo<Double> { p.scroll(to: y); await wait(8) } }
                w.setContentSize(NSSize(width: 720, height: 560)); await wait(700); await still("narrow"); check("five tabs and the song fit (\(Int(m.bar.frame.width)) of 720)", m.bar.frame.minX >= 0 && m.bar.frame.maxX <= 720); m.start(s.entries[i].go); await wait(1000); await still("narrow-playing"); check("with a song too", m.bar.frame.minX >= 8 && m.bar.frame.maxX <= 712); m.player.playing ? m.toggle() : ()
                w.setContentSize(NSSize(width: 1100, height: 740)); await wait(500)
                SettingsWindow.show(m, quiet: true); let sw = SettingsWindow.open!; await until(5) { m.listed }; await wait(500); picture(sw, "\(mark)/settings.png")
                func press(_ codes: UInt16...) async { for c in codes { sw.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sw.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: c)!); await wait(80) } }
                sw.keys.at = .tab(.albums); await press(124); check("right goes along the tabs", sw.keys.at == .tab(.artists)); picture(sw, "\(mark)/settings-ring.png")
                await press(36); await wait(600); check("Return switches Artists off, and you're on Home", !m.tabs.contains(.artists) && m.tab == .home && v.pages.current === hp); picture(sw, "\(mark)/settings-off.png")
                await press(125); check("down goes past them", sw.keys.at == .out); await press(126); check("and up comes back", sw.keys.at == .tab(.albums)); check("it's remembered", settings.stringArray(forKey: "tabs") == ["home", "albums", "playlists", "collections"])
                for t in Tab.allCases.dropFirst() where m.tabs.contains(t) { m.choose(t) }; await wait(500); check("only Home left", m.tabs == [.home]); sw.close(); await wait(500); v.pages.current.scroll(to: 99999); await wait(300); await still("only-home")
                for t in Tab.allCases.dropFirst() { m.go(to: t); await wait(500); check("\(t.name) opens from Home", (v.pages.current as? GridPage)?.list == t && m.tab == .home); m.back(); await wait(400) }
                rest("artists"); NSApp.terminate(nil)
            }
            @_optimize(none) @MainActor func part26() async {
                func ask(_ q: String) async { _ = try? await URLSession.shared.data(from: URL(string: ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]! + "/do?" + q)!) }
                func about() -> String { let a = m.lists.library.albums; return "\(a.count) albums, first \(a.first?.title ?? "none")" }
                let home = Shelfmark(server: "fake", section: "5"), cabin = Shelfmark(server: "cabin", section: "5"), live = Shelfmark(server: "fake", section: "3")
                await until(5) { !m.isEmptyLibrary }
                var r = URLRequest(url: URL(string: ProcessInfo.processInfo.environment["OTHER"]! + "/library/sections/5/all?type=9")!); r.setValue("test", forHTTPHeaderField: "X-Plex-Token")
                let twinID = ((try? JSONSerialization.jsonObject(with: await URLSession.shared.data(for: r).0)) as? [String: [String: Any]])?["MediaContainer"]?["Metadata"].flatMap { ($0 as? [[String: Any]])?.first?["ratingKey"] as? String } ?? ""
                let first = m.lists.library, one = first.albums.first { $0.id == twinID }!
                await key(43, ",", .command); SettingsWindow.show(m, quiet: true); let sw = SettingsWindow.open!
                await still("before"); picture(sw, "\(mark)/finding.png")
                check("it lists both servers", await until(8) { m.listed && m.listing.servers.map(\.name) == ["Home server", "Cabin"] })
                check("with their libraries (\(m.listing.servers.map { $0.libraries.map(\.title) }))", m.listing.servers.map { $0.libraries.map(\.title) } == [["Live recordings", "Music"], ["Music"]])
                check("and who's signed in", m.listing.who == "sam@example.com"); check("the one in use is marked", m.shelfmark == home)
                await wait(500); picture(sw, "\(mark)/settings.png")
                func press(_ codes: UInt16..., shift: Bool = false) async { for c in codes { sw.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 0, windowNumber: sw.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: c)!); await wait(60) } }
                check("nothing is ringed at first", sw.keys.at == nil); await press(125); check("down goes to the library in use", sw.keys.at == .open && !sw.keys.choosing); let low = sw.frame
                let turn = Reel.start(sw.windowNumber, "\(mark)/turn", 1.3); await wait(550); await press(36); await wait(600); await turn.value; print("  \(low) → \(sw.frame)"); check("Return opens every library under it", sw.keys.choosing && sw.keys.at == .open && sw.frame.height > low.height && abs(sw.frame.midY - low.midY) <= 1); await press(125, 125, 125); check("down goes into the list", sw.keys.at == .library(cabin)); await wait(250); picture(sw, "\(mark)/keys.png")
                await press(126, 126, 126); check("up comes back out of it", sw.keys.at == .open); await press(125, 123); await wait(600); check("the left arrow closes the list", !sw.keys.choosing && sw.keys.at == .open && SettingsWindow.open === sw && sw.frame == low); let page = sw.contentLayoutRect.height; sw.fit(2000); await wait(500); check("a long list stays inside the window (\(sw.frame) in \(w.frame))", sw.frame.height > low.height && w.frame.contains(sw.frame)); sw.fit(page); await wait(500); check("and shrinks back to where it was", sw.frame == low); await press(48, 48, 48, 48, 48, 48, 48, 48); check("Tab reaches Sign out", sw.keys.at == .out); await press(48, shift: true); check("Shift-Tab goes back", sw.keys.at == .log); picture(sw, "\(mark)/keys-log.png"); await press(125)
                await press(36); check("Return asks first", sw.keys.asking && sw.keys.at == .cancel); await wait(300); picture(sw, "\(mark)/keys-out.png"); await press(36); check("twice doesn't sign out", !sw.keys.asking && m.stage == .ready); await press(36, 53); check("Escape stops asking", !sw.keys.asking && SettingsWindow.open === sw)
                m.go(to: .albums); await wait(400); open(3); await wait(700); m.play(); await wait(1500); m.showQueue(true); await wait(600)
                let small = await m.art.load(one, ArtStore.small), was = small?.dataProvider?.data, colours = m.colours(one)
                check("music plays, with a queue", m.player.playing && !m.queue.isEmpty && m.isOpen)
                m.change(to: cabin); check("the old library stays while it's fetched", m.heading == cabin && m.lists.library == first && m.player.playing); await wait(60); sw.keys.turn(true); await wait(500); picture(sw, "\(mark)/changing.png"); sw.keys.turn(false)
                check("then the other one opens", await until(15) { m.shelfmark == cabin && m.lists.library.albums.count == 212 }); print("  \(about())")
                check("the music stopped and the queue is empty", m.player.song == nil && !m.player.playing && m.line.isEmpty && !m.isOpen && !m.queueOpen && m.shown == nil && m.tab == .home)
                await until(12) { !m.isUpdating }
                await wait(600); await still("cabin-home"); m.go(to: .albums); await wait(900); await still("cabin-albums")
                let twin = m.lists.byID[one.id]!, new = await m.art.load(twin, ArtStore.small)
                check("album \(one.id) is another one here (\(one.title) / \(twin.title))", twin.title != one.title); check("with its own cover", new != nil && was != nil && new!.dataProvider!.data != was)
                check("and its own colours", m.colours(twin) != colours); check("Home has nothing of the last one", ((try? m.engine.now("home") as HomeList)?.again.allSatisfy { m.lists.byID[$0.album] != nil }) == true)
                await click(tabX(0), v.bounds.height - 45); check("clicks still work", m.tab == .home)
                let w2 = m.view!; m.go(to: .albums); await wait(500); let s2 = w2.pages.current.shelves[0]; m.go(s2, 0); await wait(700); m.play(); check("music from it plays", await until(5) { m.player.playing && m.player.seconds > 0.5 }); await still("cabin-room"); m.close(); await wait(500)
                await ask("dark=1"); m.list(); check("a server that's off says so", await until(10) { m.listing.servers.last?.reached == false && m.listing.servers.last?.libraries.count == 1 }); await wait(300); picture(sw, "\(mark)/off.png"); await ask("dark=0")
                let t = CACurrentMediaTime(); m.change(to: home); check("back again is quick", await until(8) { m.shelfmark == home }); print("  back in \(Int((CACurrentMediaTime() - t) * 1000)) ms, \(about())")
                check("with the same albums and colours", m.lists.library.albums.map(\.title) == first.albums.map(\.title) && m.colours(m.lists.byID[one.id]!) == colours)
                m.change(to: live); await wait(40); m.change(to: home); check("choosing the one in use again cancels", m.heading == nil); await wait(2000); check("and it stays", m.shelfmark == home)
                m.change(to: cabin); m.change(to: live); check("the last one chosen wins", await until(8) { m.shelfmark == live && m.heading == nil }); await wait(1500); check("and stays (\(about()))", m.shelfmark == live && m.lists.library.albums.count == 13)
                func shownInMenu(_ t: Tab) -> Bool { NSApp.mainMenu?.item(withTitle: "View")?.submenu?.items[t.rawValue].isHidden == false }
                let none = [Tab.artists, .playlists, .collections].filter { !m.filledTabs.contains($0) }; print("  empty here: \(none)")
                check("a list with nothing in it has no tab", m.lists.library.collections.isEmpty && !m.tabs.contains(.collections) && m.tabs == m.filledTabs); check("nor a row on Home", m.view!.pages.current.shelves.count == 2); check("nor a place in the View menu", !shownInMenu(.collections) && shownInMenu(.albums)); m.go(to: .collections); await wait(300); check("and can't be opened", m.tab == .home && !m.view!.pages.isDeep); await still("no-collections"); await wait(300); picture(sw, "\(mark)/no-collections-settings.png")
                m.change(to: home); check("it comes back with a library that has some", await until(8) { m.shelfmark == home && m.tabs == Tab.allCases } && shownInMenu(.collections)); await wait(800); m.go(to: .collections); await wait(500); check("and opens", m.tab == .collections); m.change(to: live); check("back to the other", await until(8) { m.shelfmark == live && m.heading == nil }); await wait(1200); check("on Home", m.tab == .home && !m.tabs.contains(.collections))
                m.change(to: Shelfmark(server: "gone", section: "1")); check("one that isn't there says so", await until(10) { m.refusal != nil && m.heading == nil }); check("and nothing changes", m.shelfmark == live && m.lists.library.albums.count == 13); await wait(300); picture(sw, "\(mark)/refused.png")
                let folder = URL(filePath: ProcessInfo.processInfo.environment["TINYTUNES_FOLDER"]!)
                func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
                print("  files \(files())"); m.start([Lists.record(m.lists.library.albums[0])]); await wait(800); SettingsWindow.open?.close(); m.signOut(); await wait(700)
                check("signing out stops the music and goes back to the start", m.stage == .signedOut && m.player.song == nil && m.lists.library.albums.isEmpty); check("and leaves nothing behind (\(files()))", !files().contains { ["library.json", "heard.json", "listing.json", "libraries", "artists", "palettes.json"].contains($0) })
                check("Settings can't be opened then", { SettingsWindow.show(m, quiet: true); return SettingsWindow.open == nil }()); await still("signedout"); NSApp.terminate(nil)
            }
            @_optimize(none) @MainActor func part1() async {
                let q = v.queue, al = m.lists.library.albums
                @MainActor func at(_ i: Int, cover: Bool = false) -> CGPoint { q.middle(m.queue[i].id, cover: cover)! }
                if m.similar { m.toggleSimilar() }
                for y in [16, 24, 30, 40, 46] as [CGFloat] { await click(mid(q.button).x, y); check("a click at \(Int(y)) opens it", m.queueOpen); m.showQueue(false); await wait(450) }
                await click(mid(q.button).x, 30); await still("empty"); await key(53); check("Escape closes it", !m.queueOpen)
                m.go(to: .albums); await wait(600)
                let s = v.pages.current.shelves[0], two = al.indices.filter { al[$0].tracks > 4 && al[$0].tracks < 16 }.prefix(3).map { $0 }
                m.enqueue(s, two[0]); await wait(200); await still("button-added"); await wait(700)
                let first = al[two[0]].tracks; check("adding a record adds its \(first) songs", m.queue.count == first && m.queue.allSatisfy { $0.album.title == al[two[0]].title })
                m.enqueue(s, two[1]); await wait(2200); await still("button"); check("a second one goes after it", m.queue.count == first + al[two[1]].tracks && m.queue.last?.album.title == al[two[1]].title)
                m.enqueue(s, two[2], next: true); await wait(700); let third = al[two[2]].tracks; check("Play Next puts one first", m.queue.first?.album.title == al[two[2]].title && m.queue[third].album.title == al[two[0]].title)
                await key(48, "\t"); let early = q.why; await wait(500); check("Tab opens it \(early) then \(q.why)", m.queueOpen && q.stray == 0); await still("open-pages")
                var one = names(); await pull(at(0), CGPoint(x: at(0).x, y: at(2).y + 10)); check("dragging the first song below the third \(q.why)", names().prefix(3) == [one[1], one[2], one[0]] && q.stray == 0)
                await key(126, "", .shift); await key(126, "", .shift); check("Shift-Up twice puts it back", names() == one && q.chosen == 0)
                await key(125); await key(51); check("Delete removes the second", names().count == one.count - 1 && names()[1] == one[2] && q.chosen == 1)
                one = names(); q.scrollTo(0); await wait(100)
                m.remove(Set(m.queue[3..<(third - 1)].map(\.id))); await wait(500); one = names()
                let run = 3, c = at(0, cover: true); check("a record's cover offers all its songs (\(right(c)))", right(c) == ["Play", "Play Next", "Remove \(run) Songs", "Add to Playlist"]); check("a song offers just itself", right(at(1)) == ["Play", "Play Next", "Remove", "Add to Playlist", "", "Like", "Start Radio"])
                await pull(c, CGPoint(x: c.x, y: c.y + 140)); check("dragging a cover moves its whole run into the next record \(q.why)", Array(names()[2..<(2 + run)]) == Array(one[0..<run]) && names()[0] == one[run] && q.stray == 0); await still("run-moved")
                m.move(Set(m.queue.filter { $0.album.title == al[two[2]].title }.map(\.id)), to: 0); await wait(500); check("and back", names() == one)
                await click(at(0, cover: true).x, at(0, cover: true).y); check("clicking a cover lights its songs", q.picked.count == run); await still("run-lit"); await key(51); check("Delete removes them all", names() == Array(one[run...]) && q.stray == 0)
                one = names(); await click(at(2).x, at(2).y); check("clicking a song plays it and skips the ones before", m.player.song?.track.title == one[2] && names() == Array(one[3...]) && m.queueOpen && !m.isOpen && m.played.isEmpty)
                await key(36, "\r"); check("Return plays the next", m.player.song?.track.title == one[3] && m.played.count == 1); m.skip(1); await wait(700); m.skip(1); await wait(900); check("songs before are kept", m.played.map(\.track.title) == [one[2], one[3], one[4]] && q.stray == 0); await still("playing")
                q.scrollTo(0); await wait(200); await still("played"); let back = q.middle(m.played[1].id)!
                await click(back.x, back.y); check("clicking a played one goes back, and the rest follow again", m.player.song?.track.title == one[3] && m.played.count == 1 && names() == Array(one[4...]) && q.stray == 0)
                m.skip(-1); await wait(700); check("Previous goes back too", m.player.song?.track.title == one[2] && names() == Array(one[3...]) && m.played.isEmpty)
                for _ in 0..<7 { m.skip(1); await wait(120) }; await wait(700); check("only the last five are kept (\(m.played.count))", m.played.count == 5 && q.stray == 0)
                q.scrollTo(q.end); await wait(100); await still("end"); check("scrolled to the end \(q.why)", q.stray == 0)
                await click(m.bar.frame.minX + 5 + m.bar.tab * (CGFloat(Tab.albums.rawValue) + 0.5), v.bounds.height - 45); check("the tab you are on closes the queue", !m.queueOpen && m.tab == .albums)
                m.openPlaying(); await wait(900); check("Room opens on it", m.showsPlaying); m.showQueue(true); await wait(900); await still("open-room")
                let before = m.queue.count; m.showQueue(false); await wait(700); m.enqueue(song: 1); await wait(900); check("one song can be added from Room", m.queue.count == before + 1 && m.queue.last?.track.title == m.tracks[1].title); m.enqueue(song: 0, next: true); await wait(900); check("or played next", m.queue.first?.track.title == m.tracks[0].title)
                let mine = names(); m.close(); await wait(800); m.start([Lists.record(al[two[2]])]); await wait(900); check("playing something else keeps what you added", names() == m.tracksAfter(al[two[2]]) + mine)
                m.showQueue(true); await wait(800); await key(36, "\r"); let other = al[two[0]]; m.start([Lists.record(other)]); await wait(900); check("but not the rest of the last record", names() == m.tracksAfter(other) + mine)
                m.jump(m.line.count - 1); await wait(900); check("the last song plays with nothing after it", m.queue.isEmpty && m.after.isEmpty && m.player.song?.track.title == mine.last); await still("last"); m.skip(1); await wait(700); check("then it stops", m.player.song == nil && q.stray == 0 && !m.played.isEmpty); await still("stopped")
                await key(49, " "); check("Space goes back to the last song", m.player.song?.track.title == mine.last)
                m.showQueue(false); await wait(700); m.go(to: .playlists); await wait(600); let t0 = CACurrentMediaTime(); m.enqueue(v.pages.current.shelves[0], 0); print("  adding a playlist of \(m.queue.count): \(Int((CACurrentMediaTime() - t0) * 1000)) ms"); await wait(800)
                m.showQueue(true); await wait(900); await still("playlist"); check("only what's near has layers (\(q.count) of \(m.queue.count))", q.count < 40)
                w.setContentSize(NSSize(width: 720, height: 560)); await wait(600); await still("small"); w.setContentSize(NSSize(width: 1500, height: 950)); await wait(600); await still("large")
                check("nothing out of place", q.stray == 0); rest("end"); return NSApp.terminate(nil)
            }
            if only == "queue" { return await part1() }
            @_optimize(none) @MainActor func part2() async {
                let q = v.queue, al = m.lists.library.albums, i = al.firstIndex { $0.tracks > 3 && $0.tracks < 8 && !$0.genres.isEmpty && $0.thumb != nil }!
                if !m.similar { m.toggleSimilar() }
                check("nothing follows before anything plays", m.after.isEmpty)
                m.go(to: .albums); await wait(600)
                m.start([Lists.record(al[i])]); await found()
                let one = m.after
                check("songs follow a playing album (\(one.count) by \(Set(one.map(\.album.artist)).count) artists)", one.count > 5 && Set(one.map(\.album.artist)).count > 3)
                check("they're by other people, never one artist twice in a row", one.allSatisfy { $0.album.artist != al[i].artist } && zip(one, one.dropFirst()).prefix(10).allSatisfy { $0.album.artist != $1.album.artist })
                check("it isn't counted as queued", m.queue.count == al[i].tracks - 1)
                m.showQueue(true); await wait(800); q.scrollTo(q.end); await wait(100); check("it shows in the queue \(q.why)", q.stray == 0); await still("alone"); q.scrollTo(q.similarTop); await wait(100)
                await click(q.refreshAt.x, q.refreshAt.y); await until(4) { m.after.first != one.first }; await wait(1300); let two = m.after
                if q.stray != 0 { print("   stray \(q.why)") }
                check("refresh finds others", !two.isEmpty && Set(two.map(\.track.id)).isDisjoint(with: one.map(\.track.id)) && m.queueOpen && q.stray == 0); await still("another")
                q.scrollTo(q.similarTop); await wait(100); await click(q.similarAt.x, q.similarAt.y); await until(2) { !m.similar }; await wait(700); check("the switch turns it off \(m.similar) \(m.after.count) \(q.why)", !m.similar && m.after.isEmpty && q.stray == 0); await still("off")
                check("what's playing is still in view", m.player.song.flatMap { q.middle($0.id) }.map { $0.y > 108 && $0.y < q.similarAt.y } ?? false); for (n, h) in [("off-small", 560), ("off-large", 950)] { w.setContentSize(NSSize(width: h == 560 ? 720 : 1500, height: h)); await wait(600); await still(n) }; w.setContentSize(NSSize(width: 1100, height: 740)); await wait(600)
                await click(q.similarAt.x, q.similarAt.y); await found(); await wait(400); check("and on again", m.similar && !m.after.isEmpty && q.stray == 0)
                let ids = Set(m.after.map(\.id)), was = m.after.map(\.id); m.remove([was[0]]); await wait(400); check("removing one leaves the rest", Array(m.after.map(\.id).prefix(was.count - 1)) == Array(was[1...])); m.remove(Set(m.after.map(\.id))); await wait(900); check("removing them all finds others", !m.after.isEmpty && ids.isDisjoint(with: m.after.map(\.id)))
                await key(53); await wait(500); check("closed, nothing is left over \(q.why)", q.count == 0 && q.stray == 0)
                let s = v.pages.current.shelves[0], j = s.entries.indices.first { s.entries[$0].covers[0].id != al[i].id && s.entries[$0].covers[0].artist != al[i].artist && s.entries[$0].covers[0].tracks > 3 && s.entries[$0].covers[0].tracks < 12 }!
                m.enqueue(s, j); await wait(900); let n = m.queue.count
                check("queueing something looks again, from that", m.after.first.map { $0.album.artist != s.entries[j].covers[0].artist } ?? false)
                m.showQueue(true); await wait(800); q.choose(m.line.count - 1); await wait(300); check("the arrows reach it", q.chosen == m.line.count - 1)
                await key(126, "", .shift); check("Shift-Up doesn't move it", m.queue.count == n && q.stray == 0)
                m.go(to: .albums); await wait(600); m.openPlaying(); await wait(900)
                m.jump(m.played.count + m.queue.count); await wait(900); await found(); check("the queue comes first", m.player.song?.album.id == s.entries[j].covers[0].id && m.queue.isEmpty)
                let next = m.after; m.skip(1); await wait(1200)
                check("then the first similar song plays", m.player.song == next.first && m.queue.isEmpty)
                check("the others still follow", Array(m.after.prefix(next.count - 1)) == Array(next[1...]))
                check("Room goes along", m.isOpen && m.face?.id == next.first?.album.id && m.shown == m.player.song?.record); await still("room")
                m.showQueue(true); await wait(800); let last = m.after[1]; q.choose(m.line.firstIndex(of: last)!); await wait(500); let p = q.middle(last.id)!; await click(p.x, p.y)
                check("a click plays a later one, and the rest follow", m.player.song == last && m.queue.isEmpty && !m.after.isEmpty && q.stray == 0); m.showQueue(false); await wait(600)
                var seen: [String] = [], stops = 0
                for _ in 0..<40 { m.skip(1); if let a = m.player.song?.album.id { seen.append(a) } else { stops += 1 } }
                check("skipping faster than the server answers never stops it", stops == 0)
                await wait(900); check("still in place after that \(q.why)", q.stray == 0 && m.face?.id == m.player.song?.album.id)
                m.close(); await wait(700); rest("similar"); return NSApp.terminate(nil)
            }
            if only == "similar" { return await part2() }
            @_optimize(none) @MainActor func part32() async {
                let q = v.queue, al = m.lists.library.albums, name = al.contains { $0.artist == "High Vis" } ? "High Vis" : al.filter { !$0.artist.hasPrefix("Various") }.max { a, b in (a.tracks, a.id) < (b.tracks, b.id) }!.artist
                func artists(_ l: [Queued]) -> [String] { l.map(\.album.artist) }
                func apart(_ l: [Queued]) -> Bool { let a = artists(l); return zip(a, a.dropFirst()).allSatisfy { $0 != $1 } }
                func unique(_ l: [Queued]) -> Bool { Set(l.map(\.track.id)).count == l.count }
                func full() async { await until(4) { m.after.count >= 12 } }
                m.go(to: .albums); await wait(600)
                m.openArtist(name); await wait(1400); await still("artist")
                let t0 = CACurrentMediaTime(); m.startRadio(name); let took = (CACurrentMediaTime() - t0) * 1000
                check("an artist's radio starts with them at once (\(String(format: "%.1f", took)) ms)", m.player.song?.album.artist == name && m.player.playing && took < 60)
                await full(); check("others follow (\(Set(artists(m.after)).count) artists)", m.after.count == 25 && Set(artists(m.after)).count > 5)
                check("never one artist twice in a row, or a song twice", apart(m.line) && unique(m.line))
                check("they come back every few songs", artists(m.after).filter { $0 == name }.count >= 3)
                check("nothing counts as queued", m.queue.isEmpty)
                m.showQueue(true); await wait(900); check("it's in the queue \(q.why)", q.stray == 0); await still("queue")
                let was = m.after, y = q.similarTop; q.scrollTo(y); await wait(100)
                await click(q.refreshAt.x, q.refreshAt.y); await until(3) { m.after != was }; await wait(1200)
                check("refresh picks others", m.after.count == 25 && Set(m.after.map(\.track.id)).isDisjoint(with: was.map(\.track.id)) && q.stray == 0 && m.queueOpen); await still("refreshed")
                q.scrollTo(q.similarTop); await wait(100); await click(q.similarAt.x, q.similarAt.y); await wait(700)
                check("the switch stops it", m.after.isEmpty && !m.goesOn && m.similar && m.radio != nil && q.stray == 0); await still("off")
                await click(q.similarAt.x, q.similarAt.y); await full(); await wait(500); check("and starts it again", m.after.count == 25 && m.goesOn && q.stray == 0)
                let third = m.after[3], rest = Array(m.after[4...]); m.jump(m.line.firstIndex(of: third)!); await wait(600)
                check("a later song plays, and the rest still follow", m.player.song == third && Array(m.after.prefix(rest.count)) == rest && m.queue.isEmpty && m.radio != nil && q.stray == 0)
                let mine = al.first { $0.artist != name && $0.tracks > 3 }!, song = m.songs(Lists.record(mine))[1]
                m.enqueue(song); await wait(500); check("a song you add comes before the radio's", m.queue.map(\.track.id) == [song.id] && !m.after.isEmpty && q.stray == 0); await still("added")
                m.skip(1); await wait(500); check("it plays", m.player.song?.track.id == song.id); m.skip(1); await wait(500); check("then the radio goes on", m.player.song == rest[0])
                m.player.seek(0); m.skip(-1); await wait(600); check("Previous goes back to what played, not into its album", m.player.song?.track.id == song.id && m.queue.first == rest[0])
                m.skip(1); await wait(400)
                m.showQueue(false); await wait(500)
                var seen = [m.player.song!.track.id], stops = 0
                for _ in 0..<60 { m.skip(1); if let t = m.player.song?.track.id { seen.append(t) } else { stops += 1 }; await wait(30) }
                await full(); check("sixty skips never stop it or repeat a song (\(stops), \(seen.count - Set(seen).count))", stops == 0 && Set(seen).count == seen.count && m.after.count >= 12)
                for _ in 0..<40 { m.skip(1); if m.player.song == nil { stops += 1 } }
                check("nor do forty at once", stops == 0); await wait(900)
                let t = m.songs(Lists.record(al.first { $0.artist == name }!))[0]
                m.startRadio(t); await full()
                check("a song's radio starts with it", m.player.song?.track.id == t.id && m.radio?.name == t.title && apart(m.line.suffix(26)) && unique(m.after))
                check("it wanders further from the artist", artists(m.after).filter { $0 == name }.count <= 3)
                await wait(1500); let at = m.player.song; m.startRadio(t); await full(); check("from the song that's on, the music doesn't start over", m.player.song == at && m.player.playing && m.after.count == 25)
                m.showQueue(true); await wait(900); check("in the queue \(q.why)", q.stray == 0); await still("song")
                let n = q.middle(m.after[1].id)!, r = right(n); check("a song in the queue offers it (\(r))", r.last == "Start Radio" && r.first == "Play")
                let on = q.middle(m.player.song!.id).map { right($0) } ?? []; check("so does the one playing (\(on))", on.contains("Start Radio") && !on.contains("Play"))
                m.showQueue(false); await wait(500); m.openPlaying(); await wait(1200); m.skip(1); await wait(1500)
                check("Room goes along", m.isOpen && m.face?.id == m.player.song?.album.id && m.shown == m.player.song?.record); await still("room"); m.close(); await wait(700)
                m.start([Lists.record(mine)]); await found(); await wait(500)
                check("playing an album ends the radio", m.radio == nil && m.queue.count == mine.tracks - 1 && Set(m.after.map(\.album.artist)).count > 3)
                m.showQueue(true); await wait(900); check("and something similar is back", q.stray == 0); await still("similar"); m.showQueue(false); await wait(500)
                let few = Dictionary(grouping: al, by: \.artist).filter { $0.value.reduce(0) { $0 + $1.tracks } == 1 }.keys.sorted().first
                if let few { m.startRadio(few); await full(); check("an artist with one song works (\(few))", m.player.song?.album.artist == few && m.after.count == 25) }
                m.startRadio("Nobody at all"); check("an artist who isn't there changes nothing", few == nil || m.radio?.artist == few)
                await wait(900); check("nothing left over \(q.why) \(q.count)", q.stray == 0); return NSApp.terminate(nil)
            }
            if only == "radio" { return await part32() }
            @_optimize(none) @MainActor func part3() async {
                m.sort = .artist
                m.go(to: .albums); await wait(700)
                let p = v.pages.tabs[.albums] as! GridPage, f = p.filter!, all = m.lists.library.albums, right = v.bounds.width * 0.95, y: CGFloat = 92
                @MainActor func good(_ n: String, _ ok: (Album) -> Bool) { let want = all.filter(ok).map(\.id), got = p.shelf.entries.map { $0.covers[0].id }; check("\(n): \(got.count)", want == got && f.left == want.count && p.shelf.stray == 0) }
                print("  genres \(f.genreList.map { "\($0.id) \($0.total)" }), decades \(f.decadeList.map { "\($0.id) \($0.total)" }), not played \(f.unplayedCount), lossless \(f.losslessCount)")
                let fx = right - 96 - 8 - 18
                await click(fx, y); check("the button opens the menu", f.isOpen(m)); await still("menu")
                await click(fx + 18 - 430 + 50, 140); check("clicking the first genre picks it (\(f.genres))", f.genres == [f.genreList[0].id]); f.clear(); await wait(500)
                f.toggle(genre: "Hip Hop"); await wait(700); good("Hip Hop") { $0.genres.contains("Hip Hop") }
                check("every count matches", f.decadeList.allSatisfy { d in d.count == all.filter { $0.genres.contains("Hip Hop") && Filter.decade($0) == d.decade }.count })
                f.toggle(decade: 1990); await wait(700); good("and the 90s") { $0.genres.contains("Hip Hop") && Filter.decade($0) == 1990 }
                f.toggleUnplayed(); f.toggleLossless(); await wait(700); good("not played, lossless") { $0.genres.contains("Hip Hop") && Filter.decade($0) == 1990 && $0.played == nil && $0.lossless }; await still("chosen-open")
                await key(53); check("Escape closes the menu and keeps the filters", m.menu == nil && f.isOn); await still("chosen")
                await click(fx, y); await click(200, v.bounds.height * 0.6); check("clicking elsewhere only closes it", m.menu == nil && !m.isOpen && f.isOn)
                m.sort = .year; await wait(700); check("sorting keeps the filters", f.isOn && p.shelf.entries.count == f.left && p.shelf.stray == 0); m.sort = .artist; await wait(700)
                let first = p.shelf.entries[0].title, second = p.shelf.entries[1].title; await click(middle(0).x, middle(0).y); check("a filtered cover opens", m.reading?.title == first); await key(124); check("right goes to the next filtered record", m.reading?.title == second); await key(53)
                await click(right - 96 - 8 - 36 - 400, 92); f.clear(); await wait(700); good("cleared") { _ in true }
                if let g = f.genreList.first(where: { g in f.decadeList.contains { d in !all.contains { $0.genres.contains(g.id) && Filter.decade($0) == d.decade } } }), let d = f.decadeList.first(where: { d in !all.contains { $0.genres.contains(g.id) && Filter.decade($0) == d.decade } }) {
                    f.toggle(genre: g.id); f.toggle(decade: d.decade); await wait(700); good("nothing matches (\(g.id), \(d.id))") { _ in false }; await still("nothing")
                    await click(v.bounds.width / 2, v.bounds.height / 2 + 24); await wait(400); good("Clear filters brings everything back") { _ in true }
                }
                m.go(to: .collections); await wait(600); let s = v.pages.current.shelves[0], i = s.entries.indices.max { a, b in s.entries[a].sub.count < s.entries[b].sub.count || (s.entries[a].sub.count == s.entries[b].sub.count && s.entries[a].sub < s.entries[b].sub) }!
                open(i); await wait(900); let d = v.pages.current as! GridPage, g = d.filter!; m.menu = .filter(g.id); await wait(600); await still("collection-menu"); let whole = d.shelf.entries.count; g.toggle(decade: g.decadeList[0].decade); await wait(700); let n = d.shelf.entries.count; check("a collection filters too (\(n) of \(whole))", n > 0 && n < whole); m.menu = nil; await wait(500); await still("collection")
                check("Albums keeps its own filters", !f.isOn); m.back(); await wait(800)
                w.setContentSize(NSSize(width: 720, height: 560)); m.go(to: .albums); await wait(600); m.menu = .filter(f.id); await wait(600); await still("small-menu"); f.toggle(genre: "Rock"); f.toggle(decade: 2020); f.toggleLossless(); m.menu = nil; await wait(800); await still("small"); f.clear(); await wait(500)
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "filter" { return await part3() }
            @MainActor func letters(_ t: String, _ gap: Int = 20) async {
                for c in t { NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: c == " " ? 49 : 0)!, atStart: false); await wait(gap) }
                await wait(250)
            }
            @_optimize(none) @MainActor func part4() async {
                m.go(to: .albums); await wait(700)
                await letters("asap"); check("typing opens search (\(m.query), \(m.hits.first?.title ?? "none"))", m.searching && m.query == "asap" && m.hits.first?.title == "A$AP Rocky" && m.hits.first?.kind == .artist); await still("asap")
                await key(125); check("down chooses the next (\(m.chosen))", m.chosen == 1); let h = m.hits[1]; await still("down")
                await key(36, "\r"); check("Return opens it (\(m.shown?.title ?? "none"))", m.isOpen && !m.searching && m.shown?.title == h.title && m.player.song == nil); await still("room")
                await key(53); let soon = (m.isOpen, m.shown?.title ?? "none"); await wait(600); check("Escape goes back from Room (after 700 ms open \(soon.0), shown \(soon.1))", !m.isOpen && m.shown == nil)
                await letters("asap"); await key(36, "\r"); check("Return on an artist opens their page", v.pages.isDeep && !m.searching); await still("artist"); await key(53)
                let song = m.lists.library.albums.first { $0.artist == "A$AP Rocky" && $0.tracks > 3 }!, tracks: [Track] = try! Engine.shared.now("tracks", ["albums": [song.id]])
                await letters(tracks[1].title.lowercased()); let i = m.hits.firstIndex { $0.kind == .song && $0.album == song.id }
                check("a song is found by its title (\(tracks[1].title), \(i ?? -1))", i != nil)
                if let i { for _ in 0..<i { await key(125) }; await key(36, "\r"); check("Return plays it from its place", m.isOpen && m.player.song?.index == 1 && m.player.song?.album.id == song.id && m.pick == 1); await still("song") }
                await letters("beyonce"); let inside = m.searching; await still("over-room"); await key(53); check("search works over Room and Escape returns to it", inside && m.isOpen && !m.searching)
                let other = m.lists.library.albums.first { $0.title.count > 6 && $0.artist != "A$AP Rocky" && $0.title.allSatisfy { $0.isLetter || $0 == " " } }!
                await letters(other.title); let r = m.hits.firstIndex { $0.kind == .record } ?? 0; let c = SearchPlace(size: v.bounds.size).cover(r)
                await click(c.midX + 80, c.midY); check("clicking a result over Room slides it in (\(m.shown?.title ?? "none"))", m.shown?.title == other.title && m.isOpen && m.player.song?.album.id == song.id); await key(53)
                let p = m.lists.library.playlists.first { $0.count > 3 }!; await letters(p.title.lowercased()); let at = m.hits.firstIndex { $0.kind == .playlist && $0.source == p.id } ?? -1; check("a playlist is found (\(p.title), \(at))", at >= 0)
                for _ in 0..<max(0, at) { await key(125) }; let n = m.queue.count; await key(36, "\r", .shift); check("Shift-Return adds its songs to the queue", m.queue.count == n + p.count && !m.isOpen && !m.searching)
                await letters(other.title); await key(36, "\r", .command); check("Command-Return plays without opening", !m.isOpen && m.player.song?.album.title == other.title)
                let co = m.lists.library.collections[0]; await letters(co.title); let ci = m.hits.firstIndex { $0.kind == .collection } ?? -1; for _ in 0..<max(0, ci) { await key(125) }; await key(36, "\r"); check("a collection opens (\(co.title), \(ci))", ci >= 0 && v.pages.isDeep); await key(53)
                m.showQueue(true); await wait(600); await letters("k"); check("typing leaves the queue", m.searching && !m.queueOpen); await key(51, "\u{7f}"); check("deleting the last letter closes search", !m.searching)
                await letters("zzzz qqq"); check("nothing matches", m.searching && m.hits.isEmpty && m.query == "zzzz qqq"); await still("none"); await key(36, "\r"); check("Return with nothing does nothing", m.searching); await click(20, v.bounds.height / 2); check("clicking beside it closes search", !m.searching && !m.isOpen)
                let playing = m.player.playing; await key(49, " "); check("Space alone still pauses", !m.searching && m.player.playing != playing)
                await key(123, "\u{F702}"); check("arrow keys don't type", !m.searching)
                await letters("a"); m.go(to: .home); await wait(500); check("changing tab closes search", !m.searching && m.tab == .home)
                w.setContentSize(NSSize(width: 720, height: 560)); await wait(500); await letters("the way that you make me feel tonight"); await still("small-long"); await key(53); await letters("a"); await still("small"); await key(53)
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "search" { return await part4() }
            @_optimize(none) @MainActor func part5() async {
                m.go(to: .albums); await wait(700)
                var took: [Double] = []
                for q in ["a", "as", "asa", "asap", "k", "ke", "ken", "love", "the", "e", "zz"] { for _ in 0..<5 { let t = CACurrentMediaTime(); let _: [Hit]? = try? Engine.shared.now("search", ["text": q, "limit": 6]); took.append((CACurrentMediaTime() - t) * 1000) } }
                took.sort(); print("  finding takes \(String(format: "%.2f", took[took.count / 2])) ms, worst \(String(format: "%.2f", took.last!))")
                @MainActor func press(_ c: String) { _ = m.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!) }
                await b.part("first letter") { for _ in 0..<8 { timed { press("k") }; await wait(400); m.endSearch(); await wait(300) } }; said("first letter")
                await b.part("typing") { for q in ["kendrick", "love the way", "asap rocky"] { for c in q { timed { press(String(c)) }; await wait(70) }; m.endSearch(); await wait(300) } }; said("letter")
                await b.part("open a result") { for q in ["blue", "love", "the"] { for c in q { press(String(c)) }; await wait(400); if let i = m.hits.firstIndex(where: { $0.kind == .record }) { timed { m.pick(i, []) } }; await wait(900); m.close(); await wait(700) } }; said("opening")
                return NSApp.terminate(nil)
            }
            if only == "stime" { return await part5() }
            @_optimize(none) @MainActor func part6() async {
                m.go(to: .albums); await wait(700); await letters("blue"); let i = m.hits.firstIndex { $0.kind == .record } ?? 0
                m.pick(i, []); for n in 1...4 { await ms(20); await still("fly-\(n)") }
                return NSApp.terminate(nil)
            }
            if only == "sslow" { return await part6() }
            @_optimize(none) @MainActor func part7() async {
                m.sort = .artist; m.go(to: .albums); await wait(700); let p = v.pages.tabs[.albums] as! GridPage, f = p.filter!
                await b.part("menu") { for _ in 0..<5 { timed { m.menu = .filter(f.id) }; await wait(600); m.menu = nil; await wait(600) } }; said("menu")
                await b.part("filter, menu closed") { for i in 0..<10 { timed { f.toggle(genre: f.genreList[i % 5].id) }; await wait(600) } }; said("filter"); f.clear(); await wait(600)
                m.menu = .filter(f.id); await wait(600)
                await b.part("filter, menu open") { for i in 0..<10 { timed { f.toggle(genre: f.genreList[i % 5].id) }; await wait(600) } }; said("filter"); f.clear()
                await b.part("sort") { for s in [Sort.year, .title, .added, .artist] { timed { m.sort = s }; await wait(700) } }; said("sort")
                return NSApp.terminate(nil)
            }
            if only == "ftime" { return await part7() }
            @_optimize(none) @MainActor func part8() async {
                m.sort = .artist; m.go(to: .albums); await wait(600); let f = (v.pages.tabs[.albums] as! GridPage).filter!
                m.menu = .filter(f.id); for i in 1...5 { await still("menu-\(i)") }; await ms(700); m.menu = nil; for i in 1...3 { await still("close-\(i)") }; await ms(500); m.sorting = true; for i in 1...3 { await still("sort-\(i)") }; await ms(500); m.menu = .filter(f.id); await ms(600); f.toggle(genre: "Emo"); await ms(80); await still("sift-1"); await ms(110); await still("sift-2"); await ms(700); m.menu = nil; await ms(80); await still("shut-1"); await ms(600); f.clear(); await ms(120); await still("back-1"); await ms(600); await still("back-2")
                return NSApp.terminate(nil)
            }
            if only == "fslow" { return await part8() }
            @_optimize(none) @MainActor func part9() async {
                m.go(to: .albums); await wait(600); let s = v.pages.current.shelves[0]
                for i in 0..<4 { m.enqueue(s, i) }; await ms(700); m.enqueue(s, 8); await ms(140); await still("drop-1"); await ms(180); await still("drop-2"); await ms(700)
                open(9); await ms(800); m.play(); await ms(800)
                m.showQueue(true); await ms(60); await still("open-1"); await ms(70); await still("open-2"); await ms(120); await still("open-3"); await ms(700); await still("open-4")
                m.jump(m.line.count - m.after.count - m.queue.count); await ms(110); await still("jump-1"); await ms(150); await still("jump-2"); await ms(800); await still("jump-3")
                m.showQueue(false); await ms(70); await still("close-1"); await ms(120); await still("close-2"); await ms(800); await still("closed")
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "qslow" { return await part9() }
            @_optimize(none) @MainActor func partAway() async {
                /// Two fingers going down a trackpad, one step at a time.
                func fingers(_ steps: [CGFloat], at p: CGPoint, lift: Bool = true) async {
                    let natural = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)!)!.isDirectionInvertedFromDevice
                    for (i, y) in ([2] + steps + (lift ? [0] : [])).enumerated() {
                        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(natural ? y : -y), wheel2: 0, wheel3: 0)!
                        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i == steps.count + 1 ? 4 : 2)
                        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                        let o = w.convertPoint(toScreen: NSPoint(x: p.x, y: v.bounds.height - p.y))
                        e.location = CGPoint(x: o.x, y: NSScreen.screens[0].frame.height - o.y)
                        m.scrolled(NSEvent(cgEvent: e)!, at: p); await wait(16)
                    }
                }
                m.go(to: .albums); await wait(500); open(2); await wait(700); m.play(2); await wait(900); m.close(); await wait(700)
                await until(4) { !m.after.isEmpty }; m.player.seek(20); await wait(700)
                let song = m.player.song!, next = names(), later = m.after.map(\.track.title), pill = mid(m.bar.pillFrame)
                await pull(pill, CGPoint(x: pill.x, y: pill.y + 20)); check("a small pull springs back", m.player.song?.id == song.id && m.sunk == 0 && !m.isOpen && m.bar.pill)
                await pull(pill, CGPoint(x: pill.x, y: pill.y - 60)); check("a pull up does nothing", m.player.playing && m.sunk == 0 && !m.isOpen)
                await pull(pill, CGPoint(x: pill.x, y: pill.y + 60)); check("pulled down, it stops and the bar goes", m.player.song == nil && !m.player.playing && m.queue.isEmpty && m.after.isEmpty && !m.bar.pill)
                check("it says so, with Undo", m.said?.text == "Stopped playing" && m.said?.button == "Undo"); await still("stopped")
                m.said?.act(); m.said = nil; await wait(900)
                check("Undo has the same song at \(Int(m.player.seconds)) s, playing", m.player.song?.id == song.id && m.player.playing && m.player.seconds >= 20 && m.player.seconds < 26)
                check("and the same queue", names() == next && m.after.map(\.track.title) == later && m.bar.pill); await still("back")
                m.toggle(); await wait(300); await fingers([12, 12, 14, 14, 14], at: pill); await wait(500); check("two fingers down stop it too", m.player.song == nil && !m.bar.pill)
                m.said?.act(); await wait(900); let at = m.player.seconds; await wait(500); check("paused before, it comes back paused", m.player.song?.id == song.id && !m.player.playing && m.player.seconds == at && !m.player.isHere)
                await fingers([8, 8, 8], at: pill, lift: false); check("the bar follows two fingers", abs(m.sunk - 26) < 4); await fingers([-4], at: pill); await wait(500); check("a small swipe springs back", m.player.song != nil && m.sunk == 0)
                await fingers([20, 20, 20], at: CGPoint(x: 200, y: 200)); check("a swipe on the page isn't one", m.player.song != nil)
                m.sink(); await wait(500); open(6); await wait(700); m.play(); await wait(900); check("other music starts as ever", m.player.playing && m.bar.small && m.sunk == 0)
                m.close(); await ms(700); m.pull(30); await still("sink-0"); m.sink(); for i in 1...3 { await still("sink-\(i)") }; await ms(500); await still("sink-4"); m.said?.act(); for i in 5...8 { await still("sink-\(i)") }; await ms(900); await still("sink-9"); m.openPlaying(); await ms(900)
                m.sink(); await wait(500); check("it works on the album's own page", m.player.song == nil && m.isOpen && m.sinking == nil); await still("page")
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "away" { return await partAway() }
            @_optimize(none) @MainActor func part10() async {
                let t = CACurrentMediaTime(); check("with the server off, it says so", await until(20) { m.trouble == "Can't reach your Plex server." }); print("  after \(Int((CACurrentMediaTime() - t) * 1000)) ms"); check("and keeps the records and the sign-in", m.stage == .ready && m.lists.library.albums.count > 900)
                check("no speakers, no button", !m.bar.speakers); await still("off"); rest("end"); return NSApp.terminate(nil)
            }
            if only == "off" { return await part10() }
            if ["rooms", "roomtrouble", "handover", "both", "handquit", "radioleave", "radioback", "roomchange", "leave", "back", "long"].contains(only) {
                let first = Int(ProcessInfo.processInfo.environment["TINYTUNES_SPEAKERS"]!.split(separator: ",")[0].split(separator: ":").last!)!, p = m.player, s = m.speakers
                func get(_ port: Int, _ path: String) async -> Data { (try? await URLSession.shared.data(for: URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!, cachePolicy: .reloadIgnoringLocalCacheData)))?.0 ?? Data() }
                struct Seen: Decodable { var queue: [String] = [], mode = "", place = 0, lead = false, state = "", at = 0.0, vol = 0, mute = 0, uri = "", next = false, log: [String] = [], heard: [Int] = [] }
                func seen(_ n: Int = 0) async -> Seen { (try? JSONDecoder().decode(Seen.self, from: await get(first + n, "log"))) ?? Seen() }
                func person(_ what: String, _ n: Int = 0) async { _ = await get(first + n, "do?" + what) }
                @MainActor func row(_ i: Int) -> CGPoint { let f = SpeakerList.frame(m); return CGPoint(x: f.minX + 200, y: f.minY + 78 + 60 * CGFloat(i)) }
                @MainActor func button() async { let b = m.bar.speaker; await click(b.midX, b.midY) }
                @MainActor func until(_ t: Double = 4, _ f: () async -> Bool) async -> Bool { let end = CACurrentMediaTime() + t; while CACurrentMediaTime() < end { if await f() { return true }; await wait(60) }; return await f() }
                // The pretend server says every song whose number ends in 0 is above 48 kHz.
                let two = m.lists.library.albums.filter { $0.tracks >= 8 && $0.tracks < 30 && m.songs(Lists.record($0)).allSatisfy { !$0.id.hasSuffix("0") && $0.ms > 130_000 } }, rec = Lists.record(two[0]), other = Lists.record(two[1])
                check("two rooms found", await until { s.rooms.count == 2 }); check("the bar has a button", m.bar.speakers); await still("button")
                func level(_ n: Int = 0) async -> Bool { let x = await seen(n); return x.place > 0 && x.queue.count >= x.place && x.queue[(x.place - 1)...].map(\.self) == ([p.song!] + p.ahead()).map { "\($0.id)" } }
                if only == "leave" {
                    let pair = m.lists.library.albums.filter { $0.tracks >= 8 && $0.tracks < 14 }
                    await person("own=3"); m.start([rec]); await wait(900); s.move(to: s.rooms[0].id); check("it moves", await until(8) { !p.waiting }); check("Era gets the whole list", await until(8) { await level() })
                    var x = await seen(); check("after the 3 songs that were in its queue (\(x.queue.count), \(x.mode))", x.queue.prefix(3) == ["own", "own", "own"] && x.place == 4 && x.mode == "NORMAL")
                    m.enqueue(song: 5, next: true); check("adding a song changes it there", await until { await level() }); m.move([m.queue[4].id], to: 1); check("moving one", await until { await level() }); m.remove([m.queue[2].id, m.queue[3].id]); check("taking two out", await until { await level() })
                    let logs = await seen().log.count; m.skip(1); _ = await until { !p.waiting }; check("skipping", await until { await level() }); m.skip(-1); _ = await until { !p.waiting }; check("going back", await until { await level() }); x = await seen(); print("  \(x.log.dropFirst(logs))")
                    m.start([Lists.record(pair[2]), Lists.record(pair[3])]); check("another album", await until(8) { !p.waiting && p.playing }); check("and its list", await until(8) { await level() }); await wait(600)
                    await person("goto=\(await seen().place + 2)"); let to = p.ahead()[1].id; check("choosing a song in the Sonos app shows here", await until(5) { p.song?.id == to }); check("with the list still right", await until { await level() })
                    await person("goto=\(await seen().place - 1)"); check("and going back there", await until(5) { p.song?.id != to && p.playing }); await wait(400); check("with the list right", await until { await level() })
                    s.press(.join, s.rooms[1].id); await wait(1500); print("SONG \(p.song!.id) NEXT \(p.ahead().prefix(4).map { "\($0.id)" }.joined(separator: " "))"); rest("end"); return NSApp.terminate(nil)
                }
                if only == "back" {
                    let want = Int(ProcessInfo.processInfo.environment["TINYTUNES_AFTER"]!)!, count = Int(ProcessInfo.processInfo.environment["TINYTUNES_COUNT"]!)!
                    func plays() async -> Int { ((try? JSONSerialization.jsonObject(with: (try? await URLSession.shared.data(from: URL(string: ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]! + "/plays")!))?.0 ?? Data())) as? [String: [String: Any]])?["MediaContainer"]?["plays"].flatMap { ($0 as? [Any])?.count } ?? -1 }
                    if want == 0 { await wait(4000); print("PLAYS \(await plays()) \(count)"); let x = await seen(); check("nothing to pick up, and nothing of ours left (\(x.queue))", p.song == nil && p.room == nil && x.queue == ["own", "own", "own"]); rest("end"); return NSApp.terminate(nil) }
                    check("it finds the room and the song", await until(6) { p.room?.name == "Era" && p.song?.id == want }); check("at the same second (\(Int(p.seconds)), \(Int(await seen().at)))", abs(p.seconds - (await seen().at)) < 2 && p.playing); check("with the other room", await until { s.playing.count == 2 })
                    check("and the list", await until { await level() }); await still("back"); m.showQueue(true); await wait(900); await still("queue"); m.showQueue(false); await wait(400); print("PLAYS \(await plays()) \(count)")
                    m.enqueue(song: 5, next: true); check("the list can change", await until { await level() }); m.skip(1); check("and skip", await until { !p.waiting && p.playing }); check("it's level", await until { await level() })
                    if ProcessInfo.processInfo.environment["TINYTUNES_SLEEP"] != nil {
                        let id = p.song!.id, next = p.ahead()[1].id; print("SLEEP"); check("after sleeping it follows on", await until(40) { p.song?.id == next && next != id }); check("still in the room", p.room?.name == "Era" && p.playing && s.message == nil); check("level", await until { await level() })
                        await person("down=1"); print("SLEEP2"); await wait(2000); _ = await until(40) { p.seconds > 25 }; await wait(6000); check("a network that's slow to wake doesn't lose the room", p.room?.name == "Era" && p.playing); await person("down=0"); await wait(3000); check("or stop it", await seen().state == "PLAYING" && p.playing)
                    }
                    if ProcessInfo.processInfo.environment["TINYTUNES_PAUSE"] != nil { m.toggle(); await wait(800); print("quitting while paused"); rest("end"); return NSApp.terminate(nil) }
                    s.move(to: Speakers.here); check("back on this Mac the room has only its own songs", await until(6) { let x = await seen(); return x.queue == ["own", "own", "own"] && x.state == "STOPPED" && x.mode == "SHUFFLE" }); rest("end"); return NSApp.terminate(nil)
                }
                if only == "radioleave" {
                    m.startRadio("High Vis"); await wait(1200); s.move(to: s.rooms[0].id); check("a radio moves to a speaker", await until(8) { !p.waiting && p.playing }); check("with its songs", await until(8) { await level() })
                    let to = p.ahead()[2].id; await person("goto=\(await seen().place + 3)"); check("choosing a later one in the Sonos app keeps it on", await until(5) { p.song?.id == to && m.radio?.name == "High Vis" && m.queue.isEmpty }); check("and level", await until { await level() })
                    for _ in 0..<14 { m.skip(1); _ = await until { !p.waiting } }; check("more songs arrive there too (\(m.after.count))", await until(8) { let l = await level(); return m.after.count >= 12 && l }); await wait(500)
                    print("SONG \(p.song!.id)"); return NSApp.terminate(nil)
                }
                if only == "radioback" {
                    check("opened again, the radio is still on", await until(8) { p.room?.name == "Era" && m.radio?.name == "High Vis" && m.goesOn && m.after.count >= 12 }); check("and level", await until { await level() })
                    for _ in 0..<8 { m.skip(1); _ = await until { !p.waiting } }; check("and carries on", await until(8) { let l = await level(); return m.after.count >= 12 && l && Set(m.line.map(\.track.id)).count == m.line.count })
                    s.move(to: Speakers.here); check("back on this Mac it's still the radio", await until(6) { p.room == nil && p.playing && m.radio != nil }); return NSApp.terminate(nil)
                }
                if only == "long" {
                    let many = m.lists.library.albums.filter { $0.tracks >= 10 }.prefix(24).map { Lists.record($0) }; m.start(Array(many)); await wait(700); s.move(to: s.rooms[0].id); check("it moves", await until(8) { !p.waiting }); let t = CACurrentMediaTime()
                    await wait(300); let u = CACurrentMediaTime(); m.toggle(); check("pausing doesn't wait for the list", await until(3) { await seen().state == "PAUSED_PLAYBACK" }); print("  paused in \(Int((CACurrentMediaTime() - u) * 1000)) ms, \(await seen().queue.count) sent"); m.toggle()
                    check("200 of \(m.queue.count) songs", await until(20) { await level() && p.ahead().count == 200 }); print("  in \(String(format: "%.1f", CACurrentMediaTime() - t)) s"); m.skip(1); check("and one more after a skip", await until(8) { await level() })
                    await person("nofetch=1"); m.start([rec]); check("songs it can't load say so", await until(8) { s.message != nil && !p.playing }); print("  \(s.message ?? "")"); await person("nofetch=0"); m.toggle(); check("and Play tries again", await until(6) { let x = await seen(); return x.state == "PLAYING" && p.playing && !p.waiting }); rest("end"); return NSApp.terminate(nil)
                }
                if only == "handquit" {
                    let era = s.rooms[0].id, den = s.rooms[1].id; m.start([rec]); await wait(1200); s.move(to: era); _ = await until { !p.waiting }; s.press(.join, den); await wait(1500)
                    s.press(.part, era); await wait(Int(ProcessInfo.processInfo.environment["TINYTUNES_AFTER"] ?? "5")!); return NSApp.terminate(nil)
                }
                if only == "roomchange" {
                    let era = s.rooms[0].id, cabin = Shelfmark(server: "cabin", section: "5")
                    m.start([rec]); await wait(1200); s.move(to: era); check("the room plays", await until(8) { let x = await seen(); return x.state == "PLAYING" && !p.waiting })
                    m.change(to: cabin); check("changing library stops the room", await until(12) { let x = await seen(); return x.state != "PLAYING" && m.shelfmark == cabin && p.song == nil }); await wait(1500)
                    m.start([Lists.record(m.lists.library.albums[2])]); check("the next one plays on it", await until(8) { let x = await seen(); return x.state == "PLAYING" && !p.waiting }); let port = await seen().uri; check("from the other server", port.contains("32471"))
                    m.signOut(); check("signing out stops it too", await until(8) { let x = await seen(); return x.state != "PLAYING" && m.stage == .signedOut }); await wait(800); return NSApp.terminate(nil)
                }
                if only == "both" {
                    @MainActor func sign(_ i: Int) -> CGPoint { let f = SpeakerList.frame(m); return CGPoint(x: f.maxX - 38, y: row(i).y) }
                    func loud(_ n: Int) async -> Bool { let x = await seen(n); return x.state == "PLAYING" && x.mute == 0 }
                    func both() async -> Bool { let a = await loud(0), b = await loud(1); return a && b }
                    let era = s.rooms[0].id, den = s.rooms[1].id
                    m.start([rec]); await wait(1200); await button(); check("on this Mac there's no plus", s.extra(era) == nil && s.extra(den) == nil)
                    await click(row(1).x, row(1).y); _ = await until { !p.waiting }; await wait(500); check("on Era the other has a plus", s.extra(era) == nil && s.extra(den) == .join); await still("plus")
                    let logs = await seen().log.count; await click(sign(2).x, sign(2).y); check("a click on it plays in both", await until { await both() } && s.playing == [era, den]); await wait(500); await still("both")
                    let quietly = await seen().log.count; check("without touching Era", quietly == logs); check("both have a minus", s.extra(era) == .part && s.extra(den) == .part)
                    await pull(row(2), CGPoint(x: row(2).x + 62, y: row(2).y)); await wait(400); let ev = await seen().vol, dv = await seen(1).vol; check("each has its own volume (\(ev), \(dv))", ev == 20 && (36...44).contains(dv))
                    m.skip(1); let want = p.song!.track.id; check("skipping keeps both", await until(8) { let x = await seen(); return x.uri.contains("/\(want)") && !p.waiting } ); check("and they play", await until { await both() }); p.seek(70); await wait(900); m.toggle(); check("pause stops both", await until { let a = await loud(0), b = await loud(1); return !a && !b }); m.toggle(); check("play plays both", await until { await both() })
                    await wait(2000); check("still both after looking again", s.playing == [era, den]); await click(sign(2).x, sign(2).y); check("minus takes it out", await until { let b = await loud(1); return !b } && s.playing == [era]); let a1 = await loud(0); check("and Era carries on", a1)
                    @MainActor func out(_ a: Int, _ what: String, native: Bool) async {
                        let from = s.rooms[a].id, to = s.rooms[1 - a].id; s.press(.join, to); _ = await until { await both() }; await wait(1300)
                        let logs = await seen(1 - a).log.count, before = await seen(a).at, t = CACurrentMediaTime(); var gap = 0.0, last = t; s.press(.part, from); let quick = p.room?.id == to && s.playing == [to]
                        while CACurrentMediaTime() - t < 8 { let x = await loud(a), y = await loud(1 - a), n = CACurrentMediaTime(); if !x && !y { gap += n - last }; last = n; if y && !x && !p.waiting { break }; await wait(15) }
                        let took = CACurrentMediaTime() - t; await wait(500); let y = await seen(1 - a), off = y.at - before - (CACurrentMediaTime() - t), x = await seen(a), l = Array(y.log.dropFirst(logs)), sent = l.contains("SetAVTransportURI")
                        print("  \(what): \(String(format: "%.2f s, silence %.2f, skipped %.2f", took, gap, off)), \(l)")
                        check("\(what): the other carries on", gap < 0.15 && abs(off) < (native ? 0.1 : 1.3) && sent != native && y.next && !y.lead && y.state == "PLAYING" && y.mute == 0 && x.uri.isEmpty && x.state != "PLAYING" && p.room?.id == to && s.playing == [to] && p.playing && s.message == nil && (quick || !native))
                    }
                    await out(0, "taking the first room out", native: true); await person("nohand=1", 1); await out(1, "a speaker that can't pass it on", native: false); await person("nohand=0", 1); await out(0, "and once more", native: true)
                    s.press(.join, era); _ = await until { await both() }; await wait(500); await person("takeout"); check("taken out in the Sonos app, it shows here", await until(5) { s.playing == [den] }); let d2 = await loud(1); check("and the other carries on", d2 && p.playing)
                    await person("joinother"); check("joined there, it shows too", await until(5) { s.playing.count == 2 }); await person("takeout"); _ = await until(5) { s.playing.count == 1 }
                    for (i, how) in ["takeout", "takeout=clean", "takeout=late", "takeout=late"].enumerated() {
                        let a = i % 2 == 0 ? 1 : 0, to = a == 1 ? era : den
                        s.press(.join, to); _ = await until { await both() }; await wait(700); await person(how, a); check("\(how), the first one: the other takes over", await until(6) { p.room?.id == to && s.playing == [to] }); await wait(1300)
                        let y = await seen(1 - a), x = await seen(a); check("and Monorail follows it (\(Int(y.at)), \(Int(p.seconds)))", p.playing && y.state == "PLAYING" && abs(y.at - p.seconds) < 2 && s.message == nil); check("and the address comes off the first", x.uri.isEmpty && x.state != "PLAYING")
                    }
                    if let hi = m.lists.library.albums.first(where: { a in let l = m.songs(Lists.record(a)); return a.tracks > 3 && l.count > 1 && l[0].id.hasSuffix("0") && l[0].ms > 130_000 }) {
                        for (how, a) in [("in the Sonos app", 0), ("here", 1)] {
                            let from = s.rooms[a].id, to = s.rooms[1 - a].id
                            if p.room?.id != from { s.move(to: from); _ = await until(8) { !p.waiting } }
                            m.start([Lists.record(hi)]); _ = await until { !p.waiting }; s.press(.join, to); _ = await until { await both() }; await wait(1500)
                            let id = p.song!.track.id, was = p.seconds, t = CACurrentMediaTime(); if a == 0 { await person("takeout", a) } else { s.press(.part, from) }
                            check("a converted song, first room out \(how): the other takes over", await until(8) { p.room?.id == to && s.playing == [to] && !p.waiting }); await wait(1500)
                            let y = await seen(1 - a), off = p.seconds - was - (CACurrentMediaTime() - t); check("with the same song (\(String(format: "%.1f", off)) s off)", p.song!.track.id == id && y.uri.contains("%2F\(id)&") && y.state == "PLAYING" && y.mute == 0 && p.playing && abs(off) < 2.5 && s.message == nil)
                        }
                        m.start([rec]); _ = await until { !p.waiting }; await wait(300)
                    } else { check("a converted song to try", false) }
                    s.press(.join, era); _ = await until { await both() }; s.press(.part, den); _ = await until(6) { p.room?.id == era && !p.waiting }; await wait(400)
                    await person("down=1", 1); s.press(.join, den); check("one that can't be reached says so", await until(8) { s.message != nil } && s.playing == [era] && p.playing); print("  \(s.message ?? "")"); await still("unreachable"); await person("down=0", 1); s.show(false); await wait(500); await button(); await wait(300)
                    await key(125); await key(125); await key(125); await key(24, "+"); check("keys: down to a room, then plus", await until { await both() } && !m.searching); await key(27, "-"); check("and minus", await until { s.playing.count == 1 }); s.press(.join, den); _ = await until { await both() }; await key(53); await wait(400); await still("button-both")
                    s.move(to: Speakers.here); await wait(1200); let x = await seen(), y = await seen(1); check("back to this Mac empties both", p.isHere && x.uri.isEmpty && y.uri.isEmpty && !y.lead && x.state == "STOPPED" && y.state == "STOPPED")
                    s.move(to: era); _ = await until { !p.waiting }; s.press(.join, den); _ = await until { await both() }; rest("end"); return NSApp.terminate(nil)
                }
                if only == "handover" {
                    @MainActor func move(_ to: String, _ what: String, _ from: Int?, _ into: Int?) async {
                        let was = p.seconds, t = CACurrentMediaTime(); s.move(to: to); var quiet = 0.0, both = 0.0, last = CACurrentMediaTime(), ticked = false
                        while CACurrentMediaTime() - t < 14 {
                            let a = from == nil ? p.isHere : await loud(from!), z = into == nil ? p.isHere : await loud(into!), n = CACurrentMediaTime()
                            if !a && !z { quiet += n - last }; if a && z { both += n - last }; last = n
                            if p.waiting, p.seconds > was + 1 { ticked = true }
                            if !p.waiting, z, !a { break }; await wait(15)
                        }
                        let took = CACurrentMediaTime() - t, x = into == nil ? p.seconds : await seen(into!).at, due = was + took
                        print("  \(what): \(String(format: "%.1f s, silence %.2f, both %.2f, out of step %.1f", took, quiet, both, x - due))")
                        check("\(what): no silence, in step", quiet < 0.15 && both < 0.25 && abs(x - due) < 1.3 && (took < 1.5 || ticked) && s.message == nil)
                    }
                    func loud(_ n: Int) async -> Bool { let x = await seen(n); return x.state == "PLAYING" && x.mute == 0 }
                    await person("slow=2.2"); await person("slow=2.2", 1); m.start([rec]); await wait(1300); p.seek(20); await wait(700); let era = s.rooms[0].id, den = s.rooms[1].id
                    await move(era, "Mac to Era, slow to load", nil, 0); await wait(1500); await move(den, "Era to Living Room", 0, 1); check("Era is empty after", await until { await seen().uri.isEmpty })
                    await wait(1200); s.move(to: Speakers.here); await wait(1200); check("back on this Mac", p.isHere && p.playing); await person("noseek=1"); await move(era, "a speaker that only jumps while playing", nil, 0); await person("noseek=0")
                    s.move(to: Speakers.here); await wait(1000); await person("slow=.1"); await move(era, "a quick speaker", nil, 0); s.move(to: Speakers.here); await wait(1000); await person("slow=2.2")
                    s.move(to: era); await wait(1000); await still("moving"); check("still here while it gets ready", p.isHere && p.waiting); s.move(to: Speakers.here); check("changing your mind keeps it here", p.isHere && p.room == nil && !p.waiting); var ever = false; for _ in 0..<40 { if await loud(0) { ever = true }; await wait(50) }; let e1 = await seen(); check("and Era is never heard (\(e1.state), mute \(e1.mute))", !ever && e1.uri.isEmpty && e1.mute == 0 && p.isHere)
                    s.move(to: era); await wait(700); m.toggle(); check("pausing on the way stops the sound at once", !p.isHere && !p.playing); await wait(3200); let e2 = await seen(); check("and Era ends up paused (\(e2.state))", e2.state == "PAUSED_PLAYBACK" && e2.mute == 0); m.toggle(); check("Play plays it there", await until { await loud(0) }); s.move(to: Speakers.here); await wait(900)
                    s.move(to: era); await wait(500); m.skip(1); let want = p.song!.track.id; check("skipping on the way plays the new song there", await until(8) { let x = await seen(); return x.state == "PLAYING" && x.uri.contains("/\(want)") && !p.waiting }); check("and only there", !p.isHere)
                    m.toggle(); await wait(500); s.move(to: den); await wait(700); let d = await seen(1); check("moving while paused stays silent (\(d.state))", d.state == "STOPPED" && !p.isHere && !p.playing); m.toggle(); check("then Play plays it there", await until(8) { await loud(1) }); s.move(to: Speakers.here); await wait(1000)
                    await person("down=1"); s.move(to: era); check("a room that can't be reached leaves it playing here", await until(12) { p.room == nil && s.message != nil } && p.isHere && p.playing); print("  \(s.message ?? "")"); await person("down=0")
                    rest("end"); return NSApp.terminate(nil)
                }
                if only == "rooms" {
                    await button(); check("a click opens the list", s.open); await still("open")
                    await click(row(0).x, row(0).y); check("clicking the one in use changes nothing", s.open && s.volumes[Speakers.here] == 1 && p.room == nil)
                    await click(200, 300); check("a click outside only closes it", !s.open && !m.isOpen); await button(); await key(53); check("Escape closes it", !s.open)
                    m.start([rec]); await wait(1500); check("it plays on this Mac", p.playing && p.seconds > 0.4); p.seek(65); await wait(400); let sent = p.seconds
                    await button(); await click(row(1).x, row(1).y); check("clicking Era moves it there", await until { !p.waiting && p.room?.name == "Era" }); await still("era")
                    var e = await seen(); check("Era plays from the same second (\(Int(sent)) then \(e.heard))", e.state == "PLAYING" && (e.heard.first ?? 0) >= Int(sent) - 1 && (e.heard.first ?? 99) <= Int(sent) + 3 && e.mute == 0)
                    check("with the temporary key", e.uri.contains("KEY")); check("Era keeps its own volume", e.vol == 20 && abs((s.volumes[p.room!.id] ?? 0) - 0.2) < 0.01)
                    await pull(row(1), CGPoint(x: row(1).x + 62, y: row(1).y)); await wait(500); e = await seen(); check("dragging the row turns it up (\(e.vol))", (36...44).contains(e.vol) && p.room?.name == "Era")
                    await click(row(1).x + 90, row(1).y); await wait(300); let v2 = await seen().vol; check("a click doesn't", v2 == e.vol)
                    await person("vol=33"); check("turning the speaker itself shows here", await until { abs((s.volumes[p.room!.id] ?? 0) - 0.33) < 0.01 })
                    await key(123); await wait(300); let v3 = await seen().vol; check("so do the arrow keys (\(v3))", v3 == 29)
                    await key(49, " "); var q = await seen(); check("Space pauses the room", q.state == "PAUSED_PLAYBACK" && !p.playing); await key(49, " "); check("and plays it", await until { await seen().state == "PLAYING" } && p.playing)
                    await key(53); await wait(300); m.openPlaying(); await wait(900); await still("room"); await button(); await wait(300); await still("room-open"); await key(53)
                    for k in [80.0, 95, 110, 120] { p.seek(k); await wait(30) }; await wait(900); q = await seen(); check("dragging the time sends where it ends (\(Int(q.at)), \(q.log.suffix(4)))", abs(q.at - 121) < 3 && q.log.suffix(2) != ["Seek", "Seek"])
                    check("Era has the next song already", await until { await seen().next }); let n = m.queue.first?.track.title, len = Double(p.song!.track.ms) / 1000
                    await person("len=\(len)"); p.seek(0); await wait(500); m.enqueue(song: 5, next: true); await wait(700); let n2 = m.queue.first?.track.title; check("adding a song changes what's next", n != n2); p.seek(len - 3); await wait(900)
                    await person("jump=\(len - 2)"); check("the next song follows by itself", await until(6) { p.song?.track.title == n2 }); await wait(1300); q = await seen(); check("without being sent again (\(q.log.suffix(3)), \(q.state), \(p.playing), \(p.seconds))", q.log.contains("went on") && q.state == "PLAYING" && p.playing && p.seconds < 8)
                    await b.part("skipping in a room") { for _ in 0..<5 { m.skip(1); await wait(220) } }; let want = p.song?.track.id ?? "?"; check("quick skips end on the right song", await until { let x = await seen(); return x.state == "PLAYING" && x.uri.contains("/\(want)") || x.uri.contains("%2F\(want)&") })
                    await wait(1200); m.showQueue(true); await wait(900); await still("queue"); m.showQueue(false); await wait(600); let at = p.seconds
                    s.move(to: s.rooms[1].id); check("it moves to the other room", await until { !p.waiting }); _ = await until(2) { await seen().uri.isEmpty }; let a = await seen(), l = await seen(1); check("at the same second (\(Int(at)) then \(l.heard)), and Era is empty", l.state == "PLAYING" && abs(Double(l.heard.first ?? 99) - at) < 4 && a.state == "STOPPED" && a.uri.isEmpty)
                    let back = p.seconds; s.move(to: Speakers.here); await wait(1500); let g = await seen(1); check("and back to this Mac (\(Int(back)) then \(Int(p.seconds)))", p.playing && p.room == nil && abs(p.seconds - back - 1.5) < 2.5 && g.state == "STOPPED" && g.uri.isEmpty)
                    m.close(); await wait(600); await b.part("the list opening and closing") { for _ in 0..<6 { timed { s.show(true) }; await wait(650); s.show(false); await wait(600) } }; said("the list")
                    await button(); await key(0, "a"); check("typing closes the list and searches", !s.open && m.searching); m.endSearch(); await wait(400)
                    w.setContentSize(NSSize(width: 720, height: 560)); await wait(600); await still("small"); s.show(true); await wait(600); await still("small-open"); check("the bar fits the smallest window", m.bar.frame.minX >= 16 && SpeakerList.frame(m).maxX <= 708); s.show(false); await wait(400)
                    s.move(to: s.rooms[0].id); _ = await until { !p.waiting }; await wait(300); print("quitting while Era plays"); rest("end"); return NSApp.terminate(nil)
                }
                await person("noseek=1"); m.start([rec]); await wait(1200); p.seek(65); await wait(300); s.move(to: s.rooms[0].id); check("it arrives", await until(6) { !p.waiting })
                var e = await seen(); check("a speaker that can't jump first is silent until it's there (\(e.heard), mute \(e.mute))", (e.heard.first ?? 65) >= 64 && e.mute == 0 && abs(e.at - 66) < 4); await person("noseek=0")
                await person("pause"); check("paused from the Sonos app", await until { !p.playing }); await key(49, " "); check("and played from here", await until { await seen().state == "PLAYING" }); await wait(1200)
                await person("stop"); check("stopped from the Sonos app", await until { !p.playing }); let at = p.seconds; m.toggle(); check("Play sends it again", await until { !p.waiting && p.playing }); e = await seen(); check("from the same second (\(Int(at)), \(Int(e.at)))", abs(e.at - at) < 4)
                let hi = m.lists.library.albums.first { a in a.tracks > 3 && m.songs(Lists.record(a)).prefix(1).contains { $0.id.hasSuffix("0") } }
                if let hi { m.start([Lists.record(hi)]); _ = await until { !p.waiting }; await wait(500); e = await seen(); check("a song above 48 kHz is converted by the server", e.uri.contains("start.mp3") && e.state == "PLAYING")
                    p.seek(50); await wait(900); e = await seen(); check("and jumping sends it from there (\(Int(p.seconds)))", e.uri.contains("offset=50") && abs(p.seconds - 51) < 3 && e.state == "PLAYING"); await wait(1500); check("the time stays right (\(Int(p.seconds)))", abs(p.seconds - 52.5) < 3)
                    p.toggle(); await wait(500); p.seek(70); await wait(600); let still = await seen().state; check("jumping while paused stays paused", still == "PAUSED_PLAYBACK" && !p.playing); p.toggle(); await wait(900); e = await seen(); check("and Play starts there", e.uri.contains("offset=70") && e.state == "PLAYING") }
                m.start([other]); _ = await until { !p.waiting }; await wait(700); await person("other=1"); check("something else on Era hands it back, paused", await until(5) { p.room == nil && !p.playing && p.song != nil }); await wait(600); await still("taken"); e = await seen(); check("and leaves Era alone (\(s.message ?? ""))", e.uri.contains("radio") && e.state == "PLAYING" && s.open)
                s.show(false); await person("reset=1"); m.toggle(); await wait(700); check("this Mac plays on", p.playing && p.room == nil)
                s.move(to: s.rooms[0].id); _ = await until { !p.waiting }; await wait(500); let t0 = CACurrentMediaTime(); await person("down=1"); check("a speaker that disappears is given up on", await until(25) { p.room == nil }); print("  after \(String(format: "%.1f", CACurrentMediaTime() - t0)) s: \(s.message ?? "")"); check("paused, not playing here", !p.playing); await still("gone"); await person("down=0"); check("and it's stopped once it answers again", await until(6) { let x = await seen(); return x.state == "STOPPED" && x.uri.isEmpty })
                s.show(false); await wait(500); if m.similar { m.toggleSimilar() }; s.move(to: s.rooms[1].id); m.start([rec]); _ = await until { !p.waiting }; while !m.queue.isEmpty { m.remove(Set(m.queue.map(\.id))) }; await wait(600); let len = Double(p.song!.track.ms) / 1000; await person("len=\(len)", 1); p.seek(0); await wait(500); p.seek(len - 3); await wait(500); await person("jump=\(len - 2)", 1)
                check("the last song ends quietly", await until(8) { p.song == nil && !p.playing }); await wait(500); e = await seen(1); check("with nothing left on the speaker", e.uri.isEmpty && e.state == "STOPPED")
                rest("end"); return NSApp.terminate(nil)
            }
            @_optimize(none) @MainActor func part11() async {
                let q = v.queue, al = m.lists.library.albums; if !m.similar { m.toggleSimilar() }
                m.go(to: .albums); await wait(600); m.start([Lists.record(al.first { $0.tracks == 4 && !$0.genres.isEmpty && $0.thumb != nil }!)]); await found(); m.showQueue(true); await ms(900); await wait(300)
                if only == "rslow" {
                    await click(q.refreshAt.x, q.refreshAt.y); for i in 1...8 { await still("turn-\(i)"); await ms(25) }; await ms(900); await still("turned"); await click(q.similarAt.x, q.similarAt.y); await ms(60); await still("off-1"); await ms(900); await still("off"); await click(q.similarAt.x, q.similarAt.y); await ms(60); await still("on-1"); return NSApp.terminate(nil)
                }
                let at = q.refreshAt
                await b.part("refresh") { for _ in 0..<10 { m.refresh(); await wait(1100) } }; await wait(500); check("in place \(q.why)", q.stray == 0 && !m.after.isEmpty)
                await b.part("refresh, quickly") { for i in 0..<24 { m.refresh(); await wait([40, 90, 160, 260][i % 4]) }; await wait(1400) }; check("in place after quick ones \(q.why)", q.stray == 0 && !m.after.isEmpty)
                check("the button never moved", q.refreshAt == at)
                m.refresh(); await wait(150); m.showQueue(false); await wait(1300); check("closing part way leaves nothing \(q.why)", q.stray == 0 && q.count == 0)
                m.showQueue(true); await wait(900); m.refresh(); await wait(150); m.skip(1); await wait(1400); check("skipping part way \(q.why)", q.stray == 0)
                q.scrollTo(q.end); let end = q.refreshAt; for _ in 0..<6 { m.refresh(); await wait(700) }; await wait(900); check("the button stays put scrolled down too \(q.why)", q.refreshAt == end && q.stray == 0)
                return NSApp.terminate(nil)
            }
            if only == "settings" { return await part26() }
            @_optimize(none) @MainActor func part40() async {
                func ask(_ q: String) async { _ = try? await URLSession.shared.data(from: URL(string: ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]! + "/do?" + q)!) }
                func film(_ n: String, _ secs: Double) -> Task<Void, Never> { Reel.start(w.windowNumber, "\(mark)/\(n)", secs) }
                func signIn(_ q: String) async { await ask(q); if m.stage != .signedOut { m.signOut(); await wait(700) }; m.signIn() }
                let main = Shelfmark(server: "fake", section: "5")
                func home(_ n: String) async {
                    check("\(n): Home is there, the welcome is gone", await until(9) { m.stage == .ready && m.welcomeView == nil } && !m.view!.subviews.contains { $0 is WelcomeView })
                    let p = m.view!.pages.current
                    await until(2) { p.shelves.allSatisfy { $0.stray == 0 } }; for s in p.shelves where s.stray != 0 { print("   \(s.entries.count) entries, stray \(s.stray): \(s.why.prefix(500))") }
                    check("\(n): Home shows its covers", p is HomePage && !(p as! HomePage).arriving && !p.shelves[1].entries.isEmpty && p.shelves.allSatisfy { $0.stray == 0 })
                }
                if only == "welcomefilm" {
                    await signIn("allow=1"); await until(6) { m.welcome == .choosing }; m.change(to: main); await home("before"); await wait(800); await ask("allow=0")
                    let t = Reel.movie(w.windowNumber, "\(mark)/intro.mov", 13.5)
                    await wait(300); m.signOut(); await wait(4300)
                    await key(36); await wait(700); await ask("allow=1"); await until(6) { m.welcome == .choosing }
                    await wait(1700); await key(125); await key(125); await key(36); await t.value; await home("filmed")
                } else if only == "welcomehalf" {
                    check("opening it again before choosing goes back to the choice", m.welcome == .choosing && m.asked == 0); await still("choose")
                    m.signOut(); check("signing out from there", await until(1) { m.welcome == .hello }); await wait(500); await still("hello"); m.signIn(); await until(5) { m.welcome == .choosing }; await film("in", 0.1).value
                } else if only == "welcome" {
                    check("starts on the welcome", m.welcome == .hello && m.welcomeView?.superview === v)
                    await still("1-hello"); await film("beat", 2.3).value
                    await ask("allow=0")
                    await click(v.bounds.midX, v.bounds.maxY - 96); check("a click asks Plex", m.stage == .waiting && m.asked == 1); await still("2-waiting")
                    await key(36); check("Return opens Plex again", m.asked == 2)
                    await key(53); check("Escape stops waiting", m.stage == .signedOut); await ask("allow=1"); await wait(900); check("and stays stopped", m.stage == .signedOut)
                    m.signIn(); check("several libraries give a choice", await until(5) { m.welcome == .choosing }); await wait(1600); await still("3-choose")
                    await key(125); await key(125); check("the arrows go down the list", m.welcomeView?.keys.at != nil); await still("3-choose-keys")
                    m.welcomeView!.keys.at = .library(main)
                    let t = film("getting", 5.5); await wait(60); await key(36); check("Return gets it", m.welcome == .getting(main)); await t.value
                    await home("chosen"); await wait(500); await still("5-home"); check("it's the one chosen", m.shelfmark == main)
                    await key(125); check("the keyboard works on Home", m.view!.pages.current.shelves.contains { $0.selected != nil })
                    m.signOut(); check("signing out brings the welcome back", await until(1) { m.welcomeView?.part == .hello }); await wait(700); await still("6-again")
                    let outs = try? await URLSession.shared.data(from: URL(string: ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]! + "/outs")!).0
                    check("and tells Plex to end the sign-in, once", outs.map { String(decoding: $0, as: UTF8.self).contains("\"outs\": 1,") } ?? false)
                } else if only == "welcome2" {
                    await signIn("allow=1&empty=1"); check("no music", await until(6) { m.welcome == Music.Welcome.none }); await wait(900); await still("none")
                    await ask("empty=0&alone=1"); let t = film("alone", 5); await key(36); await t.value; await home("one library"); check("one library opens by itself", m.shelfmark == main); await still("alone")
                    await signIn("alone=0&mine=1"); check("your server is off", await until(9) { m.welcome == .away("Home server") }); await wait(900); await still("mine")
                    await signIn("mine=0&theirs=1"); check("someone else's is off", await until(9) { m.welcome == .away("Cabin") }); await wait(900); await still("theirs")
                    await signIn("theirs=0&plexoff=1"); check("Plex is off", await until(12) { m.welcome == .away(nil) }); await wait(900); await still("plexoff")
                    await key(36); check("trying again says so", m.welcomeView?.part == .finding); check("and goes back when Plex is still off", await until(4) { m.welcomeView?.part == .away(nil) })
                    await ask("plexoff=0&dark=1"); await key(36); check("trying again finds them", await until(9) { m.welcome == .choosing }); await wait(1200); await still("dark")
                    await signIn("dark=0"); await until(6) { m.welcome == .choosing }
                    await ask("broken=1"); m.change(to: main); check("a failure goes back to the list", await until(20) { m.refusal != nil && m.welcome == .choosing }); await wait(500); await still("refused"); await ask("broken=0")
                    await ask("late=1"); m.change(to: main); await wait(5600); await still("slow"); check("still getting it", m.welcome == .getting(main)); await key(53); check("Escape chooses again", m.welcome == .choosing); await wait(2500); check("and stays there", m.welcome == .choosing); await ask("late=0")
                    m.change(to: main); await wait(900); let n = m.welcomeView?.out ?? 0; await key(49); check("Space skips after \(n) covers", await until(4) { m.welcomeView == nil }); await home("skipped")
                } else {
                    Model.forcedCalm = true
                    await signIn("allow=1"); await until(6) { m.welcome == .choosing }; await wait(500); m.change(to: main); await wait(300); await still("calm-getting"); await home("calm")
                    Model.forcedCalm = false
                    m.signOut()
                    for (n, z) in [("small", NSSize(width: 720, height: 560)), ("large", NSSize(width: 1700, height: 1000))] {
                        w.setContentSize(z); await wait(700); await still("\(n)-hello")
                        await signIn("empty=1"); await until(6) { m.welcome == Music.Welcome.none }; await wait(700); await still("\(n)-none")
                        await signIn("empty=0"); await until(6) { m.welcome == .choosing }; await wait(900); await still("\(n)-choose")
                        m.change(to: main); await wait(1900); await still("\(n)-getting"); await home(n); await wait(300); await still("\(n)-home"); m.signOut(); await wait(500)
                    }
                    await signIn("empty=0"); await until(6) { m.welcome == .choosing }; m.change(to: main); await until(6) { m.welcomeView?.isLanding == true }; w.setContentSize(NSSize(width: 1100, height: 740)); await home("resized while landing"); await wait(600); await still("resized")
                }
                NSApp.terminate(nil)
            }
            if only.hasPrefix("welcome") { return await part40() }
            if only == "switcher" { return await part27() }
            if only == "film" { return await part28() }
            if only == "artists" { return await part30() }
            @_optimize(none) @MainActor func part34() async {
                func film(_ name: String, _ f: () -> Void) async { let t = Reel.start(w.windowNumber, "\(mark)/\(name)", 0.9); await wait(60); f(); await t.value; await wait(500) }
                await until(5) { !m.isEmptyLibrary }
                m.go(to: .albums); m.sort = .artist; await wait(1500)
                for s in [Sort.year, .added, .title] { m.sort = s; await wait(1500) }
                m.sort = .artist; await wait(1500)
                await film("albums-cold") { m.sort = .played }; m.sort = .artist; await wait(1200)
                await film("albums-title") { m.sort = .title }; await film("albums-artist") { m.sort = .artist }
                m.go(to: .collections); await wait(1500); m.order(.collections, by: .added); await wait(1200); m.order(.collections, by: .artist); await wait(1200)
                await film("collections-added") { m.order(.collections, by: .added) }; await film("collections-name") { m.order(.collections, by: .artist) }
                m.go(to: .albums); await wait(900); v.pages.current.scroll(to: 300); await wait(400); await film("albums-scrolled") { m.sort = .title }
                answers = []; await b.part("sorting") { for i in 0..<6 { timed { m.sort = i % 2 == 0 ? .artist : .title }; await wait(700) } }; said("sort"); let s = v.pages.current.shelves[0]
                for k in [Sort.artist, .title, .year, .artist, .title] { m.sort = k; await ms(70) }; await wait(900); check("quick changes settle \(s.stray == 0 ? "" : s.why)", s.stray == 0)
                NSApp.terminate(nil)
            }
            if only == "sortfilm" { return await part34() }
            @_optimize(none) @MainActor func part35() async {
                func film(_ name: String, _ f: () -> Void) async { let t = Reel.start(w.windowNumber, "\(mark)/\(name)", 0.7); await wait(60); f(); await t.value; await wait(400) }
                m.go(to: .playlists); await wait(1200)
                let p = v.pages.current, s = p.shelves[0], i = s.entries.indices.first { s.entries[$0].picture.count == 4 }!
                check("a playlist's whole picture flies", p.picture(s, i).width == s.rect(i).width && p.place(s, i).width == s.rect(i).width / 2)
                await film("open") { m.go(s, i) }; check("it opens", m.isOpen && s.away == i); await film("back") { m.close() }; check("and all four covers are back", !m.isOpen && s.stray == 0)
                m.go(s, i); await wait(900); let four = s.entries[i].picture; check("Room shows the same four", v.picture == four)
                let rows = m.tracks.indices, other = rows.first { m.tracks[$0].album != m.tracks[0].album }!; m.play(0); await wait(700); await still("mosaic-first"); let was = m.face
                m.play(other); await wait(200); await still("mosaic-turning"); await wait(700); await still("mosaic-next"); check("a song from another album changes the colours, not the picture", m.face != was && v.picture == four)
                m.showQueue(true); await wait(900); m.showQueue(false); await wait(700); check("nor does the queue", v.picture == four); m.close(); await wait(900); check("and it closes whole", s.stray == 0)
                m.openPlaying(); await wait(130); await still("mosaic-bar-1"); await wait(900); check("from the bar too", v.picture == four); m.close(); await wait(130); await still("mosaic-bar-2"); await wait(900); m.toggle()
                for gap in [0, 60, 130, 220, 320] { m.go(s, i); await wait(gap); m.close(); await wait(700); check("back after \(gap) ms leaves nothing missing", !m.isOpen && s.away == nil && s.stray == 0) }
                m.go(s, i); await wait(700); w.setContentSize(NSSize(width: 1300, height: 860)); await wait(400); await film("back-resized") { m.close() }; check("and after the window changed size", s.stray == 0)
                m.toggle(); if let e = s.entries.indices.first(where: { s.entries[$0].picture.count == 1 }) { m.go(s, e); await wait(600); m.close(); await wait(600); check("one with a single cover still works", s.stray == 0) }
                NSApp.terminate(nil)
            }
            if only == "mosaic" { return await part35() }
            if only == "artistfilm" { return await part31() }
            if only == "turn" || only == "rslow" { return await part11() }
            @_optimize(none) @MainActor func part12() async {
                m.go(to: .albums); await wait(600); let s = v.pages.current.shelves[0]
                for i in 0..<12 { m.enqueue(s, i) }; await wait(900)
                await b.part("queue on a page") { for _ in 0..<6 { timed { m.showQueue(true) }; await wait(700); m.showQueue(false); await wait(700) } }; said("queue")
                open(9); await wait(800); m.play(); await wait(900)
                await b.part("queue in Room") { for _ in 0..<6 { timed { m.showQueue(true) }; await wait(700); m.showQueue(false); await wait(700) } }; said("queue in Room")
                m.showQueue(true); await wait(900)
                await b.part("play the next one") { for _ in 0..<6 { timed { m.jump(m.line.count - m.after.count - m.queue.count) }; await wait(800) } }; said("play the next one")
                await b.part("move") { for i in 0..<8 { timed { m.move([m.queue[i % 2].id], to: 1 - i % 2) }; await wait(300) } }; said("move")
                print("song starts, ms: \(m.player.startTimes.map { Int($0) })"); return NSApp.terminate(nil)
            }
            if only == "qtime" { return await part12() }
            @_optimize(none) @MainActor func part13() async {
                for t in m.tabs { m.go(to: t); await wait(900); await still("\(t)") }
                open(3); await wait(900); await still("collection"); m.back(); await wait(900)
                for t in m.tabs.dropFirst() { m.go(to: t); await wait(400); for y in [40, 165] as [CGFloat] { v.pages.current.scroll(to: y); await wait(200); await still("edge-\(t)-\(Int(y))") }; v.pages.current.scroll(to: 0) }
                m.go(to: .albums); await wait(500); m.sorting = true; await wait(700); await still("sorting"); m.sort = .year; m.sorting = false; await wait(700); await still("year")
                v.pages.current.scroll(to: 30000); await wait(20); v.pages.current.scroll(to: 40000); await wait(60); await still("letter")
                m.sort = .artist; await wait(300)
                m.zoom(1); await wait(500); await still("larger"); m.zoom(-1)
                m.go(to: .playlists); await wait(500); open(0); await wait(1200); await still("playlist"); m.play(2); await wait(1200); await still("playlist-playing")
                m.close(); await wait(900); await still("playlist-closed"); m.go(to: .home); await wait(600); await still("home-playing")
                open(4, 1); await wait(1200); await still("home-room"); if m.isOpen, let a = m.reading?.artist { m.openArtist(a); await wait(1000); await still("artist") }
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "pages" { return await part13() }
            @_optimize(none) @MainActor func part50() async {
                m.go(to: .albums); await wait(700); let p = v.pages.current, s = p.shelves[0]; m.zoom(to: 190); await wait(900)
                func first() -> Int { Int(max(0, p.contentView.bounds.minY - 140) / (s.rect(s.columns).minY)) }
                check("larger settles \(s.stray == 0 ? "" : s.why)", s.stray == 0)
                let was = s.sizeNow.at; m.zoom(-1); await ms(90); let mid = s.sizeNow.at; check("a step moves there (\(Int(was)), \(Int(mid)), \(Int(s.rect(0).width)))", mid < was - 1 && mid > s.rect(0).width + 1); await still("part-way"); await wait(900); check("and settles \(s.stray == 0 ? "" : s.why)", s.stray == 0)
                for by in [-1, -1, 1, -1, 1, 1, 1, -1] { m.zoom(by); await ms(70) }; await wait(1100); check("quick steps settle \(s.stray == 0 ? "" : s.why)", s.stray == 0)
                m.zoom(to: 150); await wait(900); p.scroll(to: 700); await wait(200); let top = first(); m.zoom(-1); await wait(900); m.zoom(1); await wait(900); check("there and back keeps your place (\(Int(p.contentView.bounds.minY)), row \(top) then \(first()))", abs(p.contentView.bounds.minY - 700) < 2 && s.stray == 0)
                var t = CACurrentMediaTime(); let from = s.sizeNow.at; p.pinched(0, .began, at: t)
                for i in 0..<30 { t += 0.008; p.pinched(-0.012, .changed, at: t); await ms(8); if i == 4 { check("the covers follow your fingers (\(Int(from)) to \(Int(s.sizeNow.at)))", s.sizeNow.at < from - 3) }; if i == 14 { await still("pinching") } }
                p.pinched(0, .ended, at: t); await wait(1000); check("letting go settles on a size \(s.stray == 0 ? "" : s.why)", s.stray == 0 && Model.sizes.contains(m.coverSize) && m.coverSize < 150)
                t += 2; p.pinched(0, .began, at: t); for _ in 0..<60 { t += 0.008; p.pinched(0.05, .changed, at: t); await ms(8) }; await still("too-large"); p.pinched(0, .ended, at: t); await wait(1000); check("past the largest, it comes back", m.coverSize == 240 && s.stray == 0)
                m.zoom(-1); await ms(60); m.go(to: .artists); await wait(500); m.go(to: .albums); await wait(900); check("leaving part way is fine \(s.stray == 0 ? "" : s.why)", s.stray == 0)
                m.zoom(-1); await ms(60); m.sort = .year; await wait(1100); check("so is sorting part way \(s.stray == 0 ? "" : s.why)", s.stray == 0); m.sort = .artist; await wait(700)
                m.zoom(-1); await ms(60); m.go(s, 1); await wait(1000); m.close(); await wait(900); check("and opening an album \(s.stray == 0 ? "" : s.why)", s.stray == 0 && s.away == nil)
                m.openArtist("Charli xcx"); await wait(1500); if let q = v.pages.current as? ArtistPage { m.zoom(1); await ms(90); await still("artist"); await wait(900); check("an artist's albums too \(q.shelf.stray == 0 ? "" : q.shelf.why)", q.shelf.stray == 0) }
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "covers" { return await part50() }
            @_optimize(none) @MainActor func part14() async {
                m.go(to: .albums); await wait(500); open(3); await ms(20); await still("corner-1"); await ms(60); await still("corner-2"); await ms(900); await still("corner-3"); m.close(); await ms(900); m.go(to: .home); await wait(500); open(0); await ms(110); await still("hero-open"); await ms(900); m.close(); await ms(110); await still("hero-close"); await ms(900)
                m.go(to: .playlists); await wait(500); open(1); await ms(110); await still("list-open"); await ms(900); m.play(4); await ms(110); await still("bar-shrinking"); await ms(900); m.skip(1); await ms(110); await still("song-change"); await ms(900)
                m.close(); await ms(110); await still("list-close"); await ms(900); await still("list-closed")
                m.openPlaying(); await ms(110); await still("bar-open"); await ms(900); m.close(); await ms(110); await still("bar-close"); await ms(900)
                m.go(to: .collections); await wait(500); open(3); await ms(90); await still("fan-1"); await ms(110); await still("fan-2"); await ms(900); await still("fan-3"); m.back(); await ms(110); await still("gather"); await ms(900); await still("gathered")
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "slow" { return await part14() }
            @_optimize(none) @MainActor func part15() async {
                for (n, to) in [("home-albums", Tab.albums), ("albums-playlists", .playlists), ("playlists-collections", .collections), ("collections-home", .home)] {
                    await still("\(n)-0"); m.go(to: to)
                    for i in 1...7 { await ms(i == 1 ? 45 : 60); await still("\(n)-\(i)") }
                    await ms(700)
                }
                return NSApp.terminate(nil)
            }
            if only == "title" { return await part15() }
            @_optimize(none) @MainActor func part16() async {
                for t in m.tabs { m.go(to: t); await wait(500) }; answers = []
                await b.part("tabs") { for _ in 0..<5 { for t in m.tabs { timed { m.go(to: t) }; await wait(700) } } }; said("tab")
                await b.part("quick tabs") { for _ in 0..<12 { for t in m.tabs { timed { m.go(to: t) }; await wait(70) } } }; said("quick tab"); return NSApp.terminate(nil)
            }
            if only == "tabspeed" { return await part16() }
            @_optimize(none) @MainActor func part17() async {
                let f = v.pages.flight
                @MainActor func settled(_ n: String) async { await ms(800); check(n, !f.flying && !m.titleFlying && f.layer.sublayers == nil) }
                m.go(to: .albums); check("the letters set off", f.flying && m.titleFlying && f.layer.sublayers?.count == 10); await settled("and hand over to the page")
                for gap in [0, 8, 30, 90, 200] { for _ in 0..<8 { m.go(to: m.tabs.randomElement()!); await wait(gap) }; m.go(to: gap == 0 ? .home : .collections); await settled("quick changes, \(gap) ms apart") }
                await still("after-quick")
                m.go(to: .albums); await ms(120); v.pages.current.scroll(to: 30); check("scrolling lets the page take over at once", !f.flying && !m.titleFlying); await ms(100); check("and clears the letters", f.layer.sublayers == nil)
                v.pages.current.scroll(to: 900); await ms(300); m.go(to: .playlists); await ms(150); await still("from-scrolled"); await settled("from a page that's scrolled down"); m.go(to: .albums); await ms(150); await still("to-scrolled"); await settled("to one that is"); check("which stays where it was", v.pages.current.contentView.bounds.minY == 900)
                v.pages.current.scroll(to: 0); m.go(to: .collections); await ms(800); open(3); await ms(900); let deep = v.pages.isDeep; m.go(to: .home); await ms(110); await still("from-deep"); await settled("from an opened collection"); m.go(to: .collections); await ms(110); await still("to-deep"); await settled("to an opened collection"); await still("deep"); check("still open", deep && v.pages.isDeep); m.back(); await ms(900)
                m.go(to: .albums); await ms(100); w.setContentSize(NSSize(width: 820, height: 600)); await ms(60); check("resizing lets the page take over", !f.flying); await settled("and settles"); await still("small")
                m.go(to: .home); await ms(60); m.go(to: .albums); open(2); await settled("opening a record partway"); m.go(to: .home); check("closing one from the bar has no flight", !f.flying); await ms(800)
                let fl = (v.pages.tabs[.albums] as! GridPage).filter!; m.go(to: .albums); await ms(800); fl.toggle(genre: "Rock"); await ms(700); m.go(to: .playlists); await ms(800); m.go(to: .albums); await ms(560); await still("filtered-7"); await settled("with a filter on"); await still("filtered-0"); return NSApp.terminate(nil)
            }
            if only == "titlecheck" { return await part17() }
            @_optimize(none) @MainActor func part33() async {
                let f = v.pages.flight; m.go(to: .collections); await ms(900)
                let s = v.pages.current.shelves[0], long = s.entries.indices.max { s.entries[$0].title.count < s.entries[$1].title.count }!
                @MainActor func settled(_ n: String) async { await ms(900); check(n, !f.flying && !m.titleFlying && s.stray == 0) }
                for (n, i) in [("open", 3), ("long", long)] {
                    m.go(s, i); check("\(n): the letters stay out of it", !f.flying && v.pages.isDeep); for k in 1...6 { await ms(k == 1 ? 20 : 40); await still("\(n)-\(k)") }; await settled("\(n): it settles")
                    m.back(); check("\(n): and closes", !f.flying && !v.pages.isDeep); for k in 1...4 { await ms(k == 1 ? 20 : 40); await still("\(n)-back-\(k)") }; await settled("\(n): and settles again")
                }
                m.go(s, 3); await ms(90); m.back(); await ms(60); m.go(s, 2); await ms(120); m.back(); await settled("quick opening and closing")
                m.go(s, 3); await ms(900); v.pages.current.scroll(to: 400); await ms(100); m.back(); await settled("back from far down")
                m.go(to: .home); await ms(100); m.go(to: .collections); await ms(100); m.go(s, 1); await settled("opening one while a tab's letters travel"); m.back(); await ms(900)
                m.go(to: .home); await wait(900); v.pages.push(.albums, back: { m.back() }); await ms(90); await still("home-list"); await ms(900); m.back(); await ms(900); check("a list from Home opens and closes", !f.flying && !v.pages.isDeep)
                m.go(to: .collections); await wait(900); answers = []; await b.part("open and close") { for i in 0..<5 { timed { m.go(s, i) }; await wait(700); m.back(); await wait(700) } }; said("open")
                return NSApp.terminate(nil)
            }
            if only == "deeptitle" { return await part33() }
            @_optimize(none) @MainActor func part18() async {
                m.go(to: .home); await ms(900); await still("stack-0")
                var differ = 0
                @MainActor func round(_ s: Shelf, _ i: Int, _ name: String, filtered: Bool = false, shot: Bool = false) async {
                    let e = s.entries[i], f = e.covers[0].id
                    m.go(s, i); let page = v.pages.current.shelves[0]
                    if page.entries.first?.covers.first?.id != f { differ += 1 }
                    check("\(name) opens with its own cover in front", page.topCover == f); if shot { await ms(70); await still("\(name)-open") }
                    await ms(600)
                    if filtered { page.show(page.entries.filter { $0.covers.first?.id != f }); v.pages.current.arrange() }
                    m.back(); check("\(name) closes with it in front (\(page.entries.count))", page.topCover == f); if shot { await ms(60); await still("\(name)-close-1"); await ms(90); await still("\(name)-close-2") }
                    await ms(600); if shot { await still("\(name)-after") }
                    check("\(name) is whole again", s.away == nil && !v.pages.isDeep)
                }
                for s in v.pages.current.shelves { for (i, e) in s.entries.enumerated() where e.look == .stack { await round(s, i, "home \(i)", shot: true); await round(s, i, "home \(i) filtered", filtered: true) } }
                check("some pages are in another order than their stack", differ > 0); print("\(differ) differ")
                m.go(to: .collections); await ms(900); let s = v.pages.current.shelves[0]; for i in [0, 3] { await round(s, i, "collection \(i)") }
                return NSApp.terminate(nil)
            }
            if only == "stack" { return await part18() }
            @_optimize(none) @MainActor func part19() async {
                @MainActor func send(_ t: NSEvent.EventType, _ p: CGPoint) async { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); await ms(260) }
                @MainActor func size(_ s: Shelf, _ i: Int) -> CGFloat { s.pressedSize(i) }
                for (t, i) in [(Tab.home, 0), (.albums, 2), (.playlists, 1), (.collections, 1)] {
                    m.go(to: t); await ms(900); let s = v.pages.current.shelves[0], p = middle(i), away = CGPoint(x: v.bounds.width - 6, y: p.y)
                    await send(.leftMouseDown, p); check("\(t): pressing dips it", abs(size(s, i) - 0.965) < 0.003); await still("press-\(t)")
                    await send(.leftMouseDragged, away); await ms(200); check("off it, it comes back", abs(size(s, i) - 1) < 0.003); await send(.leftMouseDragged, p); check("and dips again", size(s, i) < 0.97)
                    await send(.leftMouseDragged, away); await send(.leftMouseUp, away); check("letting go elsewhere opens nothing", !m.isOpen && !v.pages.isDeep)
                    await send(.leftMouseDown, p); await send(.leftMouseUp, p); check("letting go on it opens it", m.isOpen || v.pages.isDeep); await ms(500); if m.isOpen { m.close() } else { m.back() }; await ms(900); check("and it's back at its size", size(s, i) == 1)
                }
                m.go(to: .albums); await ms(900); open(1); await ms(700); m.play(); await ms(600); m.close(); await ms(700)
                let q = CGPoint(x: v.queue.button.midX, y: v.queue.button.midY); await send(.mouseMoved, q); v.queue.over(q); await still("queue-hover")
                m.showQueue(true); await ms(900); check("the close button, in the same place, is lit", v.queue.isLit); v.queue.over(v.queue.closeAt); check("the close button lights up", v.queue.isLit); await still("close-hover"); await until(4) { v.queue.hasRefresh }; v.queue.scrollTo(150); await ms(100); v.queue.over(v.queue.refreshAt); check("and so does refresh", v.queue.isLit); await still("refresh-hover")
                v.queue.over(CGPoint(x: 300, y: 300)); check("and nothing else", !v.queue.isLit); m.showQueue(false); await ms(700)
                m.go(to: .albums); await ms(900); let s = v.pages.current.shelves[0], p = middle(1)
                for _ in 0..<12 { NSApp.postEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: .shift, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); await wait(20); NSApp.postEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: p.x, y: v.bounds.height - p.y), modifierFlags: .shift, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false); await wait(20) }
                await ms(700); check("quick presses settle", size(s, 1) == 1);
                await still("lit-albums"); open(2); await ms(900); m.play(); await ms(700); await still("lit-room"); return NSApp.terminate(nil)
            }
            if only == "press" { return await part19() }
            @_optimize(none) @MainActor func part20() async {
                let y = v.bounds.height - 45
                await click(tabX(1), y); check("clicking Albums in the bar", m.tab == .albums)
                await click(middle(2).x, middle(2).y); check("clicking a cover opens it", m.isOpen && m.reading?.title == m.lists.library.albums[2].title)
                await key(124); check("right goes to the next record", m.reading?.title == m.lists.library.albums[3].title)
                await key(125); check("down picks the next song", m.pick == 1)
                await key(36); check("Return plays it", m.player.song?.index == 1 && m.showsPlaying); check("the bar is one button", m.bar.small)
                await click(m.bar.frame.midX, y); check("the round button closes Room", !m.isOpen && m.shown == nil)
                await click(m.bar.pillFrame.minX + 120, y); check("clicking what's playing opens it", m.isOpen && m.showsPlaying)
                await key(53); check("Escape closes it", !m.isOpen)
                do {
                    open(1, 0); await wait(700); m.play(); await wait(500)
                    for (n, size) in [("controls", NSSize(width: 1100, height: 740)), ("controls-small", NSSize(width: 720, height: 560)), ("controls-large", NSSize(width: 1500, height: 950)), ("controls-wide", NSSize(width: 1430, height: 690)), ("controls-widest", NSSize(width: 2400, height: 1300))] {
                        w.setContentSize(size); await wait(500); let p = RoomPlace(v.bounds.size), mid = p.margin + p.side / 2, line = p.top + p.side + 20 + 60 + 11, keys = line + 11 + 18 + 32, long = Double(m.player.song!.track.ms) / 1000
                        check("\(n): the keys stay above the tab bar", keys + 32 <= v.bounds.height - 74); check("the cover fits", p.top > 34); check("the list stays readable, and the sides match (\(Int(p.list)))", p.list <= 520 && p.list > 200 && abs(v.bounds.width - p.right - p.list - p.margin) <= 1)
                        await click(p.margin + p.side / 2, line); check("clicking the middle of the bar goes there (\(Int(m.player.seconds)) of \(Int(long)))", abs(m.player.seconds - long / 2) < 4)
                        await click(mid, keys); check("the big key pauses", !m.player.playing); await click(mid, keys); check("and plays", m.player.playing)
                        let far = 61 + min(34, (p.side - 180) / 2), was = m.player.song!.index; await click(mid + far, keys); check("Next", m.player.song!.index == was + 1); await click(mid - far, keys); check("Previous", m.player.song!.index == was)
                        await pull(CGPoint(x: p.margin + 10, y: line), CGPoint(x: p.margin + p.side * 0.75, y: line)); check("dragging the time lands where you let go (\(Int(m.player.seconds)))", abs(m.player.seconds - long * 0.75) < 4)
                        await still(n)
                    }
                    w.setContentSize(NSSize(width: 1100, height: 740)); await wait(500); m.close(); await wait(800)
                }
                await key(49); check("Space pauses", !m.player.playing)
                await click(m.bar.pillFrame.maxX - 28, y); check("the bar's button plays", m.player.playing && !m.isOpen)
                let right = v.bounds.width * 0.95
                await click(right - 30, 92); check("clicking sort opens the menu", m.sorting)
                await still("menu"); await click(right - 120, 74 + 8 + 100); check("clicking Year sorts by year", m.sort == .year && !m.sorting)
                m.sort = .artist
                await click(right - 30, 92); await click(200, 500); check("clicking elsewhere only closes the menu (sorting \(m.sorting), open \(m.isOpen))", !m.sorting && !m.isOpen)
                await key(21, "4", .command); check("Command-4 shows Playlists", m.tab == .playlists)
                await key(124); await key(124); await key(36); check("arrows and Return open a playlist", m.isOpen && m.reading?.kind == .playlist)
                await key(53); await key(23, "5", .command); await click(middle(1).x, middle(1).y); check("clicking a stack opens it", v.pages.isDeep)
                await click(v.bounds.width * 0.05 + 18, 92); check("the back button gathers it", !v.pages.isDeep)
                await key(18, "1", .command); check("Command-1 shows Home", m.tab == .home)
                await click(middle(0).x, middle(0).y); let hero = v.pages.current.shelves[0].entries[0]; if case .record(let r) = hero.go { check("the large record starts where you paused (\(r.start))", m.isOpen && m.reading == r && m.pick == r.start) }
                let p = RoomPlace(v.bounds.size); await click(p.right + 30, p.top - 6 + 53 + 6 + 12); check("clicking the artist opens their page", !m.isOpen && v.pages.isDeep)
                await still("artist"); await key(53); check("Escape goes back Home", !v.pages.isDeep)
                await click(tabX(1), y); let was = m.coverSize; await key(24, "=", .command); check("Command-plus makes covers larger", m.coverSize > was); await key(27, "-", .command); check("Command-minus makes them smaller", m.coverSize == was)
                w.setContentSize(NSSize(width: 720, height: 560)); await wait(600); await still("small-albums"); m.go(to: .home); await wait(500); await still("small-home"); open(1, 0); await wait(900); await still("small-room"); w.setContentSize(NSSize(width: 1500, height: 950)); await wait(600); await still("large-room"); m.close(); await wait(800); await still("large-home")
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "clicks" { return await part20() }
            @_optimize(none) @MainActor func part29() async {
                await until(5) { !m.isEmptyLibrary }; await wait(800)
                func trip(_ n: String, _ sh: Shelf, _ i: Int, scroll: CGFloat) async {
                    m.go(sh, i); await wait(1500); let p = v.pages.current, mine = p.shelves[0]; p.scroll(to: scroll); await wait(300)
                    let to = v.pages.convert(sh.cover(i), from: sh), id = sh.entries[i].covers.first?.id
                    var log: [(Double, CGFloat?)] = []; m.back(); let from = CACurrentMediaTime()
                    while CACurrentMediaTime() - from < 1.2 * slow, sh.away != nil { log.append(((CACurrentMediaTime() - from) * 1000, mine.seen(id).map { let r = v.pages.layer!.convert($0, from: mine.layer!); return hypot(r.midX - to.midX, r.midY - to.midY) })); await wait(8) }
                    let there = log.dropFirst(2), lost = there.filter { $0.1 == nil }.count, d = there.compactMap(\.1), jump = zip(d, d.dropFirst()).map { $1 - $0 }.max() ?? 99
                    print("  \(n): \(log.enumerated().filter { $0.offset % 4 == 0 }.map { "\(Int($0.element.0)):\($0.element.1.map { String(Int($0)) } ?? "gone")" }.joined(separator: " "))")
                    check("\(n): the cover is there all the way (\(lost) gone of \(there.count))", lost == 0 && !d.isEmpty); check("it never jumps back (\(Int(jump)))", jump < 6); check("and lands on its stack (\(String(format: "%.1f", d.last ?? 99)) away)", (d.last ?? 99) < 4); await wait(500)
                }
                let home = v.pages.current
                for sh in home.shelves { for (i, e) in sh.entries.enumerated() { if case .artist = e.go { await trip("Home", sh, i, scroll: 0); await trip("Home, scrolled", sh, i, scroll: 500); break } } }
                m.go(to: .collections); await wait(700); await trip("a collection", v.pages.current.shelves[0], 0, scroll: 0)
                NSApp.terminate(nil)
            }
            if only == "gather" { return await part29() }
            @_optimize(none) @MainActor func part24() async {
                await until(20) { m.lists.library.albums.count > 0 && m.trouble == nil }; await wait(2500); m.go(to: .albums); await wait(700)
                @MainActor func page() -> ArtistPage { v.pages.current as! ArtistPage }
                @MainActor func visit(_ n: String, _ shot: String) async -> ArtistPage { m.openArtist(n); let p = page(); await until(6) { p.look.settled && p.look.kind != nil }; await wait(700); await still(shot); return p }
                w.setContentSize(NSSize(width: 1240, height: 860)); await wait(500)
                var p = await visit("Charli xcx", "rich"); let a = p.look.words.artist!
                check("a wide picture and a logo", p.look.kind == .picture && p.look.logo); check("the logo is in the middle", abs(p.look.mark.midX - v.bounds.midX) < 1); check("a bio, and similar artists you have", !a.bio.isEmpty && !a.similar.isEmpty); print("  \(a.top.count) popular, \(a.similar.count) similar, bio \(p.look.words.lines) lines")
                check("every record is there", p.shelf.entries.count == m.lists.library.albums.filter { $0.artist == "Charli xcx" }.count && p.shelf.stray == 0)
                check("newest first", p.shelf.entries.map { $0.covers[0].year ?? 0 } == p.shelf.entries.map { $0.covers[0].year ?? 0 }.sorted(by: >))
                let was = p.look.mark, bio = p.look.words
                await click(v.bounds.midX, was.maxY + 18 + 24 + 10 + 12); check("clicking the bio opens all of it (\(bio.lines) lines)", bio.open == (bio.lines > 2)); await still("bio"); if bio.open { bio.toggle(); await wait(600) }; check("and it closes", !bio.open)
                for y in [120, 200, 260, 310, 360, 420] as [CGFloat] { p.scroll(to: y); await wait(120); await still("scroll-\(Int(y))") }
                var both: Float = 0; for y in stride(from: 0, through: 700, by: 10) { p.scroll(to: CGFloat(y)); await wait(4); both = max(both, min(p.look.photo, Float(p.look.top))) }; check("the photo is gone before the top turns solid (\(both))", both < 0.06)
                p.scroll(to: 240); await wait(150); check("tiles are where they belong partway down", p.shelf.stray == 0)
                p.scroll(to: 900); await wait(120); let small = p.look.mark; check("scrolled, the logo is small, level with the back button and still in the middle", small.height > 20 && small.height < 48 && abs(small.midY - 66) < 1 && abs(small.midX - v.bounds.midX) < 1); await still("scroll-900"); p.scroll(to: 90_000); await wait(400); await still("foot"); check("every row is in place at the end", p.shelf.stray == 0 && p.shelf.rect(p.shelf.columns).minY == p.shelf.rect(0).height + Shelf.line)
                p.scroll(to: 0); await wait(200); check("back at the top, it's as it was", p.look.mark == was)
                m.openArtist(a.similar[0].name); await wait(900); check("a similar artist opens over it", page().name == a.similar[0].name); await key(53); check("Escape goes back to the first", page() === p && p.look.settled); await still("again")
                if let t = a.top.first { m.play(t); await wait(700); check("a popular song plays", m.player.song?.track.id == t.id); check("without leaving the page", !m.isOpen && page() === p) }
                m.go(p.shelf, p.shown(p.shelf, 1)); await wait(900); check("a record opens Room", m.isOpen); let from = page(); m.close(); await wait(900); check("and closes back into its place", from === page() && p.shelf.away == nil && !m.isOpen); p.scroll(to: 0)
                await click(p.look.words.place.margin + 18, 66); check("the back button leaves", !v.pages.isDeep)
                p = await visit("LUCKI", "photo"); check("only a photo: it's whole, in the middle, with the name in letters", p.look.kind == .picture && !p.look.logo && abs(p.look.pic.width - p.look.pic.height) < 1 && abs(p.look.pic.midX - v.bounds.midX) < 1); m.back(); await wait(500)
                p = await visit("Lil Wayne", "bare"); check("nothing at all: the newest cover's colours", p.look.kind == .wash && !p.look.logo && p.look.words.lines == 0); check("and a shorter top", p.look.words.place.hero == 250 && p.look.mark.minY == 100); m.back(); await wait(500)
                for (x, y) in [(1600, 560), (2400, 1300), (3400, 1400)] { w.setContentSize(NSSize(width: x, height: y)); await wait(400); p = await visit("Charli xcx", "wide-\(x)"); let r = p.look.pic; check("\(Int(v.bounds.width)) by \(Int(v.bounds.height)): the picture is whole, in the middle (\(Int(r.width)) by \(Int(r.height)))", abs(r.midX - v.bounds.midX) < 1 && r.minY == 0 && abs(r.height - p.look.words.place.hero) < 1 && r.width <= v.bounds.width); m.back(); await wait(500) }
                for (x, y) in [(756, 804), (900, 700), (1000, 740), (1100, 740)] { w.setContentSize(NSSize(width: x, height: y)); await wait(400); p = await visit("Charli xcx", "size-\(x)"); let l = p.look.words.place; check("\(x) wide: the words start under the picture, and Play is above the bar", l.from + l.mark.height + 18 >= l.hero && l.from + l.mark.height + 18 + 24 + l.bio + 64 < CGFloat(y) - 90); m.back(); await wait(400) }
                w.setContentSize(NSSize(width: 756, height: 804)); await wait(400); for n in ["Mogwai", "LUCKI", "Lil Wayne"] { _ = await visit(n, "small-\(n.prefix(3))"); m.back(); await wait(400) }
                w.setContentSize(NSSize(width: 720, height: 560)); await wait(500); p = await visit("Charli xcx", "narrow"); p.scroll(to: 380); await wait(200); await still("narrow-scrolled"); m.back(); await wait(500); p = await visit("LUCKI", "narrow-photo"); m.back(); await wait(500)
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "artist" { return await part24() }
            @_optimize(none) @MainActor func partDetails() async {
                await until(20) { m.lists.library.albums.count > 0 && m.trouble == nil }; await wait(2500); m.go(to: .albums); await wait(700); w.setContentSize(NSSize(width: 1240, height: 860)); await wait(500)
                func album(_ n: String) -> Record { Lists.record(m.lists.library.albums.first { $0.title == n }!) }
                func scrollers(_ v: NSView) -> [NSScrollView] { (v is Page || v.isHidden ? [] : v.subviews.flatMap(scrollers)) + ((v as? NSScrollView).map { $0 is Page || $0.documentView == nil ? [] : [$0] } ?? []) }
                @MainActor func visit(_ n: String) async { m.openArtist(n); await until(6) { (v.pages.current as? ArtistPage)?.look.settled == true }; await wait(700) }
                check("popular songs start on", m.showsPopular)
                await visit("Charli xcx"); let p = v.pages.current as! ArtistPage, top = p.look.words.artist!.top; print("  " + top.map(\.title).joined(separator: ", ")); check("six popular songs, each once", top.count == 6 && Set(top.map { $0.title.lowercased() }).count == 6); func end() { p.scroll(to: max(0, p.documentView!.frame.height - p.bounds.height)) }; await still("popular-top"); end(); await wait(400); await still("popular"); p.scroll(to: 0)
                let high = p.look.words.place.top, tall = p.documentView!.frame.height; m.showsPopular = false; await wait(200); check("without them the page is shorter, and the albums stay put", p.documentView!.frame.height < tall - 100 && p.look.words.place.top == high); end(); await wait(400); await still("popular-off"); p.scroll(to: 0); m.showsPopular = true; await wait(200); check("and back", p.documentView!.frame.height == tall); m.back(); await wait(500)
                await visit("High Vis"); check("one album has no popular songs", m.lists.library.albums.filter { $0.artist == "High Vis" }.count > 1 || (v.pages.current as! ArtistPage).look.words.artist!.top.isEmpty); m.back(); await wait(500)
                for (n, day) in [("BRAT", "June 7, 2024"), ("Vroom Vroom", "February 26, 2016"), ("Mr. Beast", nil)] as [(String, String?)] { guard m.lists.library.albums.contains(where: { $0.title == n }) else { print("  no \(n)"); continue }; let r = album(n); let sh = v.pages.current.shelves[0]; m.go(sh, sh.entries.firstIndex { $0.covers.first?.id == r.id }!); await wait(900); check("\(n) came out on \(day ?? "a day Plex doesn't know")", m.lists.byID[r.id]?.released == day); await still("top-\(n)"); let l = scrollers(w.contentView!).max { $0.documentView!.frame.height < $1.documentView!.frame.height }!; l.contentView.scroll(to: NSPoint(x: 0, y: 1e5)); await wait(100); l.contentView.scroll(to: NSPoint(x: 0, y: max(0, l.documentView!.frame.height - l.contentView.bounds.height))); await wait(500); await still("end-\(n)"); m.close(); await wait(800) }
                SettingsWindow.show(m, quiet: true); let sw = SettingsWindow.open!; await wait(900); picture(sw, "\(mark)/settings.png"); sw.keys.at = .tab(.albums); sw.keys.move(1, m, down: true); check("down goes to popular songs", sw.keys.at == .popular); sw.keys.press(m); check("Return switches it off", !m.showsPopular && settings.object(forKey: "popular") as? Bool == false); await wait(400); picture(sw, "\(mark)/settings-keys.png"); sw.keys.move(1, m, down: true); check("then signing out", sw.keys.at == .out)
                return NSApp.terminate(nil)
            }
            if only == "details" { return await partDetails() }
            // What the stand-in server has been told, and each playlist's songs as it has them.
            nonisolated struct Told: Decodable, Sendable { struct In: Decodable, Sendable { let lists: [String: [Int]] }; let MediaContainer: In; var lists: [String: [Int]] { MediaContainer.lists } }
            func told() async -> Told { try! JSONDecoder().decode(Told.self, from: await URLSession.shared.data(for: URLRequest(url: URL(string: ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]! + "/edits")!, cachePolicy: .reloadIgnoringLocalCacheData)).0) }
            @MainActor func quietServer(_ q: String) async { _ = try? await URLSession.shared.data(from: URL(string: ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]! + "/do?" + q)!) }
            @_optimize(none) @MainActor func partFirst() async {
                await until(25) { m.lists.library.albums.count > 0 && m.trouble == nil && m.lists.library.playlists.allSatisfy { !$0.yours } }; w.setContentSize(NSSize(width: 1240, height: 860)); await wait(600); w.makeKeyAndOrderFront(nil)
                m.go(to: .playlists); await wait(1400); let p = v.pages.current as! GridPage; check("the page is where you make the first", p.isEmpty && p.picking != nil && p.title?.text == "Playlists"); await still("empty")
                guard let s = p.picking else { return NSApp.terminate(nil) }
                let side = StarterPlace(size: v.bounds.size, top: 150, margin: 62, phone: false, extra: 0), list = side.list, one = s.left[0], two = s.left[1]
                check("a dozen songs to start with", s.offered.count == 12); func at(_ i: Int) -> CGPoint { CGPoint(x: list.minX + 60 + CGFloat(i) * 140, y: list.minY + 110) }
                await click(at(0).x, at(0).y); check("a click picks the first, and it leaves the list", s.chosen.map(\.id) == [one.id] && s.left[0].id == two.id); await still("one")
                let seat = side.seat(0, small: false); await click(seat.midX, seat.midY); check("a click on it puts it back where it was", s.chosen.isEmpty && s.left[0].id == one.id); await still("back")
                s.others(); await wait(700); check("others", s.offered[0].id != one.id); await still("others")
                await key(4, "h"); await key(34, "i"); await key(5, "g"); await key(4, "h"); check("typing finds a song: \(s.text)", s.text == "high" && s.searching && !m.searching && !s.offered.isEmpty); await still("find")
                await key(36); check("Return adds the first", s.chosen.count == 1); await key(53); check("Escape ends finding", s.text.isEmpty)
                for i in 0..<5 { let t = s.left[i]; s.add(t) }; await wait(700); await still("six"); check("two sit under the four", s.seats.filter(\.small).count == s.chosen.count - 4)
                s.name = "Late night"; await wait(500); await still("named"); let want = s.chosen, box = side.box
                m.make(s.name, want, from: box); let reel = Reel.start(w.windowNumber, "\(mark)-film", 4); await until(3) { v.moment.gather != nil }; await until(5) { v.moment.gather == nil }; await reel.value; await wait(500); await still("landed")
                let l = await told().lists["Late night"] ?? []; check("Plex has it: \(l.count) songs, in order", l.map(String.init) == want.map(\.id))
                check("it's on the page, with a place for another after it", !p.isEmpty && p.shelf.entries.map(\.title) == ["Late night", "New Playlist"] && p.shelf.away == nil)
                await click(middle(1).x, middle(1).y); check("New Playlist opens the same thing", v.pages.current is StarterPage); await still("another"); await key(53); await wait(400); check("Escape goes back", v.pages.current === p)
                await click(middle(0).x, middle(0).y); await wait(700); check("it opens", m.isOpen && m.tracks.map(\.id) == want.map(\.id)); await still("open"); rest("end")
                m.close(); await wait(700); w.setContentSize(NSSize(width: 720, height: 560)); await wait(500); m.go(p.shelf, 1); await wait(1200); await still("small"); for i in 0..<5 { let q = v.pages.current.picking!; q.add(q.left[i]) }; await wait(800); await still("small-picked"); return NSApp.terminate(nil)
            }
            if only == "firstlist" { return await partFirst() }
            @_optimize(none) @MainActor func partLists() async {
                await until(25) { m.trouble == nil && m.lists.library.playlists.contains { !$0.yours && $0.title == "Recently Played" } }; w.setContentSize(NSSize(width: 1240, height: 860)); await wait(900)
                func list(_ n: String) -> Playlist? { m.lists.library.playlists.first { $0.title == n } }
                @MainActor func server(_ n: String) async -> [String] { (await told().lists[n] ?? []).map(String.init) }
                let mine = m.targets([m.picks(0)[0]]); print("  \(mine.count) of \(m.lists.library.playlists.count) can be added to"); check("not the smart ones or Liked Songs", !mine.isEmpty && mine.allSatisfy { $0.playlist.yours && $0.playlist.title != "Recently Played" })
                let p = mine.first { $0.playlist.title == "New" }!.playlist, t = m.picks(0).first { x in !m.songs(m.lists.record(p)).contains { $0.id == x.id } }!, before = await server(p.title)
                m.add([t], to: p); await until(4) { m.said != nil }; await wait(400); check("said so: \(m.said?.text ?? "")", m.said?.text == "Added to \(p.title)" && m.said?.button == "Undo"); let first = m.said!; await still("added"); let after = await server(p.title); check("Plex has it at the end", after == before + [t.id])
                check("it's the first to add to now, with a tick", m.targets([t]).first?.id == p.id && m.targets([t]).first?.has == true)
                m.go(to: .playlists); await wait(700); let g = v.pages.current as! GridPage; check("and first on the page after Liked Songs", g.shelf.entries.prefix(2).contains { $0.title == p.title }); check("New Playlist is last", g.shelf.entries.last!.go == .new); await still("page"); g.scroll(to: 1e5); await wait(300); await still("page-end"); g.scroll(to: 0)
                m.say(first); await wait(400); let u = Over.place(m.said!, v.bounds.size); await click(u.maxX - 40, u.midY); await until(3) { !m.isEditing }; let undone = await server(p.title); check("Undo takes it out", undone == before && m.said == nil)
                m.add(m.songs(m.lists.record(p)), to: p); await until(3) { m.said?.text.hasPrefix("Already") == true }; check("Already in it: \(m.said?.text ?? "")", m.said?.text == "Already in \(p.title)")
                m.go(g.shelf, g.shelf.entries.firstIndex { $0.title == p.title }!); await wait(1000); check("open", m.isOpen && m.tracks.map(\.id) == before); await still("room")
                let x = RoomPlace(v.bounds.size).right + 200, top = RoomPlace(v.bounds.size).top + 122; func y(_ i: Int) -> CGFloat { top + 54 * CGFloat(i) }
                Task { await wait(170); await still("dragging") }; await pull(CGPoint(x: x, y: y(0)), CGPoint(x: x, y: y(3))); await until(3) { !m.isEditing }; var want = before; let f = want.remove(at: 0); want.insert(f, at: 3); let moved = await server(p.title); check("dragging the first song three down", m.tracks.map(\.id) == want && moved == want && m.player.song == nil); await still("dragged")
                await pull(CGPoint(x: x, y: y(4)), CGPoint(x: x, y: y(1))); await until(3) { !m.isEditing }; let e = want.remove(at: 4); want.insert(e, at: 1); let up = await server(p.title); check("and one up", m.tracks.map(\.id) == want && up == want)
                await click(x, y(1)); check("a click still plays", m.player.song?.track.id == want[1] && m.pick == 1)
                m.remove(song: 0); await until(4) { !m.isEditing }; let less = await server(p.title); check("Remove from Playlist", less == Array(want.dropFirst()) && m.tracks.map(\.id) == less && m.pick == 0 && m.said?.text == "Removed from \(p.title)"); await still("removed"); m.said?.act(); await wait(100); await until(4) { !m.isEditing }; let back = await server(p.title); check("Undo puts it back in its place", back == want && m.tracks.map(\.id) == want && m.pick == 1)
                m.remove(song: 1); await until(4) { !m.isEditing }; check("taking out the one that's playing leaves none marked", m.pick == -1 && m.player.song?.track.id == want[1]); m.said?.act(); await wait(100); await until(4) { !m.isEditing }; check("and Undo marks it again", m.tracks.map(\.id) == want && m.pick == 1)
                m.remove(song: 2); m.move(song: 0, to: 2); m.remove(song: 1); await until(6) { !m.isEditing }; let fast = await server(p.title); check("three quick changes end up the same on both", fast == m.tracks.map(\.id) && fast.count == want.count - 2)
                await quietServer("nolists=1"); let was = m.tracks.map(\.id); m.remove(song: 0); await until(4) { !m.isEditing }; await wait(300); check("a server that says no: \(m.said?.text ?? "")", m.tracks.map(\.id) == was && m.said?.text == "Plex doesn't let you change this playlist"); await still("refused"); await quietServer("nolists=0")
                m.question = .rename(list(p.title)!); await wait(700); await still("rename"); await key(0, "a", .command); m.answer(m.question!, "Ünder & over", from: .zero); await until(4) { !m.isEditing }; await wait(500); check("renamed, and the page says so", list("Ünder & over")?.id == p.id && m.question == nil); let named = await server("Ünder & over"); check("in Plex too", named == was); await still("renamed")
                m.question = .delete(list("Ünder & over")!); await wait(500); await still("delete"); await key(53); check("Escape keeps it", m.question == nil && m.isOpen); m.question = .delete(list("Ünder & over")!); await wait(200); await key(36); await until(4) { !m.isOpen }; await wait(700); let gone = await told().lists["Ünder & over"]; check("Return deletes it, and the page closes", gone == nil && list("Ünder & over") == nil && !m.isOpen); await still("deleted"); check("the music plays on", m.player.song != nil); rest("end"); return NSApp.terminate(nil)
            }
            if only == "playlists" { return await partLists() }
            @_optimize(none) @MainActor func partUpdate() async {
                m.updates.start(); check("it looks for updates", m.updates.canCheck); check("and gets one ready", await until(20) { m.updates.isReady })
                m.updates.remind = { m.say(Notice(text: "An update is ready", button: "Restart") {}) }; m.updates.remind(); await wait(700); await still("reminder")
                SettingsWindow.show(m, quiet: true); let sw = SettingsWindow.open!; await until(5) { m.listed }; await wait(700); picture(sw, "\(mark)/settings.png")
                func press(_ c: UInt16) async { sw.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sw.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: c)!); await wait(80) }
                sw.keys.at = .popular; await press(125); check("down goes to Restart", sw.keys.at == .restart); picture(sw, "\(mark)/settings-ring.png")
                await press(125); check("then to Sign out", sw.keys.at == .out); await press(126); print("restarting"); fflush(stdout); await press(36); await wait(8000); check("Return restarts", false)
            }
            @_optimize(none) @MainActor func partSave() async {
                await until(25) { m.trouble == nil && m.lists.library.playlists.contains { !$0.yours && $0.title == "Recently Played" } }; w.setContentSize(NSSize(width: 1240, height: 860)); await wait(900)
                func list(_ n: String) -> Playlist? { m.lists.library.playlists.first { $0.title == n } }
                @MainActor func server(_ n: String) async -> [String] { (await told().lists[n] ?? []).map(String.init) }
                w.makeKeyAndOrderFront(nil); m.start([m.lists.record(list("New")!)]); await wait(900)
                m.showQueue(true); await wait(900); await still("queue"); let songs = m.queued; await click(v.queue.saveAt.x, v.queue.saveAt.y); check("Save as Playlist asks for a name", { if case .name(let l)? = m.question { l.map(\.id) == songs.map(\.id) } else { false } }()); await wait(300); await still("name"); await click(v.bounds.midX + 40, v.bounds.midY - 14); print("  typing goes to \(String(describing: w.firstResponder.map { type(of: $0) })), key window \(w.isKeyWindow)"); for (c, k) in zip("road trip", [15, 31, 0, 2, 49, 17, 15, 34, 35] as [UInt16]) { await key(k, String(c)) }; await still("typed"); let reel = Reel.start(w.windowNumber, "\(mark)-film", 3); await key(36); await until(4) { v.moment.gather != nil }; await wait(1400); await click(300, 300); await until(3) { v.moment.gather == nil }; await wait(300); await still("made"); check("made, with a way to it: \(m.said?.text ?? "")", m.said?.text == "Made road trip" && m.said?.button == "Open"); let road = await server("road trip"); check("Plex has the queue: \(road.count)", road == songs.map(\.id))
                if let s = m.said { let r = Over.place(s, v.bounds.size); await click(r.maxX - 40, r.midY) }; await wait(900); check("Open shows it", m.isOpen && m.shown?.title == "road trip"); await still("opened"); print("  row menu: \(right(.zero))")
                m.close(); await wait(800); m.go(to: .albums); await wait(600); let sh = v.pages.current.shelves[0], q = v.pages.current.convert(sh.rect(0), from: sh); let menu = sh.menu(for: NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: q.midX, y: v.bounds.height - q.midY), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)!; check("an album can be added: \(menu.items.map(\.title))", menu.items.last?.submenu?.items.first?.title == "New Playlist…" && menu.items.last!.submenu!.items.count > 3)
                await quietServer("busy=1"); m.make("Never", [m.picks(0)[0]], from: nil); await until(8) { m.said?.text == "That couldn't be saved" || m.said?.text == "Can't reach your Plex server" }; check("a server with trouble: \(m.said?.text ?? "")", list("Never") == nil && !m.making && v.moment.gather == nil); await quietServer("busy=0")
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "savelist" { return await partSave() }
            if only == "update" { return await partUpdate() }
            @_optimize(none) @MainActor func part25() async {
                await until(20) { m.lists.library.albums.count > 0 && m.trouble == nil }; await wait(2500); m.go(to: .albums); await wait(700); w.setContentSize(NSSize(width: 1240, height: 860)); await wait(500)
                let sort = m.sort
                m.openArtist("Charli xcx"); let p = v.pages.current as! ArtistPage, o = p.look.words, f = o.filter; await until(6) { p.look.settled && p.look.kind != nil }; await wait(900)
                let mine = m.lists.library.albums.filter { $0.artist == "Charli xcx" }, right = v.bounds.width * 0.95
                @MainActor func shown() -> [Album] { p.shelf.entries.map { $0.covers[0] } }
                check("it starts with the newest", o.sort == .year)
                p.scroll(to: 200); await wait(200); await click(right - 30, p.rowAt); check("sort opens its menu", o.isSorting(m)); await wait(300); await still("sort-menu")
                await click(right - 120, p.rowAt - 18 + 8 + 20); check("clicking Title sorts by title", o.sort == .title && !o.hasMenu(m)); await still("title")
                let bare = shown().map { $0.title.trimmingCharacters(in: .punctuationCharacters) }; check("in order", bare == bare.sorted { $0.localizedStandardCompare($1) == .orderedAscending } && p.shelf.stray == 0 && shown().count == mine.count)
                o.sort = .added; await wait(600); check("newly added", shown().map(\.added) == mine.map(\.added).sorted(by: >)); o.sort = .played; await wait(600); check("last played", shown().map { $0.played ?? 0 } == mine.map { $0.played ?? 0 }.sorted(by: >)); o.sort = .title; await wait(600)
                m.menu = .filter(f.id); await wait(900); check("the filter menu has room (\(Int(p.rowAt)))", p.rowAt < 160); await still("filter-menu")
                let d = f.decadeList[0].decade; f.toggle(decade: d); await wait(700); let row = p.rowAt; await still("filtered-open")
                check("a decade: \(f.left) of \(mine.count)", shown().count == f.left && shown().allSatisfy { Filter.decade($0) == d } && f.left == mine.filter { Filter.decade($0) == d }.count && p.shelf.stray == 0)
                await key(53); check("Escape closes only the menu", !o.hasMenu(m) && f.isOn && v.pages.isDeep); check("the row stays put", abs(p.rowAt - row) < 1); await still("filtered")
                check("Albums keeps its own order and filters", m.sort == sort && (v.pages.tabs[.albums] as? GridPage)?.filter?.isOn == false)
                let want = shown(); o.play(); await wait(700); check("Play plays only what's shown, in that order", m.player.song?.album == want.first && Set(m.queue.filter { !$0.mine }.map(\.album.id)).union([want[0].id]) == Set(want.map(\.id)))
                f.clear(); await wait(700); check("cleared, all are back", shown().count == mine.count && p.shelf.stray == 0); check("and still by title", o.sort == .title)
                if let g = f.genreList.first(where: { g in f.decadeList.contains { d in !mine.contains { $0.genres.contains(g.id) && Filter.decade($0) == d.decade } } }), let d = f.decadeList.first(where: { d in !mine.contains { $0.genres.contains(g.id) && Filter.decade($0) == d.decade } }) { f.toggle(genre: g.id); f.toggle(decade: d.decade); await wait(700); check("nothing matches", shown().isEmpty); await still("nothing"); await click(v.bounds.width / 2, p.rowAt + 18 + 60 + 24 + 16 + 18); check("Clear filters brings them back", shown().count == mine.count && !f.isOn) }
                m.back(); await wait(600); m.openArtist("Charli xcx"); await wait(900); check("opened again, it's newest first with no filters", (v.pages.current as! ArtistPage).look.words.sort == .year && !(v.pages.current as! ArtistPage).look.words.filter.isOn); m.back(); await wait(500)
                let few = Dictionary(grouping: m.lists.library.albums, by: \.artist).filter { $0.value.count == 2 }.keys.sorted()[0]; m.openArtist(few); await wait(2500); check("two records have no buttons", !(v.pages.current as! ArtistPage).look.words.sorts); await still("few"); m.back(); await wait(500)
                w.setContentSize(NSSize(width: 720, height: 560)); await wait(500); m.openArtist("Charli xcx"); let q = v.pages.current as! ArtistPage; await wait(1200); m.menu = .filter(q.look.words.filter.id); await wait(900); await still("narrow-filter"); q.look.words.filter.toggle(decade: d); q.look.words.filter.toggleLossless(); m.menu = nil; await wait(700); await still("narrow-filtered")
                rest("end"); return NSApp.terminate(nil)
            }
            if only == "artistsort" { return await part25() }
            @_optimize(none) @MainActor func part23() async {
                nonisolated struct Seen: Decodable, Sendable { struct Play: Decodable, Sendable { let track: String, at: Int, when: Int, ok: Bool }; struct In: Decodable, Sendable { let plays: [Play]? }; let MediaContainer: In }
                let base = ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]!, p = m.player
                func get(_ url: String) async -> [Seen.Play] { (try? JSONDecoder().decode(Seen.self, from: await URLSession.shared.data(for: URLRequest(url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData)).0))?.MediaContainer.plays ?? [] }
                let before = await get(base + "/plays").count
                @discardableResult func ask(_ path: String) async -> [Seen.Play] { Array(await get(base + path).dropFirst(before)) }
                @MainActor func plays(_ t: Track, _ n: Int, _ time: Double = 5) async -> [Seen.Play] { let end = CACurrentMediaTime() + time; while true { let l = await ask("/plays").filter { $0.track == t.id }; if l.count >= n || CACurrentMediaTime() > end { return l }; await wait(100) } }
                @MainActor func first() -> String? { if case .record(let r)? = v.pages.tabs[.home]?.shelves[0].entries.first?.go { r.id } else { nil } }
                /// Songs the stand-in file is long enough for.
                let l = m.lists.library.albums.filter { a in let t = m.songs(Lists.record(a)); return t.count > 3 && t.allSatisfy { (100_000...180_000).contains($0.ms) } }, a = l[0]
                @MainActor func to(_ part: Double) { p.seek(Double(p.song!.track.ms) / 1000 * part) }
                _ = await ask("/do?busy=0"); m.start([Lists.record(a)]); await wait(1200); let one = p.song!.track
                to(0.5); await wait(1500); m.toggle(); to(0.95); await wait(1200); var x = await ask("/plays").filter { $0.track == one.id }; check("half a song, or a jump while paused, doesn't count", x.isEmpty)
                to(0.89); m.toggle(); x = await plays(one, 1, 6); check("nine tenths of it does", x.count == 1 && x[0].ok); check("with the time it happened", x.first.map { abs($0.at - $0.when) < 3 } == true)
                to(0.92); await wait(1500); x = await ask("/plays").filter { $0.track == one.id }; check("and only once", x.count == 1)
                await ask("/do?busy=1"); m.skip(1); await wait(900); let two = p.song!.track; check("on to another song", two.id != one.id); to(0.905); await wait(2500); x = await ask("/plays").filter { $0.track == two.id }; check("a server that can't answer isn't told", x.isEmpty)
                let at = Date().timeIntervalSince1970; await wait(4000); await ask("/do?busy=0"); await m.update(); x = await plays(two, 1); check("it's told later, with the real time (\(x.first.map { $0.when - $0.at } ?? -1) s before)", x.count == 1 && x[0].ok && Double(x[0].at) <= at + 1 && x[0].when - x[0].at >= 3)
                await m.update(); x = await ask("/plays").filter { $0.track == two.id }; check("and not again", x.count == 1)
                let other = l.first { $0 != a && $0.id != first() }!, third = m.songs(Lists.record(other))[2]
                await ask("/do?played=\(third.id)&at=\(Int(Date().timeIntervalSince1970) + 5)"); await m.update()
                check("a song played on another device leads Home", first() == other.id); if case .record(let r)? = v.pages.tabs[.home]?.shelves[0].entries.first?.go { check("at the same song", r.start == 2) }
                await still("home"); return NSApp.terminate(nil)
            }
            if only == "plays" { return await part23() }
            @_optimize(none) @MainActor func part36() async {
                nonisolated struct Show: Decodable, Sendable { let track: String, state: String, at: Int, device: String? }
                nonisolated struct Seen: Decodable, Sendable { struct In: Decodable, Sendable { struct Play: Decodable, Sendable { let track: String }; let shows: [Show]?, on: [Show]?, plays: [Play]? }; let MediaContainer: In }
                let base = ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]!, p = m.player
                @discardableResult func ask(_ path: String) async -> Seen.In? { try? JSONDecoder().decode(Seen.self, from: await URLSession.shared.data(for: URLRequest(url: URL(string: base + path)!, cachePolicy: .reloadIgnoringLocalCacheData)).0).MediaContainer }
                func on() async -> Show? { await ask("/shows")?.on?.first }
                @MainActor func sees(_ time: Double = 3, _ f: (Show?) -> Bool) async -> Bool { let end = CACurrentMediaTime() + time; while CACurrentMediaTime() < end { if f(await on()) { return true }; await wait(50) }; return false }
                func count(_ t: Track) async -> Int { await ask("/plays")?.plays?.filter { $0.track == t.id }.count ?? -1 }
                _ = await ask("/do?busy=0&end=0")
                let a = m.lists.library.albums.first { a in let t = m.songs(Lists.record(a)); return t.count > 5 && t.allSatisfy { (100_000...180_000).contains($0.ms) } }!
                m.start([Lists.record(a)]); let one = p.song!.track, had = await count(one)
                check("playing shows up", await sees { $0?.track == one.id && $0?.state == "playing" && $0?.device == "Mac" })
                m.toggle(); check("so does pausing", await sees { $0?.state == "paused" })
                m.toggle(); check("and playing again", await sees { $0?.state == "playing" })
                p.seek(60); check("and a jump", await sees { ($0?.at ?? 0) >= 60_000 })
                let sent = await ask("/shows")?.shows?.count ?? 0; for i in 0..<20 { p.seek(Double(61 + i)); await ms(50) }; let extra = (await ask("/shows")?.shows?.count ?? 0) - sent; check("dragging sends \(extra) in a second", extra <= 2)
                await wait(11_500); check("it stays up to date", (await on()).map { abs(Double($0.at) / 1000 - p.seconds) < 11 && $0.at > 81_000 } == true)
                p.seek(Double(one.ms) / 1000 * 0.95); await wait(1500); check("a finished song counts once", await count(one) == had + 1)
                m.skip(1); let two = p.song!.track; check("the next one takes its place", await sees { $0?.track == two.id && $0?.state == "playing" })
                let l = (await ask("/shows")?.shows ?? []).suffix(2); check("after the last one stopped", l.map(\.state) == ["stopped", "playing"] && l.first?.track == one.id); check("and it still counts once", await count(one) == had + 1)
                for _ in 0..<3 { m.skip(1); await ms(30) }; let last = p.song!.track; check("skipping quickly ends on the right one", await sees { $0?.track == last.id })
                await ask("/do?end=1"); m.toggle(); m.toggle(); p.seek(30); check("stopped from the dashboard, the music pauses", await until(13) { !p.playing }); await ask("/do?end=0"); await wait(1500); check("and it's gone from there", await on() == nil)
                m.toggle(); check("until it's played again", await sees { $0?.track == last.id && $0?.state == "playing" })
                rest("end"); NSApp.terminate(nil)
            }
            if only == "live" { return await part36() }
            @_optimize(none) @MainActor func part21() async {
                var g = SystemRandomNumberGenerator()
                for gap in [0, 0, 0, 0, 5, 5, 25, 60, 120, 240] {
                    for _ in 0..<(gap < 100 ? 60 : 24) {
                        let s = v.pages.current.shelves.first { !$0.entries.isEmpty }
                        switch Int.random(in: 0..<25, using: &g) {
                        case 21, 22: _ = m.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: ["a", "e", "th", "k"].randomElement(using: &g)!, charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!)
                        case 23: m.pick(Int.random(in: 0..<6, using: &g), Bool.random(using: &g) ? [] : .shift)
                        case 24: m.endSearch()
                        case 16, 17: if let f = (v.pages.current as? GridPage)?.filter, !m.isOpen, let c = f.genreList.prefix(5).randomElement(using: &g) { f.toggle(genre: c.id) }
                        case 18: if let f = (v.pages.current as? GridPage)?.filter, !m.isOpen { Bool.random(using: &g) ? f.toggleLossless() : f.clear() }
                        case 19: if let f = (v.pages.current as? GridPage)?.filter { m.menu = m.menu == nil ? .filter(f.id) : nil }
                        case 10, 11: m.showQueue(!m.queueOpen)
                        case 12: if let s { m.enqueue(s, Int.random(in: 0..<min(12, s.entries.count), using: &g)) }
                        case 13: m.jump(Int.random(in: 0..<8, using: &g))
                        case 14: if let q = m.line.randomElement(using: &g), q != m.player.song { m.remove([q.id]) }; if Int.random(in: 0..<4, using: &g) == 0 { m.toggleSimilar() }
                        case 15: if let q = m.queue.first { m.move([q.id], to: 1) }; v.queue.choose(1); m.skip(Bool.random(using: &g) ? 1 : -1)
                        case 0, 1, 2: if let s, !m.isOpen { m.go(s, Int.random(in: 0..<min(12, s.entries.count), using: &g)) }
                        case 3, 4: m.close()
                        case 5: m.go(to: m.tabs.randomElement(using: &g)!)
                        case 6: m.step(Bool.random(using: &g) ? 1 : -1)
                        case 7: m.back()
                        case 8: m.isOpen ? m.play(Int.random(in: 0..<4, using: &g)) : m.openPlaying()
                        case 9: m.choose(m.pick + 1)
                        default: if let a = m.reading?.artist, m.isOpen { m.openArtist(a) }
                        }
                        if gap > 0 { await wait(gap) }
                    }
                    let t = CACurrentMediaTime()
                    while m.shown != nil, !m.isOpen, CACurrentMediaTime() - t < 4 { await wait(50) }
                    print("  settled in \(Int((CACurrentMediaTime() - t) * 1000)) ms")
                    await wait(800)
                    print("  queue \(m.queue.count), open \(m.queueOpen), search \(m.searching) hidden \(v.search.isHidden), out of place \(v.queue.stray) (\(v.queue.why)), tiles out of place \(v.pages.subviews.compactMap { ($0 as? GridPage)?.shelf.stray })"); m.showQueue(false); await wait(700)
                    if m.isOpen { print("  open: shown \(m.shown!.title), words \(m.reading?.title ?? "none"), hushed \(m.hushed), covers \(v.layerCount), page hidden \(v.pages.isHidden)"); m.close(); await wait(900) }
                    rest("after \(gap) ms presses")
                }
                await still("end"); return NSApp.terminate(nil)
            }
            @_optimize(none) @MainActor func part41() async {
                let base = ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]!
                struct Rated: Decodable { struct All: Decodable { struct One: Decodable, Equatable { let track: String, rating: Double }; let rates: [One] }; let MediaContainer: All }
                func rates() async -> [Rated.All.One] { (try? await URLSession.shared.data(from: URL(string: base + "/rates")!)).flatMap { try? JSONDecoder().decode(Rated.self, from: $0.0) }?.MediaContainer.rates ?? [] }
                func heard(_ t: Track, _ r: Double) async -> Bool { let end = CACurrentMediaTime() + 4; while CACurrentMediaTime() < end { if await rates().last == .init(track: t.id, rating: r) { return true }; await wait(60) }; return false }
                func tell(_ s: String) async { _ = try? await URLSession.shared.data(from: URL(string: base + "/do?" + s)!) }
                func heart() -> CGPoint { let p = RoomPlace(m.size); return CGPoint(x: p.margin + p.side - 11, y: p.top + p.side + 43) }
                func tiles() -> [Entry] { v.pages.current.shelves[0].entries }
                await until(12) { !m.isUpdating }
                let had = m.lists.liked?.count ?? 0
                check("songs with five stars are liked already", had > 5)
                m.go(to: .playlists); await ms(900)
                check("Liked Songs is first", tiles()[0].title == "Liked Songs" && tiles()[0].sub == Say.songs(had)); await still("playlists")
                m.order(.playlists, by: .title); await ms(700); check("in any order", tiles()[0].title == "Liked Songs"); m.order(.playlists, by: .played); await ms(700)

                m.go(to: .albums); await ms(700); open(2); await ms(900); m.play(); await ms(900)
                let one = m.player.song!.track, two = m.tracks[2]; check("this one isn't liked", !m.isLiked(one) && !m.isLiked(two)); await still("room-empty")
                await click(heart().x, heart().y); check("a click on the heart likes it", m.isLiked(one) && m.beat?.on == true); check("the server hears", await heard(one, 10)); await still("room-liked")
                m.likePlaying(); check("Command-L takes it back", !m.isLiked(one)); check("and the server hears that", await heard(one, -1))
                m.likePlaying(); check("and likes it again", m.isLiked(one)); check("which it hears too", await heard(one, 10))

                // The server is too busy, and it's kept until it isn't.
                await wait(1100); await tell("busy=1"); m.like(two); await wait(500); check("a like shows at once without the server", m.isLiked(two)); check("which hasn't heard", await rates().last?.track != two.id)
                await tell("busy=0"); await m.update(); check("it hears the next time", await heard(two, 10)); check("and both are still liked", m.isLiked(one) && m.isLiked(two))

                m.go(to: .playlists); await ms(900); check("the count has gone up by two", tiles()[0].sub == Say.songs(had + 2))
                open(0); await ms(1100); check("the newest is first", Array(m.tracks.prefix(2).map(\.id)) == [two.id, one.id]); check("on its own cover", m.face?.id == two.album); await still("liked")
                // A window in the background never sees the pointer, so the rows under it are drawn on their own.
                let fourth = m.tracks[3], paint = m.colours(m.face!)
                let rows = ImageRenderer(content: VStack(spacing: 0) {
                    ForEach([true, false], id: \.self) { likes in ForEach([false, true], id: \.self) { over in Row(track: fourth, number: 4, on: false, colours: paint, inLikes: likes, play: {}, add: { _ in }, radio: {}, over: over) } }
                }.frame(width: 540).padding(.leading, 40).padding(12).background(.black).environment(m))
                rows.scale = 2
                if let i = rows.cgImage { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(filePath: "\(mark)/rows.png")) }
                check("it opened from the first tile", v.pages.current.shelves[0].away == 0)
                m.play(); await ms(900); let gone = m.tracks[3]
                m.like(gone); await ms(500); check("one you stop liking stays in the list", m.tracks.count == had + 2 && m.tracks[3] == gone && m.lists.liked?.count == had + 1); await still("liked-gone")
                check("and keeps its date", m.liked(gone) != nil)
                let before = m.player.song?.track.id; m.play(5); await ms(700); check("a song below it is the one that plays", m.player.song?.track == m.tracks[5]); check("and its row lights up", m.pick == 5)
                m.enqueue(song: 6, next: true); check("the one you add is the one you pointed at", m.queue.first?.track == m.tracks[6])
                m.skip(-1); await ms(700); check("Previous is the one before it, on its own row", m.player.song?.track.id == before && m.tracks[m.pick].id == before)
                m.play(3); await ms(1200); check("the dimmed one plays from its album", m.player.song?.track.id == gone.id && m.player.song?.record.kind == .album); check("and Room goes along", m.shown == m.player.song?.record && m.isOpen)
                m.close(); await ms(1000); check("back on the page, with one fewer", !m.isOpen && tiles()[0].sub == Say.songs(had + 1)); await still("back")
                open(0); await ms(1000); check("and gone the next time", !m.tracks.contains(gone))

                for t in m.tracks where m.isLiked(t) { m.like(t) }; await ms(400)
                check("with none left there's no Liked Songs", m.lists.liked == nil); m.close(); await ms(1000)
                check("and no tile", !m.isOpen && tiles().first?.title != "Liked Songs"); check("nothing is out of place", v.pages.current.shelves[0].stray == 0)
                open(1); await ms(1000); m.like(one); await ms(400); check("a first like puts the tile back", tiles()[0].title == "Liked Songs"); check("and Room still belongs to its own", v.pages.current.shelves[0].away == 2)
                m.close(); await ms(1000); check("which gets its picture back", v.pages.current.shelves[0].away == nil && v.pages.current.shelves[0].stray == 0); await still("end")

                for c in "liked so" { NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: 0)!, atStart: false); await wait(40) }
                await ms(500); check("search finds it", m.hits.contains { $0.kind == .playlist && $0.source == "liked" }); await still("search")
                if let i = m.hits.firstIndex(where: { $0.source == "liked" }) { m.pick(i, []); await ms(1100); check("and opens it on its song's cover", m.shown?.id == "liked" && m.face?.id == one.album) }
                m.close(); await ms(900); m.go(to: .albums); await ms(900); let page = v.pages.current; page.scroll(to: page.paper.frame.height * 0.4); page.flashScrollers(); await ms(250)
                check("a long page has a scrollbar, partway down", page.verticalScroller.map { !$0.isHidden && abs($0.doubleValue - 0.4) < 0.03 && $0.knobProportion < 0.2 } == true); await still("scrollbar")
                NSApp.terminate(nil)
            }
            if only == "likes" { return await part41() }
            if only == "fast" { return await part21() }
            @_optimize(none) @MainActor func part22() async {
                m.go(to: .albums); await wait(600)
                @MainActor func flick(_ n: String, _ speed: CGFloat, up: Bool) async { await b.part(n) { for i in 0..<240 { v.pages.current.scroll(to: CGFloat(up ? 240 - i : i) * speed); await wait(8) } } }
                await flick("first time down", 24, up: false); await flick("back up", 24, up: true); await flick("down again", 24, up: false); await flick("very fast, new covers", 60, up: false); await flick("very fast, seen covers", 60, up: true)
                m.openArtist("Charli xcx"); await wait(2500); await flick("an artist, down", 6, up: false); await flick("an artist, back up", 6, up: true); await flick("an artist, down again", 6, up: false)
                return NSApp.terminate(nil)
            }
            if only == "scroll" { return await part22() }
            @_optimize(none) @MainActor func part42() async {
                @MainActor func press(_ c: String) { _ = m.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!) }
                watch()
                for round in 1...(Int(ProcessInfo.processInfo.environment["TINYTUNES_ROUNDS"] ?? "") ?? 3) {
                    m.go(to: .albums); await wait(900)
                    for i in 0..<6 {
                        await b.hold("\(round) open \(i)", 700) { open(i) }
                        if i == 0 { await b.hold("\(round) play", 700) { m.play() } }
                        await b.hold("\(round) close", 700) { m.close() }
                    }
                    await b.hold("\(round) smaller", 700) { m.zoom(-1) }; await b.hold("\(round) larger", 700) { m.zoom(1) }
                    for t in m.tabs { await b.hold("\(round) tab \(t)", 700) { m.go(to: t) } }
                    m.go(to: .collections); await wait(900); await b.hold("\(round) collection", 700) { open(0) }; await b.hold("\(round) back", 700) { m.back() }
                    m.go(to: .home); await wait(700); await b.hold("\(round) type", 700) { press("t") }; await b.hold("\(round) type more", 700) { press("h") }; await b.hold("\(round) end search", 700) { m.endSearch() }
                    await b.hold("\(round) queue", 700) { m.showQueue(true) }; await b.hold("\(round) queue away", 700) { m.showQueue(false) }
                    m.go(to: .playlists); await wait(900)
                    if let s = (v.pages.current as? GridPage)?.picking {
                        for i in 0..<5 { await b.hold("add \(i)", 500) { s.add(s.left[0]) } }
                        for c in "Sun" { await b.hold("name \(c)", 300) { s.name.append(c) } }
                        await b.hold("make", 2500) { m.make(s.name, s.chosen, from: StarterPlace(size: v.bounds.size, top: 150, margin: 62, phone: false, extra: 0).box) }
                    }
                }
                NSApp.terminate(nil)
            }
            if only == "hitch" { return await part42() }
            /// Downloads, being offline and coming back, against the stand-in server.
            @_optimize(none) @MainActor func part44() async {
                // Pictures take long enough to hide what's really late, so the times come from a run without them.
                let quick = ProcessInfo.processInfo.environment["TINYTUNES_SCENES"] == "none"
                @MainActor func still(_ n: String) async { if !quick { picture(w, "\(mark)/\(n).png") }; await wait(100) }
                let d = m.downloads, server = ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]!
                @MainActor func tell(_ q: String) async { _ = try? await URLSession.shared.data(from: URL(string: "\(server)/do?\(q)")!) }
                @MainActor func rail(_ n: String) -> Shelf? { v.pages.current.shelves.first { !$0.entries.isEmpty && $0.name == n } }
                @MainActor func titles(_ l: [Portable.Keeping]) -> [String] { l.map(\.name) }
                @MainActor func press(_ c: String) { _ = m.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!) }
                m.player.volume = 0; m.staysOffline = false; d.clear(); await tell("slow=1"); await until(5) { !m.isEmptyLibrary }; await wait(800)
                check("no Downloaded row with nothing downloaded", rail(Say.downloaded) == nil)
                let few = m.lists.library.albums.filter { $0.tracks > 5 && $0.tracks < 9 }, one = Lists.record(few[0]), two = Lists.record(few[1]), three = Lists.record(few[2])
                m.start([one]); await wait(300); if m.player.playing { m.toggle() }
                m.go(to: .albums); await wait(700)
                let g = v.pages.current.shelves[0], at = g.entries.firstIndex { $0.go == .record(one) }!
                _ = v.pages.current.reveal(g, at); m.go(g, at); await wait(900); await still("album")
                check("nothing chosen yet", d.state(one) == .none && titles(m.keeping(one)) == [Say.download])
                b.gaps = []; d.keep(one); await until(4) { if case .going(let n, _) = d.state(one) { n > 1 } else { false } }; await still("going")
                check("its menu stops it", titles(m.keeping(one)) == [Say.stopDownloading])
                check("all of it arrives", await until(40) { d.state(one) == .done }); await wait(350); await still("landed"); await wait(2400); await still("done")
                print("  while downloading: late \(b.gaps.filter { $0 > b.due * 1.5 }.map { Int($0) })")
                let songs = m.songs(one); check("each song is on this Mac", songs.allSatisfy { d.file($0).map { FileManager.default.fileExists(atPath: $0.path) } == true }); check("its menu removes it", titles(m.keeping(one)) == [Say.removeDownload])
                m.close(); await wait(700); m.go(to: .home); await wait(700); b.gaps = []
                check("Home has it", rail(Say.downloaded)?.entries.map(\.go) == [.record(one)]); await still("home")
                // Drawn by the row itself, so a title that's there but can't be seen counts as missing.
                @MainActor func titled(_ n: String) -> Int {
                    guard let r = rail(n)?.enclosingScrollView, let l = r.superview?.subviews.first(where: { $0 !== r && !$0.isHidden && $0.frame.height == 34 && abs($0.frame.maxY - r.frame.minY + 4) < 1 }), let i = l.bitmapImageRepForCachingDisplay(in: l.bounds) else { return -1 }
                    l.cacheDisplay(in: l.bounds, to: i)
                    return stride(from: 0, to: i.pixelsWide, by: 2).reduce(0) { a, x in a + (0..<i.pixelsHigh).count { (i.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 } }
                }
                let marks = [Say.pickUpAgain, Say.downloaded, Say.newlyAdded].map(titled); check("every row's name shows (\(marks))", marks.allSatisfy { $0 > 100 })
                d.keep(two); await wait(150); await still("home-new"); check("the newest is first", rail(Say.downloaded)?.entries.map(\.go) == [.record(two), .record(one)])
                await until(10) { d.progress(two) > 0.4 }; await still("home-half"); print("  words \(m.arriving(.record(two)))")
                let single = m.songs(three)[1]; d.keep(single); await wait(500); await still("home-songs"); check("a single song has a tile", rail(Say.downloaded)?.entries.first?.go == .collection(.picked))
                await until(40) { d.state(two) == .done && d.mark(single) == .here }; await wait(800); await still("home-done"); print("  Home while downloading: late \(b.gaps.filter { $0 > b.due * 1.5 }.map { Int($0) })")
                check("every tile is where it belongs", v.pages.current.shelves.allSatisfy { $0.stray == 0 })
                let before = v.pages.current.shelves.filter { !$0.entries.isEmpty }.count
                b.gaps = []; m.staysOffline = true; await wait(130); await still("offline-moving"); await wait(Int(900 * slow)); await still("offline")
                print("  going offline: late \(b.gaps.filter { $0 > b.due * 1.5 }.map { Int($0) }), rows \(before) to \(v.pages.current.shelves.filter { !$0.entries.isEmpty }.count)")
                check("Newly added has gone", rail(Say.newlyAdded) == nil); check("only what's here shows on Home", v.pages.current.shelves.allSatisfy { $0.entries.allSatisfy { m.can($0.go) } })
                check("nothing strays", v.pages.current.shelves.allSatisfy { $0.stray == 0 })
                v.pages.current.shelves.forEach { $0.selected = nil }; m.play(); await wait(600); check("Play on Home finds something that's here", m.player.song.map { m.canPlay($0.track) } == true); if m.player.playing { m.toggle() }; if m.isOpen { m.close(); await wait(600) }
                m.go(to: .albums); await wait(800); check("Albums has only those three", v.pages.current.shelves[0].entries.count == 3); await still("offline-albums")
                for t in m.tabs where t != .home && t != .albums { m.go(to: t); await wait(800); await still("offline-\(t)"); print("  \(t): \(v.pages.current.shelves[0].entries.count)") }
                m.go(to: .albums); await wait(700); let s3 = v.pages.current.shelves[0], i3 = s3.entries.firstIndex { $0.go == .record(three) }!
                open(i3); await wait(900); await still("offline-album"); check("a song that isn't here won't play", !m.canPlay(m.songs(three)[0]) && m.canPlay(single))
                let was = m.player.song?.track.id; m.play(0); await wait(400); check("pressing it changes nothing", m.player.song?.track.id == was)
                m.play(1); await wait(900); check("the one that's here plays", m.player.song?.track.id == single.id); if m.player.playing { m.toggle() }; m.close(); await wait(600)
                m.showQueue(true); await wait(700); await still("offline-queue"); m.showQueue(false); await wait(500)
                m.go(to: .artists); await wait(700); if !v.pages.current.shelves[0].entries.isEmpty { open(0); await wait(1200); await still("offline-artist"); m.back(); await wait(500) }
                for c in "a" { press(String(c)) }; await wait(500); await still("offline-search"); check("search finds only what's here", !m.hits.isEmpty && m.hits.count < 40); m.endSearch(); await wait(400)
                m.go(to: .home); await wait(700); let r = rail(Say.downloaded)!; m.go(r, 0); await wait(800); await still("songs"); check("the Songs page opens", v.pages.current is SongsPage)
                m.back(); await wait(700); m.staysOffline = false; await wait(1000); check("Newly added is back, with its name", titled(Say.newlyAdded) > 100); await still("online")
                m.pretend(.none); check("losing the connection counts too", await until(12) { m.offline && !m.staysOffline }); await wait(600); await still("no-connection"); m.pretend(.wifi); await until(3) { !m.offline }
                SettingsWindow.show(m, quiet: true); await wait(900); let sw = SettingsWindow.open!; picture(sw, "\(mark)/settings.png"); check("Settings knows how much", sw.keys.used > 0); sw.keys.clearing = true; await wait(500); picture(sw, "\(mark)/settings-ask.png")
                sw.keys.clear(m); await wait(500); picture(sw, "\(mark)/settings-none.png"); check("Remove all removes all", d.bytes == 0 && d.wants.isEmpty && rail(Say.downloaded) == nil); sw.close(); await wait(500); await still("home-none")
                check("and every file", songs.allSatisfy { d.file($0) == nil }); check("nothing strays after", v.pages.current.shelves.allSatisfy { $0.stray == 0 })
                m.staysOffline = true; await wait(800); await still("offline-nothing"); m.staysOffline = false; await wait(600)
                await tell("noparts=1"); d.keep(three); check("a song that won't come says so", await until(20) { d.state(three) == .stuck }); await tell("noparts=0"); d.retry(); check("trying again works", await until(40) { d.state(three) == .done })
                let pl = m.lists.library.playlists.first { $0.count > 3 && $0.count < 30 }.map { m.lists.record($0) }; await tell("slow=0"); if let pl { d.keep(pl); check("a playlist comes too", await until(40) { d.state(pl) == .done }) }
                d.clear(); await wait(400); NSApp.terminate(nil)
            }
            if only == "downloads" { return await part44() }
            /// Real clicks on the download buttons, a downloaded radio, and quitting part of the way through. Run it a second time to see the rest arrive.
            @_optimize(none) @MainActor func part45() async {
                let d = m.downloads, server = ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"]!
                @MainActor func tell(_ q: String) async { _ = try? await URLSession.shared.data(from: URL(string: "\(server)/do?\(q)")!) }
                m.player.volume = 0; await until(5) { !m.isEmptyLibrary }; await wait(600)
                let l = m.lists.library.albums, few = l.filter { $0.tracks > 5 && $0.tracks < 9 }, one = Lists.record(few[0]), long = Lists.record(l.first { $0.tracks > 14 && $0.tracks < 20 }!)
                if d.state(long) != .none {
                    print("  back with \(Int(d.progress(long) * 100))%, \(d.state(long))"); check("the rest arrives after opening the app again", await until(40) { d.state(long) == .done })
                    check("the radio is still here", m.saved.contains { if case .artist = $0.go { true } else { false } }); d.clear(); await wait(400); return NSApp.terminate(nil)
                }
                await tell("slow=1"); m.go(to: .albums); await wait(700); let g = v.pages.current.shelves[0], at = g.entries.firstIndex { $0.go == .record(one) }!
                _ = v.pages.current.reveal(g, at); m.go(g, at); await wait(900); await click(967, 162); check("clicking Download starts it", d.state(one) != .none); await until(30) { d.state(one) == .done }; m.close(); await wait(600)
                m.go(to: .home); await wait(800); await still("before")
                await tell("slow=0"); let artist = few[0].artist; m.download(radio: artist, shown: true); check("a radio comes too", await until(50) { d.state(radio: artist) == .done }); await wait(500); await still("radio")
                m.staysOffline = true; await wait(600); m.startRadio(artist); await wait(700); check("and plays offline", m.player.song.map { m.canPlay($0.track) } == true); if m.player.playing { m.toggle() }; m.staysOffline = false
                await tell("slow=1"); d.keep(long); await until(20) { d.progress(long) > 0.3 }; print("  quitting at \(Int(d.progress(long) * 100))%"); NSApp.terminate(nil)
            }
            if only == "downloads-by-hand" { return await part45() }
            /// What VoiceOver would find on each screen, read the way it reads it.
            @_optimize(none) @MainActor func part43() async {
                setvbuf(stdout, nil, _IOLBF, 0)
                announced = { print("   said: \($0)") }
                func keys(_ c: UInt16) async { _ = m.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: c)!); await wait(400) }
                func tell(_ name: String) async {
                    let l = Heard.all()
                    print("== \(name): \(l.count)"); l.forEach { print($0) }
                }
                m.go(to: .home); await wait(900); await tell("home")
                for t in m.tabs where t != .home { m.go(to: t); await wait(900); await tell("\(t)") }
                m.go(to: .albums); await wait(900)
                let grid = v.pages.current.shelves[0], end = grid.entries.count - 1
                check("the last album can be reached", Heard.reach(grid.entries[end].spoken)); await wait(500); check("which scrolls to it", grid.selected == end && v.pages.current.contentView.bounds.minY > 100)
                check("and pressed", Heard.press(grid.entries[end].spoken)); await wait(900); check("which opens it", m.isOpen); m.step(-1); await wait(600); m.close(); await wait(800); m.enqueue(grid, 5); await wait(300)
                await keys(125); await keys(124); m.menu = .sort; await wait(500); await tell("sort"); m.menu = nil
                await wait(400); open(0); await wait(900); await tell("album"); m.play(); await wait(900); await tell("album playing")
                m.showQueue(true); await wait(700); await tell("queue"); let q = m.queue.map(\.id); check("a song moves down", Heard.act(m.queue[0].track.title, Say.moveDown)); await wait(400); check("in the queue", m.queue.map(\.id).first == q[1]); m.showQueue(false); await wait(500); m.close(); await wait(800); await tell("closed")
                _ = m.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "t", charactersIgnoringModifiers: "t", isARepeat: false, keyCode: 200)!)
                await wait(600); await tell("search"); await keys(125); m.endSearch(); m.question = .name(m.queued); await wait(500); await tell("a question"); m.question = nil; await wait(400)
                m.speakers.show(true); await wait(700); await tell("speakers"); m.speakers.show(false); await wait(400)
                if !m.tabs.contains(.collections) { m.go(to: .collections); await wait(900); await tell("collections") }
                open(0); await wait(900); await tell("a collection"); m.back(); await wait(600)
                m.go(to: .artists); await wait(900); open(0); await wait(1200); await tell("an artist")
                SettingsWindow.show(m, quiet: true); await wait(900); await tell("settings")
                NSApp.terminate(nil)
            }
            if only == "voice" { return await part43() }
            m.go(to: .albums); await wait(600)
            await b.part("open and close") { for i in 0..<6 { open(i); await wait(650); m.close(); await wait(650) } }; said("open")
            await b.part("step") { open(6); await wait(650); answers = []; for _ in 0..<10 { timed { m.step(1) }; await wait(450) } }; said("step")
            await b.part("fast step") { for _ in 0..<30 { timed { m.step(1) }; await wait(70) }; await wait(900) }; said("fast step")
            m.play(); await wait(1200)
            await b.part("skip songs") { for _ in 0..<4 { m.skip(1); await wait(600) } }
            m.close(); await wait(800); rest("closed")
            await b.part("tabs") { for _ in 0..<3 { for t in m.tabs { timed { m.go(to: t) }; await wait(350) } } }; said("tab")
            m.go(to: .collections); await wait(400)
            await b.part("collections") { for i in [3, 8, 12, 15] { open(i); await wait(700); m.back(); await wait(700) } }; said("collection")
            m.go(to: .playlists); await wait(400)
            await b.part("playlists") { for i in 0..<4 { open(i); await wait(650); m.close(); await wait(650) } }; said("playlist")
            m.go(to: .albums); await wait(400)
            await b.part("scroll, normal flick") { for i in 0..<240 { v.pages.current.scroll(to: CGFloat(i) * 24); await wait(8) } }
            await b.part("scroll, very fast") { for i in 0..<200 { v.pages.current.scroll(to: CGFloat(i) * 60); await wait(8) } }
            print("song starts, ms: \(m.player.startTimes.map { Int($0) })")
            NSApp.terminate(nil)
    }

    /// The window as it looks on screen. An app may always picture its own windows.
    private static func picture(_ w: NSWindow, _ path: String) {
        // Only the words and buttons at the top of the page, for when the screen is locked.
        if ProcessInfo.processInfo.environment["TINYTUNES_DRAWN"] != nil, let v = w.contentView as? StageView {
            if let l = (v.pages.current as? ArtistPage)?.layer, let c = CGContext(data: nil, width: Int(l.bounds.width), height: Int(l.bounds.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                if l.contentsAreFlipped() { c.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: l.bounds.height)) }
                l.render(in: c)
                if let i = c.makeImage() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(filePath: path)) }
                return
            }
            let model = v.pages.current.model
            if model.isOpen, model.face != nil {
                let r = ImageRenderer(content: Words(place: RoomPlace(v.bounds.size)).environment(model).frame(width: v.bounds.width, height: v.bounds.height, alignment: .topLeading).background(Color(red: 0.45, green: 0.1, blue: 0.12)).overlay(alignment: .topLeading) { let c = RoomPlace(v.bounds.size).cover; Color.gray.frame(width: c.width, height: c.height).offset(x: c.minX, y: c.minY) }.overlay(alignment: .bottom) { Capsule().fill(.black.opacity(0.5)).frame(width: 340, height: 58).padding(.bottom, 16) })
                r.scale = 2
                if let i = r.cgImage { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(filePath: path)) }
                return
            }
            let h = v.pages.current.head!, r = ImageRenderer(content: h.rootView.frame(width: h.frame.width, height: min(h.frame.height, v.bounds.height)).background(.black))
            r.scale = 2
            if let i = r.cgImage { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(filePath: path)) }
            if let f = (v.pages.current as? GridPage)?.filter, f.isOn {
                let p = ImageRenderer(content: Chosen(filter: f).row.padding(20).background(.black))
                p.scale = 2
                if let i = p.cgImage { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(filePath: path.replacing(".png", with: "-pills.png"))) }
            }
            return
        }
        typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let i = unsafeBitCast(f, to: Shot.self)(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() else { return print("no picture") }
        try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }
}

private nonisolated enum Reel {
    /// A film of the window in full detail, as it happens.
    static func movie(_ window: Int, _ path: String, _ secs: Double) -> Task<Void, Never> {
        Task.detached(priority: .high) {
            typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
            let shot = unsafeBitCast(f, to: Shot.self), look = { @Sendable in shot(.null, 8, UInt32(window), 1 | 8)?.takeRetainedValue() }
            guard let one = look(), let out = try? AVAssetWriter(url: URL(filePath: path), fileType: .mov) else { return }
            let (w, h) = (one.width & ~1, one.height & ~1)
            nonisolated(unsafe) let track = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 40_000_000]])
            track.expectsMediaDataInRealTime = true
            nonisolated(unsafe) let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: track, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
            out.add(track)
            guard out.startWriting() else { return print("no film: \(String(describing: out.error))") }
            out.startSession(atSourceTime: .zero)
            // Taking the picture and writing it each take most of a frame, so they overlap.
            nonisolated(unsafe) var n = 0
            let writing = DispatchQueue(label: "film", qos: .userInitiated), room = DispatchSemaphore(value: 6), from = CACurrentMediaTime()
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Thread.detachNewThread {
                    while CACurrentMediaTime() - from < secs {
                        let t = CACurrentMediaTime()
                        if let i = look() {
                            room.wait()
                            writing.async {
                                defer { room.signal() }
                                var b: CVPixelBuffer?
                                guard track.isReadyForMoreMediaData, let pool = frames.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b) == kCVReturnSuccess, let b else { return }
                                CVPixelBufferLockBaseAddress(b, [])
                                let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: i.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                                c?.setBlendMode(.copy)
                                c?.interpolationQuality = .none
                                c?.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
                                CVPixelBufferUnlockBaseAddress(b, [])
                                if frames.append(b, withPresentationTime: CMTime(seconds: t - from, preferredTimescale: 6000)) { n += 1 }
                            }
                        }
                        let left = 1.0 / 60 - (CACurrentMediaTime() - t)
                        if left > 0 { Thread.sleep(forTimeInterval: left) }
                    }
                    writing.async { done.resume() }
                }
            }
            track.markAsFinished()
            await out.finishWriting()
            print("  \(n) frames in \(secs) s")
        }
    }

    static func start(_ window: Int, _ path: String, _ secs: Double) -> Task<Void, Never> {
        Task.detached(priority: .high) {
            // With the display off, each picture takes seconds.
            if ProcessInfo.processInfo.environment["TINYTUNES_DRAWN"] != nil { try? await Task.sleep(for: .seconds(secs)); return }
            typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
            let shot = unsafeBitCast(f, to: Shot.self), from = CACurrentMediaTime()
            var all: [(Int, CGImage)] = []
            while CACurrentMediaTime() - from < secs {
                let t = CACurrentMediaTime()
                if let i = shot(.null, 8, UInt32(window), 1 | 16)?.takeRetainedValue(), let c = CGContext(data: nil, width: i.width / 2, height: i.height / 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                    // Drawn now, because a picture that is only kept shows whatever is there when it is read.
                    c.draw(i, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
                    c.makeImage().map { all.append((Int((t - from) * 1000), $0)) }
                }
                let left = 0.016 - (CACurrentMediaTime() - t)
                if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            }
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            for (t, i) in all { try? NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: URL(filePath: "\(path)/\(String(format: "%04d", t)).jpg")) }
        }
    }
}

/// The window as VoiceOver gets it: role, name, value, state and actions, in order.
private nonisolated enum Heard {
    /// An app that isn't in front can list itself as its own child, so this starts at the windows.
    private static var windows: [AXUIElement] { Heard.get(AXUIElementCreateApplication(getpid()), "AXWindows") as? [AXUIElement] ?? [] }
    static func all() -> [String] {
        var out: [String] = []
        for w in windows { walk(w, 0, &out) }
        return out
    }
    static func reach(_ n: String) -> Bool { find(n).map { AXUIElementSetAttributeValue($0, "AXFocused" as CFString, kCFBooleanTrue) == .success } ?? false }
    static func press(_ n: String) -> Bool { find(n).map { AXUIElementPerformAction($0, "AXPress" as CFString) == .success } ?? false }
    static func act(_ n: String, _ name: String) -> Bool {
        guard let e = find(n) else { return false }
        var l: CFArray?
        AXUIElementCopyActionNames(e, &l)
        return (l as? [String] ?? []).first { $0.contains("Name:\(name)\n") }.map { AXUIElementPerformAction(e, $0 as CFString) == .success } ?? false
    }
    /// The last with this name, because an album's songs come before the queue's.
    private static func find(_ n: String) -> AXUIElement? { windows.lazy.compactMap { find(n, in: $0) }.first }
    private static func find(_ n: String, in e: AXUIElement) -> AXUIElement? {
        for c in (get(e, "AXChildren") as? [AXUIElement] ?? []).reversed() { if let f = find(n, in: c) { return f } }
        return (get(e, "AXDescription") as? String)?.hasPrefix(n) == true ? e : nil
    }
    private static func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
        var v: CFTypeRef?
        let r = AXUIElementCopyAttributeValue(e, k as CFString, &v)
        if r != .success, k == "AXRole" { return "refused \(r.rawValue)" as CFString }
        return v
    }
    private static func walk(_ e: AXUIElement, _ deep: Int, _ out: inout [String]) {
        let role = get(e, "AXRole") as? String ?? "?"
        if role == "AXMenuBar" || deep > 30 { return }
        var said = [role.replacingOccurrences(of: "AX", with: "")]
        for k in ["AXTitle", "AXDescription", "AXValue", "AXValueDescription", "AXHelp"] { if let v = get(e, k), !"\(v)".isEmpty { said.append("\(k.dropFirst(2)): \(v)") } }
        if get(e, "AXSelected") as? Bool == true { said.append("selected") }
        if get(e, "AXEnabled") as? Bool == false { said.append("off") }
        var names: CFArray?
        AXUIElementCopyActionNames(e, &names)
        let acts = (names as? [String] ?? []).map { $0.replacingOccurrences(of: "\n", with: " ") }
        if !acts.isEmpty { said.append("(\(acts.joined(separator: ", ")))") }
        out.append(String(repeating: "  ", count: deep) + said.joined(separator: " | "))
        for c in get(e, "AXChildren") as? [AXUIElement] ?? [] { walk(c, deep + 1, &out) }
    }
}
