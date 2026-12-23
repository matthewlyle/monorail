import AppKit

/// A menu row that runs something.
final class Choice: NSObject {
    private let act: () -> Void
    private init(_ act: @escaping () -> Void) { self.act = act }
    @objc private func run() { act() }

    static func item(_ title: String, _ act: @escaping () -> Void) -> NSMenuItem {
        let c = Choice(act), i = NSMenuItem(title: title, action: #selector(run), keyEquivalent: "")
        i.target = c
        i.representedObject = c
        return i
    }
}

/// One dark shape. Closed, it's the button in the corner, with just an icon. Open, it's a list of songs: the last few played, the one playing, what's next, then a radio or something similar.
final class QueueView: NSView {
    private enum Part { case played, now, next, after }
    /// A song's place in the list.
    private struct Line { let song: Queued, part: Part, y, height: CGFloat, head: Bool }
    /// Songs in a row from one album share a cover, which stays in view while they scroll past.
    private struct Run { let id: Int, album: Album, part: Part, y: CGFloat; var end: CGFloat, songs: [Int] }
    private enum Spot: Equatable { case song(Int), cover(Int), refresh, similar, close, none }

    private final class Row {
        let box = CALayer(), title = words(16, .semibold, .white), sub = words(14, .regular, dimmed), time = words(15, .regular, dimmed)
        init(_ q: Queued) {
            box.anchorPoint = .zero
            title.string = q.track.title
            sub.string = q.artist
            time.alignmentMode = .right
            for l in [title, sub, time] { box.addSublayer(l) }
        }
        func lay(_ l: Line, _ width: CGFloat, _ when: String) {
            box.bounds = CGRect(x: 0, y: 0, width: width, height: l.height)
            title.frame = CGRect(x: QueueView.wordsX, y: 8, width: max(0, width - QueueView.wordsX - 92), height: 21)
            sub.frame = CGRect(x: QueueView.wordsX, y: 29, width: max(0, width - QueueView.wordsX - 92), height: 19)
            sub.isHidden = !l.head
            time.frame = CGRect(x: width - 88, y: l.height / 2 - 10, width: 76, height: 20)
            if time.string as? String != when { time.string = when }
        }
    }
    private static let dimmed = NSColor(white: 0.67, alpha: 1), side: CGFloat = 48, wordsX: CGFloat = 74, inset: CGFloat = 14, edge: CGFloat = 12, foot: CGFloat = 40
    /// A radio's songs are what you asked for, so they aren't dimmed.
    private func strength(_ p: Part) -> Float { p == .played || p == .after && model.radio == nil ? 0.45 : 1 }

    private let model: Model
    private let shape = CALayer(), list = CALayer(), rail = CALayer(), mark = CALayer(), over = CALayer(), cross = CALayer(), glow = CALayer(), top = CAGradientLayer(), low = CAGradientLayer()
    private let head = words(28, .bold, .white), until = words(16, .regular, dimmed), empty = words(16, .regular, dimmed)
    private let similar = CALayer(), knob = CALayer(), then = words(15, .regular, dimmed), again = CALayer(), waves = CALayer()
    private let icon = CALayer()
    private var lines: [Line] = [], runs: [Run] = [], heading: CGFloat?, tall: CGFloat = 0, rest: CGFloat = 0
    private var rows: [Int: Row] = [:], covers: [Int: CoverBox] = [:]
    private var motion = Motion(), turn = 0, moving = false, scroll: CGFloat = 0
    private var open = false { didSet { quietly { shine() } } }
    private var dipped: CALayer?
    private var press: (spot: Spot, at: CGPoint, ids: Set<Int>, from: [Int: CGFloat], cover: Int?, scroll: CGFloat, moved: Bool)?
    private var pointer = CGPoint.zero, creep: Timer?
    private var clock: Timer?
    /// Songs and covers that are turning over to make way for new ones.
    private var leaving: [CALayer] = []
    /// Keeps the list where it is when a refresh makes it shorter, so the refresh button stays under the pointer.
    private var hold: CGFloat = 0
    private var laid = CGSize.zero, barred = false
    private var held: Int?, group: Set<Int> = []

    init(model: Model) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        for l in [shape, list, rail, mark, over] { l.anchorPoint = .zero }
        shape.masksToBounds = true
        shape.cornerCurve = .continuous
        list.masksToBounds = true
        head.string = "Up next"
        empty.isWrapped = true
        then.string = "Similar"
        similar.cornerRadius = 11
        knob.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
        knob.cornerRadius = 9
        similar.addSublayer(knob)
        for l in [mark, over] { l.cornerRadius = 10; l.cornerCurve = .continuous }
        mark.backgroundColor = CGColor(gray: 1, alpha: 0.14)
        over.backgroundColor = CGColor(gray: 1, alpha: 0.07)
        over.isHidden = true
        for (l, name, size, colour) in [(cross, "xmark", 15, Self.dimmed), (again, "arrow.clockwise", 15, Self.dimmed), (waves, "dot.radiowaves.left.and.right", 14, Self.dimmed), (icon, "list.bullet", 16, .white)] as [(CALayer, String, CGFloat, NSColor)] {
            l.contents = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: [colour])))
            l.contentsGravity = .center
            l.contentsScale = 2
        }
        for l in [over, mark, then, waves, again, similar] { rail.addSublayer(l) }
        for l in [rail, top, low] { list.addSublayer(l) }
        for l in [list, head, until, empty, cross, icon] { shape.addSublayer(l) }
        glow.backgroundColor = CGColor(gray: 1, alpha: 0.12)
        glow.isHidden = true
        shape.insertSublayer(glow, below: list)
        for l in texts { l.opacity = 0 }
        icon.frame = CGRect(x: 0, y: 0, width: 36, height: 36)
        layer!.addSublayer(shape)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Places

    private var place: RoomPlace { RoomPlace(bounds.size) }
    private var panel: CGRect {
        // As tall as its songs, but never a small box, and never so tall that it meets the bar.
        let list = lines.isEmpty ? 44 : tall - rest, most = min(bounds.height - 98, max(420, bounds.height * 0.86)).rounded(), least = lines.isEmpty ? 0 : min(most, max(380, bounds.height * 0.62)).rounded(), w = min(400, bounds.width - 24)
        return CGRect(x: bounds.width - 12 - w, y: 12, width: w, height: max(least, min(most, 96 + Self.inset + list + Self.foot)))
    }
    private var next: Queued? { model.queue.first ?? model.after.first }
    var button: CGRect { CGRect(x: bounds.width - 48, y: 12, width: 36, height: 36) }
    /// The visible part of the list, inside the open shape.
    private var port: CGRect { CGRect(x: 0, y: 96, width: panel.width, height: max(0, panel.height - 96)) }
    private var wide: CGFloat { panel.width - Self.edge * 2 }
    /// The switch, in the list, on the line that introduces the similar songs.
    private var similarPlace: CGRect { CGRect(x: Self.edge + wide - 12 - 38, y: (heading ?? 0) + 11, width: 38, height: 22) }
    /// What the line above the songs that follow says.
    private var title: String { model.radio.map { "\($0.name) radio" } ?? "Similar" }
    private var crossPlace: CGRect { CGRect(x: panel.width - 50, y: 10, width: 40, height: 40) }
    private var texts: [CALayer] { [list, head, until, empty, cross] }
    private var limit: CGFloat { max(rest, hold, tall + Self.foot + Self.inset - port.height) }

    /// Works out where every song goes.
    private func plan() {
        lines = []
        runs = []
        heading = nil
        rest = 0
        var y: CGFloat = 0
        let now = model.player.song
        // What was just played from this same album needs no cover of its own: the playing song has it, right below.
        let own = now.map { n in model.played.reversed().prefix { $0.album.id == n.album.id }.count } ?? 0
        func put(_ q: Queued, _ p: Part, joins: Bool, plain: Bool = false) {
            let same = joins && runs.last?.album.id == q.album.id, h: CGFloat = same || plain ? 36 : 56
            if !same, !plain, !lines.isEmpty, p == .after ? lines.last?.part == p && model.radio == nil : true { y += lines.last!.height == 36 && lines.last!.part == .played ? 6 : 14 }
            lines.append(Line(song: q, part: p, y: y, height: h, head: h == 56))
            if h == 56 { runs.append(Run(id: q.id, album: q.album, part: p, y: y, end: y + h, songs: [q.id])) } else if same {
                runs[runs.count - 1].end = y + h
                runs[runs.count - 1].songs.append(q.id)
            }
            y += h
        }
        for (i, q) in model.played.enumerated() {
            // The last one starts afresh, so it has its cover when the list opens.
            put(q, .played, joins: i > 0 && i < model.played.count - 1, plain: i >= model.played.count - own)
            rest = lines.last!.y
        }
        if let now { put(now, .now, joins: false) }
        for q in model.queue { put(q, .next, joins: runs.last.map { $0.part == .now || $0.part == .next } ?? false) }
        // The line stays when it's switched off, so the switch is always in the same place.
        if !lines.isEmpty {
            y += 12
            heading = y
            y += 42
            for (i, q) in model.after.enumerated() { put(q, .after, joins: i > 0) }
        }
        tall = y
    }

    private func coverY(_ r: Run) -> CGFloat { max(r.y + 4, min(scroll, r.end - Self.side - 4)) }
    private func run(of id: Int) -> Run? { runs.first { $0.songs.contains(id) } }

    /// Where a song's cover is in the window now, so it can fly to Room.
    func spot(_ id: Int) -> CGRect? {
        guard open, let r = run(of: id), let l = covers[r.id]?.layer else { return nil }
        let p = l.presentation() ?? l, f = layer!.convert(p.bounds, from: p)
        return f.midY > panel.minY + port.minY && f.midY < panel.maxY ? f : nil
    }

    // MARK: Drawing

    private func values(_ t: CGFloat) -> [(CALayer, String, Any)] {
        let b = button, p = panel
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return [
            (shape, "position", CGPoint(x: mix(b.minX, p.minX), y: 12)),
            (shape, "bounds", CGRect(x: 0, y: 0, width: mix(b.width, p.width), height: mix(b.height, p.height))),
            (shape, "cornerRadius", mix(18, 26)),
        ]
    }

    private func set(_ t: CGFloat) { for (l, k, v) in values(t) { l.setValue(v, forKeyPath: k) } }

    override func layout() {
        super.layout()
        // Core Animation also asks for this whenever the shape changes size, which would cancel its movement.
        guard bounds.size != laid else { return }
        laid = bounds.size
        quietly {
            turn += 1
            moving = false
            motion = Motion(from: open ? 1 : 0, to: open ? 1 : 0)
            shape.removeAllAnimations()
            plan()
            scroll = open ? max(0, min(scroll, limit)) : rest
            arrange()
            set(open ? 1 : 0)
            for l in texts { l.removeAllAnimations(); l.opacity = open ? 1 : 0 }
            icon.removeAllAnimations()
            icon.opacity = open ? 0 : 1
        }
    }

    /// Places the words around the list, then the part of the list that shows.
    private func arrange() {
        let p = panel, w = port
        restyle()
        head.frame = CGRect(x: Self.edge + 12, y: 20, width: max(0, p.width - 90), height: 36)
        until.frame = CGRect(x: Self.edge + 12, y: 58, width: max(0, p.width - 48), height: 22)
        empty.frame = CGRect(x: Self.edge + 12, y: w.minY + Self.inset, width: max(0, p.width - 48), height: 44)
        cross.frame = crossPlace
        list.frame = w
        top.frame = CGRect(x: 0, y: 0, width: w.width, height: Self.inset)
        low.frame = CGRect(x: 0, y: w.height - Self.foot, width: w.width, height: Self.foot)
        then.isHidden = heading == nil
        waves.isHidden = true
        again.isHidden = heading == nil || !model.goesOn
        similar.isHidden = heading == nil
        similar.backgroundColor = CGColor(gray: model.goesOn ? 1 : 0.32, alpha: 1)
        knob.backgroundColor = CGColor(gray: model.goesOn ? 0 : 0.8, alpha: 1)
        knob.position = CGPoint(x: model.goesOn ? 27 : 11, y: 11)
        if let y = heading {
            let on = model.radio != nil, said = title
            if then.string as? String != said { then.string = said }
            waves.isHidden = !on
            waves.frame = CGRect(x: Self.edge + 12, y: y + 12, width: 20, height: 20)
            then.frame = CGRect(x: Self.edge + (on ? 40 : 12), y: y + 12, width: wide - (on ? 152 : 124), height: 20)
            similar.frame = similarPlace
            again.frame = CGRect(x: similarPlace.minX - 48, y: y + 7, width: 40, height: 30)
        }
        write()
        fill()
    }

    /// Makes the rows and covers near the visible part, and lets go of the rest.
    private func fill() {
        rail.position = CGPoint(x: 0, y: Self.inset - scroll)
        guard open || moving else {
            for r in rows.values { r.box.removeFromSuperlayer() }
            for c in covers.values { c.layer.removeFromSuperlayer() }
            rows = [:]
            covers = [:]
            clear()
            return
        }
        let from = scroll - 160, to = scroll + port.height + 160, dragged = press?.moved == true ? press!.ids : []
        var keep = Set<Int>(), kept = Set<Int>(), i = lines.partitioned { $0.y + $0.height < from }
        while i < lines.count, lines[i].y < to {
            let l = lines[i], id = l.song.id
            i += 1
            keep.insert(id)
            let r = rows[id] ?? { let r = Row(l.song); rail.addSublayer(r.box); rows[id] = r; return r }()
            r.lay(l, wide, times[id] ?? "")
            r.box.opacity = strength(l.part)
            if !dragged.contains(id) { r.box.position = CGPoint(x: Self.edge, y: l.y) }
            r.box.zPosition = dragged.contains(id) ? 5 : 1
        }
        for r in runs where r.end > from && r.y < to {
            kept.insert(r.id)
            let c = covers[r.id] ?? {
                let c = CoverBox()
                c.layer.bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
                c.layer.cornerRadius = coverCorner
                rail.addSublayer(c.layer)
                covers[r.id] = c
                return c
            }()
            c.show(r.album, model)
            c.layer.opacity = strength(r.part)
            if press?.moved != true || press?.cover != r.id { c.layer.position = CGPoint(x: Self.edge + 12 + Self.side / 2, y: coverY(r) + Self.side / 2) }
            c.layer.zPosition = press?.moved == true && press?.cover == r.id ? 6 : 2
        }
        for (id, r) in rows where !keep.contains(id) { r.box.removeFromSuperlayer(); rows[id] = nil }
        for (id, c) in covers where !kept.contains(id) { c.layer.removeFromSuperlayer(); covers[id] = nil }
        light()
    }

    /// The lit row, or all of a record's when you've clicked its cover.
    private func light() {
        let l = lines.filter { group.isEmpty ? $0.song.id == held : group.contains($0.song.id) }
        mark.isHidden = l.isEmpty || press?.moved == true
        if let a = l.first, let b = l.last { mark.frame = CGRect(x: Self.edge, y: a.y, width: wide, height: b.y + b.height - a.y) }
        guard open, press == nil, case .song(let id) = spot(at: pointer), let o = lines.first(where: { $0.song.id == id }) else { over.isHidden = true; return }
        over.isHidden = false
        over.frame = CGRect(x: Self.edge, y: o.y, width: wide, height: o.height)
    }

    private var times: [Int: String] = [:]
    /// When each song starts, and when the queue ends.
    private func write() {
        var at = Date.now.addingTimeInterval(model.player.left)
        func text(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
        times = [:]
        if let s = model.player.song { times[s.id] = "Now" }
        // Only what's near the visible part is written out. The rest only adds to the time.
        let from = scroll - 160, to = scroll + port.height + 160
        var end = at
        for l in lines where l.part == .next || l.part == .after {
            if l.y + l.height > from, l.y < to { times[l.song.id] = text(at) }
            at += Double(l.song.track.ms) / 1000
            if l.part == .next { end = at }
        }
        let n = model.queue.count
        until.string = n > 0 ? "\(n.formatted()) song\(n == 1 ? "" : "s"), until \(text(end))" : model.player.song == nil ? "Nothing queued" : model.radio != nil && model.goesOn ? "Keeps going until you play something else" : "This is the last song"
        empty.string = lines.isEmpty ? "Right-click an album or a song and choose Add to Queue." : ""
    }

    /// Black in Room, dark grey on the black pages.
    func restyle() {
        let c = CGColor(gray: model.isOpen ? 0 : 0.11, alpha: 1), none = c.copy(alpha: 0)!
        shape.backgroundColor = c
        top.colors = [c, none]
        low.colors = [none, c]
    }

    /// Where the rows and covers are on screen, so they can move from there.
    private func seen() -> (rows: [Int: CGFloat], covers: [Int: CGFloat]) {
        let y = rail.position.y
        return (rows.mapValues { y + ($0.box.presentation() ?? $0.box).position.y }, covers.mapValues { y + ($0.layer.presentation() ?? $0.layer).position.y })
    }

    private func glide(from was: (rows: [Int: CGFloat], covers: [Int: CGFloat]), arriving: Set<Int> = [], time: Double = 0.42) {
        guard open, !model.calm else { return }
        let y = rail.position.y, dragged = press?.moved == true
        for (id, r) in rows where !(dragged && press!.ids.contains(id)) {
            if let w = was.rows[id] {
                if abs(w - y - r.box.position.y) > 0.5 { r.box.spring("position.y", w - y, r.box.position.y, time: time) } else { r.box.removeAnimation(forKey: "position.y") }
            } else if arriving.contains(id) { r.box.fade(from: 0, to: r.box.opacity, 0.2) }
        }
        for (id, c) in covers where !(dragged && press!.cover == id) {
            if let w = was.covers[id] {
                if abs(w - y - c.layer.position.y) > 0.5 { c.layer.spring("position.y", w - y, c.layer.position.y, time: time) } else { c.layer.removeAnimation(forKey: "position.y") }
            } else if arriving.contains(id) { c.layer.fade(from: 0, to: c.layer.opacity, 0.2) }
        }
    }

    /// The queue changed. Songs move to their new places, and anything new fades in.
    func sync(arriving: Set<Int> = [], turning: Bool = false) {
        guard bounds.width > 0 else { return }
        let was = seen(), size = (shape.presentation() ?? shape).bounds, home = !open || abs(scroll - rest) < 1
        let line = rail.position.y + (then.presentation() ?? then).position.y, slid = (knob.presentation() ?? knob).position.x
        let turning = turning && open && !model.calm && press == nil
        // With nothing after them, your own songs come back into view.
        if turning { hold = model.after.isEmpty ? 0 : scroll }
        quietly {
            let old = turning ? lift() : nil
            plan()
            // Songs move on by themselves while you're looking at what's next. Scrolled anywhere else, the list stays put.
            if home, press?.moved != true { scroll = rest }
            scroll = max(0, min(scroll, limit))
            if held == nil || held == model.player.song?.id || !lines.contains(where: { $0.song.id == held }) { held = next?.id ?? model.player.song?.id ?? lines.last?.song.id }
            group.formIntersection(lines.map(\.song.id))
            arrange()
            glide(from: was, arriving: turning ? [] : arriving)
            if let old { turnOver(old) }
            if open, !model.calm {
                for l in [then, waves, again, similar] {
                    let by = line - rail.position.y - then.position.y
                    if abs(by) > 0.5, abs(by) < 600 { l.spring("position.y", l.position.y + by, l.position.y, time: 0.42) } else { l.removeAnimation(forKey: "position.y") }
                }
                if slid != knob.position.x { knob.spring("position.x", slid, knob.position.x, time: 0.32, bounce: 0.2) }
            }
            if !moving {
                set(open ? 1 : 0)
                if open, !model.calm, abs(size.height - shape.bounds.height) > 0.5 { shape.spring("bounds", size, shape.bounds, time: 0.42) } else { shape.removeAnimation(forKey: "bounds") }
            }
        }
    }

    // MARK: Turning over

    private struct Old { let layer: CALayer, y: CGFloat, opacity: Float, cover: Bool }

    /// Takes the similar songs out of the list but leaves them in view, ready to turn over.
    private func lift() -> [Old] {
        clear()
        var l: [Old] = []
        for a in lines where a.part == .after {
            if let r = rows.removeValue(forKey: a.song.id) { l.append(Old(layer: r.box, y: a.y, opacity: (r.box.presentation() ?? r.box).opacity, cover: false)) }
        }
        for r in runs where r.part == .after {
            if let c = covers.removeValue(forKey: r.id) { l.append(Old(layer: c.layer, y: r.y, opacity: (c.layer.presentation() ?? c.layer).opacity, cover: true)) }
        }
        leaving = l.map(\.layer)
        return l
    }

    private func clear() {
        for l in leaving { l.removeFromSuperlayer() }
        leaving = []
    }

    /// The blurred titles of the songs that came in last.
    private var blurs: [(CALayer, [CGImage])] = []

    /// The cover and every song soften, melt into the new ones and sharpen again, in one slow wave down the list.
    private func turnOver(_ old: [Old]) {
        let fresh = lines.filter { $0.part == .after }.compactMap { a in rows[a.song.id].map { (y: a.y, box: $0.box) } }
        // Only the rows in view get the blur, and what blurred in last time is used again to blur out.
        let view = (scroll - 40)...(scroll + port.height)
        let going = old.filter { !$0.cover && view.contains($0.y) }, coming = fresh.filter { view.contains($0.y) }
        let need = going.map(\.layer).filter { l in !blurs.contains { $0.0 === l } } + coming.map(\.box)
        let made = blurs + Array(zip(need, Blurred.words(need)))
        func soft(_ l: CALayer) -> [CGImage] { made.last { $0.0 === l }?.1 ?? [] }
        blurs = coming.map { ($0.box, soft($0.box)) }
        var mine = leaving
        let now = CACurrentMediaTime(), top = heading.map { $0 + 42 } ?? 0
        func wait(_ y: CGFloat) -> Double { 0.06 + Double(max(0, max(y, scroll) - max(top, scroll))) / 36 * 0.045 }
        func fade(_ l: CALayer, _ from: Float, _ to: Float, _ after: Double) {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = from
            a.toValue = to
            a.duration = 0.2 * slow
            a.beginTime = now + after * slow
            a.fillMode = .both
            l.add(a, forKey: "opacity")
            l.opacity = to
        }
        /// New songs arrive bright, then dim to where they stay, so a glow runs down with the wave.
        func glow(_ l: CALayer, from: Float, _ after: Double) {
            let a = CAKeyframeAnimation(keyPath: "opacity"), to = strength(.after)
            a.values = [from, 1, 1, to]
            a.keyTimes = [0, 0.22, 0.4, 1]
            a.timingFunctions = [.linear, .linear, .easeInEaseOut].map { CAMediaTimingFunction(name: $0) }
            a.duration = 0.95 * slow
            a.beginTime = now + after * slow
            a.fillMode = .both
            l.add(a, forKey: "opacity")
            l.opacity = to
        }
        /// One cover softens, melts into the next and sharpens again. The blurred pictures are made once, up front, so macOS only fades between them.
        func melt(_ l: CALayer, _ a: CALayer?, _ b: CALayer?) {
            let long = 0.62 * slow
            // Pressed again part way, it carries on from the blur instead of snapping sharp first.
            let was = Blurred.steps(a?.contents).dropFirst(a?.animation(forKey: "melt") == nil ? 0 : 2), next = Blurred.steps(b?.contents).reversed()
            let values = Array(was) + next
            if values.count > 1 {
                let k = CAKeyframeAnimation(keyPath: "contents")
                k.values = values
                k.timingFunction = CAMediaTimingFunction(name: .easeOut)
                k.duration = long
                k.beginTime = now
                k.fillMode = .both
                l.add(k, forKey: "melt")
            }
            if b == nil { fade(l, l.presentation()?.opacity ?? l.opacity, 0, 0.12) } else { glow(l, from: a == nil ? 0 : strength(.after), 0) }
        }
        /// A song's words soften and lift away while the new ones come up through the same blur.
        func drift(_ l: CALayer, _ from: CGFloat, _ to: CGFloat, _ after: Double, _ long: Double) {
            let a = CABasicAnimation(keyPath: "transform.translation.y")
            a.fromValue = from
            a.toValue = to
            a.duration = long * slow
            a.beginTime = now + after * slow
            a.fillMode = .both
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            l.add(a, forKey: "drift")
        }
        /// The soft copy of a title. It travels with its own title, so the two never show side by side.
        func mist(_ y: CGFloat, _ soft: [CGImage], _ from: CGFloat, _ to: CGFloat, _ after: Double, _ long: Double, peak: Float) {
            guard let first = soft.first else { return }
            let l = CALayer()
            l.anchorPoint = .zero
            l.frame = CGRect(x: Self.edge, y: y - CGFloat(Blurred.pad), width: CGFloat(first.width * 2), height: CGFloat(first.height * 2))
            l.zPosition = 1
            l.opacity = 0
            let k = CAKeyframeAnimation(keyPath: "contents"), o = CAKeyframeAnimation(keyPath: "opacity")
            k.values = soft
            o.values = [0, peak, 0]
            o.keyTimes = [0, 0.4, 1]
            for a in [k, o] {
                a.duration = long * slow
                a.beginTime = now + after * slow
                a.fillMode = .both
            }
            l.add(k, forKey: "melt")
            l.add(o, forKey: "opacity")
            drift(l, from, to, after, long)
            rail.addSublayer(l)
            mine.append(l)
            leaving.append(l)
        }
        CATransaction.begin()
        let last = old.first { $0.cover }?.layer, new = runs.first { $0.part == .after }.flatMap { covers[$0.id]?.layer }
        CATransaction.setCompletionBlock { [weak self] in quietly {
            for l in mine { l.removeFromSuperlayer() }
            self?.leaving.removeAll { l in mine.contains { $0 === l } }
        } }
        for o in old {
            if o.cover { if new == nil { melt(o.layer, o.layer, nil) } else { o.layer.isHidden = true }; continue }
            let after = wait(o.y)
            o.layer.removeAllAnimations()
            drift(o.layer, 0, -5, after, 0.4)
            fade(o.layer, o.opacity, 0, after)
        }
        for o in going { mist(o.y, soft(o.layer), 0, -5, wait(o.y), 0.4, peak: 0.6) }
        for c in coming { mist(c.y, soft(c.box).reversed(), 5, 0, wait(c.y) + 0.14, 0.5, peak: 1) }
        // The old ones go as soon as they've melted, without waiting for the new ones to settle.
        CATransaction.commit()
        CATransaction.begin()
        for (y, l) in fresh {
            let after = wait(y) + 0.26
            drift(l, 5, 0, after - 0.12, 0.5)
            glow(l, from: 0, after)
        }
        if let new { melt(new, last, new) }
        CATransaction.commit()
    }

    /// The button gives a small bounce as something added lands in it.
    func landed(after wait: Double) {
        guard !open, !model.calm else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.scale"), m = Motion(from: 0, to: 0, speed: 9, start: 0, time: 0.34, bounce: 0.35)
        a.values = (0...40).map { 1 + m.value(Double($0) / 40 * 0.7 * slow).at * slow.squareRoot() / slow }
        a.duration = 0.7 * slow
        a.beginTime = CACurrentMediaTime() + wait * slow
        icon.add(a, forKey: "landed")
    }

    func toggle(_ on: Bool) {
        guard on != open else { return }
        let now = CACurrentMediaTime(), (at, speed) = motion.value(now)
        open = on
        press = nil
        hold = 0
        turn += 1
        moving = true
        let mine = turn
        quietly {
            plan()
            if on, at < 0.02 { scroll = rest; held = next?.id ?? model.player.song?.id ?? lines.last?.song.id; group = [] }
            arrange()
        }
        let to: CGFloat = on ? 1 : 0, a = values(at), b = values(to), v = to == at ? 0 : speed / (to - at)
        motion = Motion(from: at, to: to, speed: speed, start: now, time: on ? 0.46 : 0.42, bounce: on ? 0.16 : 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, mine == self.turn else { return }
            quietly {
                self.motion = Motion(from: to, to: to)
                self.moving = false
                if !on { self.scroll = self.rest }
                self.arrange()
                self.set(to)
            }
        }
        if model.calm {
            for (l, k, x) in b { l.removeAllAnimations(); l.setValue(x, forKeyPath: k) }
            shape.fade(from: 0, to: 1, 0.18)
        } else {
            for (from, end) in zip(a, b) { from.0.spring(from.1, from.2, end.2, time: motion.time, velocity: v, bounce: motion.bounce) }
        }
        for l in texts { fade(l, on ? 1 : 0, on ? 0.22 : 0.09, on ? 0.11 : 0) }
        fade(icon, on ? 0 : 1, on ? 0.09 : 0.2, on ? 0 : 0.2)
        CATransaction.commit()
        CATransaction.flush()
        clock?.invalidate()
        clock = on ? Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { quietly { self?.write(); self?.fill() } } } : nil
    }

    private func fade(_ l: CALayer, _ to: Float, _ time: Double, _ wait: Double) {
        l.fade(from: l.presentation()?.opacity ?? 1 - to, to: to, time, after: wait)
    }

    /// A cover on its way somewhere: from a tile into the queue, or from the queue into Room.
    func fly(_ a: Album, from: CGRect, to: CGRect, sharp: Bool, time: Double = 0.42) {
        guard !model.calm else { return }
        let c = CoverBox(), l = c.layer, big = max(from.width, to.width)
        quietly {
            c.frame = CGRect(x: 0, y: 0, width: big, height: big)
            c.show(a, model, sharp: sharp)
            layer!.addSublayer(l)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.spring("position", CGPoint(x: from.midX, y: from.midY), CGPoint(x: to.midX, y: to.midY), time: time)
        l.spring("transform.scale", from.width / big, to.width / big, time: time)
        l.spring("cornerRadius", (from.width < 30 ? 3 : coverCorner) * big / from.width, (to.width < 30 ? 3 : coverCorner) * big / to.width, time: time)
        if to.width < from.width { fade(l, 0, 0.12, 0.38) }
        CATransaction.commit()
        CATransaction.flush()
    }

    /// Where something that was just added ends up.
    func landing(_ id: Int) -> CGRect {
        if open, let l = lines.first(where: { $0.song.id == id }) {
            let y = panel.minY + port.minY + Self.inset - scroll + l.y + 4
            return CGRect(x: panel.minX + Self.edge + 12, y: min(y, panel.maxY - 40), width: Self.side, height: Self.side)
        }
        return button.insetBy(dx: 9, dy: 9)
    }

    // MARK: For the checks

    var count: Int { rows.count }
    var stray: Int { why.reduce(0, +) }
    /// How many layers aren't where they belong: extra ones, rows, covers, the shape, scrolling, movement.
    var why: [Int] {
        let extra = (layer!.sublayers?.count ?? 1) - 1 + abs((rail.sublayers?.count ?? 0) - 6 - rows.count - covers.count) + (open ? 0 : rows.count + covers.count)
        let r = lines.filter { l in rows[l.song.id].map { abs($0.box.position.y - l.y) > 0.5 } ?? false }.count
        let c = runs.filter { r in covers[r.id].map { abs($0.layer.position.y - coverY(r) - Self.side / 2) > 0.5 || $0.layer.isHidden } ?? false }.count
        let off = values(open ? 1 : 0).filter { l, k, v in
            let now = l.value(forKeyPath: k)
            if let a = now as? CGFloat, let b = v as? CGFloat { return abs(a - b) > 0.01 }
            if let a = now as? CGPoint, let b = v as? CGPoint { return abs(a.x - b.x) + abs(a.y - b.y) > 0.5 }
            return false
        }.count
        return [extra, r, c, off, abs(rail.position.y - Self.inset + scroll) > 0.5 ? 1 : 0, moving || motion.to != (open ? 1 : 0) ? 1 : 0]
    }
    /// The middle of a song's row, a cover or a button in the window.
    func middle(_ id: Int, cover: Bool = false) -> CGPoint? {
        let y = panel.minY + port.minY + Self.inset - scroll
        if cover { return run(of: id).map { CGPoint(x: panel.minX + Self.edge + 36, y: y + coverY($0) + 24) } }
        return lines.first { $0.song.id == id }.map { CGPoint(x: panel.minX + 200, y: y + $0.y + $0.height / 2) }
    }
    var refreshAt: CGPoint { CGPoint(x: panel.minX + again.frame.midX, y: panel.minY + port.minY + Self.inset - scroll + again.frame.midY) }
    var similarAt: CGPoint { CGPoint(x: panel.minX + similarPlace.midX, y: refreshAt.y) }
    func scrollTo(_ y: CGFloat) { quietly { scroll = max(0, min(limit, y)); write(); fill() } }
    var end: CGFloat { limit }
    /// Scrolled here, the switch and refresh are at the top of the list.
    var similarTop: CGFloat { heading ?? 0 }

    // MARK: Choosing

    /// The lit song's place in the whole list.
    var chosen: Int { lines.firstIndex { $0.song.id == held } ?? 0 }
    /// What Delete removes.
    var picked: Set<Int> { group.isEmpty ? Set([held].compactMap(\.self)).subtracting([model.player.song?.id].compactMap(\.self)) : group }

    func choose(_ i: Int) {
        guard open, lines.indices.contains(i) else { return }
        let l = lines[i], was = seen()
        held = l.song.id
        group = []
        pointer = .zero
        let high = port.height - Self.inset
        if l.y < scroll { scroll = max(0, l.y - 10) } else if l.y + l.height > scroll + high - 50 { scroll = min(limit, l.y + l.height - high + 60) }
        quietly { write(); fill(); glide(from: was, time: 0.32) }
    }

    /// Moves the lit song, or the lit record's songs, one place.
    func nudge(_ by: Int) {
        let ids = picked, q = model.queue
        guard let i = q.firstIndex(where: { ids.contains($0.id) }) else { return }
        let was = group
        model.move(ids, to: i + by)
        if let j = lines.firstIndex(where: { ids.contains($0.song.id) }) { choose(j); group = was; quietly { light() } }
    }

    /// Delete on the lit song lights the one after it.
    func remove() {
        let ids = picked, i = lines.firstIndex { ids.contains($0.song.id) }
        guard let i else { return }
        held = lines[i...].first { !ids.contains($0.song.id) }?.song.id ?? lines[..<i].last?.song.id
        group = []
        model.remove(ids)
    }

    private func refresh() {
        let a = CASpringAnimation(perceptualDuration: 0.6 * slow, bounce: 0.1)
        a.keyPath = "transform.rotation.z"
        a.fromValue = -2 * Double.pi
        a.toValue = 0
        a.duration = a.settlingDuration
        if !model.calm { again.add(a, forKey: "turn") }
        model.refresh()
    }

    // MARK: The pointer

    override func hitTest(_ p: NSPoint) -> NSView? {
        guard !isHidden, !model.speakers.open, let superview else { return nil }
        let q = convert(p, from: superview)
        if !open { return button.contains(q) ? self : nil }
        if panel.contains(q) { return self }
        // Room's controls keep working beside the open queue. Anywhere else closes it.
        if model.bar.frame.contains(q) || (model.isOpen && q.x < place.right && q.y > place.top + place.side) { return nil }
        return self
    }

    private func spot(at p: CGPoint) -> Spot {
        let q = CGPoint(x: p.x - panel.minX, y: p.y - panel.minY), w = port
        if crossPlace.contains(q) { return .close }
        guard w.contains(q), q.x > Self.edge, q.x < Self.edge + wide else { return .none }
        let y = q.y - w.minY - Self.inset + scroll
        if let h = heading, y >= h, y < h + 42 {
            if q.x > similarPlace.minX - 4 { return .similar }
            return model.goesOn && q.x > again.frame.minX ? .refresh : .none
        }
        if q.x > Self.edge + 8, q.x < Self.edge + 12 + Self.side + 4, let r = runs.first(where: { y >= coverY($0) && y < coverY($0) + Self.side }) { return .cover(r.id) }
        return lines.first { y >= $0.y && y < $0.y + $0.height }.map { .song($0.song.id) } ?? .none
    }

    override func mouseMoved(with e: NSEvent) {
        pointer = convert(e.locationInWindow, from: nil)
        quietly {
            if open { light() }
            shine()
        }
    }
    override func mouseEntered(with e: NSEvent) {}
    override func mouseExited(with e: NSEvent) { pointer = .zero; quietly { light(); shine() } }

    // For the checks.
    var isLit: Bool { !glow.isHidden }
    var closeAt: CGPoint { CGPoint(x: panel.minX + crossPlace.midX, y: panel.minY + crossPlace.midY) }
    var hasRefresh: Bool { heading != nil && model.goesOn }
    func over(_ p: CGPoint) { pointer = p; quietly { if open { light() }; shine() } }

    /// The round button the pointer is on, and its place in the shape.
    private var knobUnder: (CALayer, CGRect)? {
        if !open { return button.contains(pointer) ? (icon, CGRect(x: 0, y: 0, width: 36, height: 36)) : nil }
        guard panel.contains(pointer) else { return nil }
        switch spot(at: pointer) {
        case .close: return (cross, crossPlace.insetBy(dx: 2, dy: 2))
        case .refresh:
            let c = list.convert(CGPoint(x: again.frame.midX, y: again.frame.midY), from: rail)
            return (again, CGRect(x: list.frame.minX + c.x - 17, y: list.frame.minY + c.y - 17, width: 34, height: 34))
        default: return nil
        }
    }
    private func shine() {
        let k = knobUnder
        glow.isHidden = k == nil
        if let k { glow.frame = k.1; glow.cornerRadius = k.1.width / 2 }
    }
    private func dip(_ l: CALayer?) {
        guard l !== dipped, !model.calm else { return }
        for (l, on) in [(dipped, false), (l, true)] { if let l { l.spring("transform.scale", l.presentation()?.value(forKeyPath: "transform.scale") ?? 1, on ? 0.86 : 1, time: on ? 0.14 : 0.28, bounce: on ? 0 : 0.2) } }
        dipped = l
    }

    /// The window's title bar lies over the button and swallows its clicks, so those come here first.
    func takes(_ e: NSEvent) -> Bool {
        guard let superview, let window, e.window === window, !isHidden else { return false }
        if e.type == .leftMouseUp {
            guard barred else { return false }
            barred = false
            mouseUp(with: e)
            return true
        }
        guard e.locationInWindow.y > window.contentLayoutRect.maxY, hitTest(superview.convert(e.locationInWindow, from: nil)) === self else { return false }
        barred = true
        mouseDown(with: e)
        return true
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), s = open ? spot(at: p) : .none, queued = Set(model.queue.map(\.id))
        var ids: Set<Int> = [], cover: Int?
        if case .song(let id) = s { ids = [id] }
        if case .cover(let id) = s { ids = Set(run(of: id)?.songs ?? []); cover = id }
        pointer = p
        quietly { dip(knobUnder?.0) }
        // Only what's next can be dragged. The playing song's cover stays with it.
        if !ids.isSubset(of: queued) { ids = []; cover = nil }
        press = (s, p, ids, [:], cover, scroll, false)
    }

    override func mouseDragged(with e: NSEvent) {
        pointer = convert(e.locationInWindow, from: nil)
        guard var d = press, !d.ids.isEmpty else { return }
        if !d.moved {
            guard abs(pointer.y - d.at.y) > 4 else { return }
            d.moved = true
            group = []
            for l in lines where d.ids.contains(l.song.id) { d.from[l.song.id] = l.y }
            press = d
            for (id, r) in rows where d.ids.contains(id) {
                r.box.removeAnimation(forKey: "position.y")
                quietly { r.box.backgroundColor = CGColor(gray: 0.23, alpha: 1); r.box.cornerRadius = 10; r.box.zPosition = 5 }
            }
            quietly { light() }
            creep = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.creepOn() } }
        }
        drag()
    }

    /// Holding a song near the top or bottom scrolls the list.
    private func creepOn() {
        let y = pointer.y - panel.minY - port.minY, h = port.height
        let by: CGFloat = y < 40 ? (y - 40) / 6 : y > h - 60 ? (y - h + 60) / 6 : 0
        guard by != 0, press?.moved == true else { return }
        let to = max(0, min(limit, scroll + max(-10, min(10, by))))
        guard to != scroll else { return }
        scroll = to
        quietly { write(); fill() }
        drag()
    }

    private func drag() {
        guard let d = press, d.moved, let first = d.from.values.min() else { return }
        let by = pointer.y - d.at.y + scroll - d.scroll
        func follow() {
            for (id, y) in d.from { rows[id]?.box.position.y = y + by }
            if let c = d.cover { covers[c]?.layer.position.y = first + by + 4 + Self.side / 2 }
        }
        quietly(follow)
        // Counts the songs it's now below, as if it had been lifted out of the list. So a long record moves as easily as one song.
        var gap: CGFloat = 0, to = 0
        for l in lines where l.part == .next {
            if d.ids.contains(l.song.id) { gap += l.height } else if l.y - gap + l.height / 2 < first + by { to += 1 }
        }
        model.move(d.ids, to: to)
        quietly(follow)
    }

    override func mouseUp(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), d = press
        press = nil
        quietly { dip(nil) }
        creep?.invalidate()
        creep = nil
        guard open else { return button.contains(p) ? model.showQueue(true) : () }
        if let d, d.moved {
            quietly {
                let was = seen()
                held = lines.first { d.ids.contains($0.song.id) }?.song.id
                for r in rows.values { r.box.backgroundColor = nil }
                fill()
                glide(from: was)
            }
            return
        }
        guard panel.contains(p) else { return model.showQueue(false) }
        let s = spot(at: p)
        guard s == d?.spot else { return }
        switch s {
        case .close: model.showQueue(false)
        case .similar: model.toggleSimilar()
        case .refresh: refresh()
        case .song(let id): if let i = lines.firstIndex(where: { $0.song.id == id }) { model.jump(i) }
        case .cover(let id):
            // A cover lights all of its songs, for Delete or the arrows.
            group = Set(run(of: id)?.songs ?? []).subtracting([model.player.song?.id].compactMap(\.self))
            held = lines.first { group.contains($0.song.id) }?.song.id ?? held
            quietly { light() }
        case .none: break
        }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        guard open else { return nil }
        let first: Int, ids: Set<Int>, now = model.player.song?.id
        switch spot(at: convert(e.locationInWindow, from: nil)) {
        case .song(let id): (first, ids) = (id, [id])
        case .cover(let id): (first, ids) = (id, Set(run(of: id)?.songs ?? []).subtracting([now].compactMap(\.self)))
        default: return nil
        }
        guard first != now || !ids.isEmpty else { return nil }
        let m = NSMenu(), track = ids.count == 1 ? lines.first { ids.contains($0.song.id) }?.song.track : nil
        let more = track.map { t in [Choice.item(model.isLiked(t) ? "Unlike" : "Like") { [model] in model.like(t) }, Choice.item("Start Radio") { [model] in model.startRadio(t) }] } ?? []
        if ids == [now] { more.forEach(m.addItem); return more.isEmpty ? nil : m }
        if first != now { m.addItem(Choice.item("Play") { [model] in if let i = model.line.firstIndex(where: { $0.id == first }) { model.jump(i) } }) }
        m.addItem(Choice.item("Play Next") { [model] in model.playNext(ids) })
        m.addItem(Choice.item(ids.count == 1 ? "Remove" : "Remove \(ids.count) Songs") { [model] in model.remove(ids) })
        if !more.isEmpty { m.addItem(.separator()); more.forEach(m.addItem) }
        return m
    }

    override func scrollWheel(with e: NSEvent) {
        guard open else { return }
        let to = max(0, min(limit, scroll - e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12)))
        guard to != scroll else { return }
        scroll = to
        hold = min(hold, to)
        quietly {
            for r in rows.values { r.box.removeAnimation(forKey: "position.y") }
            for l in [then, waves, again, similar] { l.removeAnimation(forKey: "position.y") }
            for c in covers.values { c.layer.removeAnimation(forKey: "position.y") }
            write()
            fill()
        }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { !open }
    override func accessibilityRole() -> NSAccessibility.Role? { open ? .list : .button }
    override func accessibilityLabel() -> String? { open ? "Up next" : next.map { "Queue, next is \($0.track.title)" } ?? "Queue, empty" }
    override func accessibilityFrame() -> NSRect { window?.convertToScreen(convert(open ? panel : button, to: nil)) ?? .zero }
    override func accessibilityPerformPress() -> Bool { model.showQueue(!open); return true }
    override func accessibilityChildren() -> [Any]? {
        guard open else { return [] }
        func spoken(_ t: String, _ r: CGRect, _ act: @escaping @MainActor () -> Void) -> Spoken { Spoken(t, window?.convertToScreen(convert(r.offsetBy(dx: panel.minX, dy: panel.minY), to: nil)) ?? .zero, self, act) }
        let y = port.minY + Self.inset - scroll
        var l: [Spoken] = []
        for (i, a) in lines.enumerated() where rows[a.song.id] != nil {
            let part = switch a.part { case .played: "played"; case .now: "playing"; default: times[a.song.id] ?? "" }
            l.append(spoken("\(a.song.track.title), \(a.song.artist), \(part)", CGRect(x: Self.edge, y: y + a.y, width: wide, height: a.height)) { [model] in model.jump(i) })
        }
        if heading != nil { l.append(spoken("\(title), \(model.goesOn ? "on" : "off")", similarPlace.offsetBy(dx: 0, dy: y)) { [model] in model.toggleSimilar() }) }
        if heading != nil, model.goesOn { l.append(spoken(model.radio == nil ? "Find something else similar" : "Pick other songs", again.frame.offsetBy(dx: 0, dy: y)) { [weak self] in self?.refresh() }) }
        return l + [spoken("Close", crossPlace) { [model] in model.showQueue(false) }]
    }
}

private extension Array {
    /// The first index where `before` stops being true, for a list that's in order.
    func partitioned(_ before: (Element) -> Bool) -> Int {
        var a = 0, b = count
        while a < b {
            let m = (a + b) / 2
            if before(self[m]) { a = m + 1 } else { b = m }
        }
        return a
    }
}

/// A button that VoiceOver can find and press, for things drawn as layers.
nonisolated final class Spoken: NSAccessibilityElement {
    nonisolated(unsafe) private var act: @MainActor () -> Void = {}
    @MainActor convenience init(_ label: String, _ frame: CGRect, _ parent: Any, _ act: @escaping @MainActor () -> Void) {
        self.init()
        self.act = act
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        setAccessibilityParent(parent)
        setAccessibilityFrame(frame)
    }
    override func accessibilityPerformPress() -> Bool {
        let f = act
        MainActor.assumeIsolated { f() }
        return true
    }
}
