import AppKit

final class Tile {
    let box = CALayer()
    private let art = CALayer(), title = words(15, .semibold, .white), sub = words(14, .regular, NSColor(white: 0.67, alpha: 1)), note = words(16, .regular, .white)
    /// Darkens the part of a cover that isn't here yet.
    private lazy var dark: CALayer = {
        let l = CALayer()
        l.backgroundColor = CGColor(gray: 0, alpha: 0.72)
        l.anchorPoint = .zero
        l.zPosition = 10
        art.addSublayer(l)
        return l
    }()
    private(set) var missing = 0.0
    private var covers: [CoverBox] = []
    private(set) var entry: Entry?

    init() {
        art.masksToBounds = true
        for l in [art, title, sub, note] { box.addSublayer(l) }
        title.isWrapped = false
    }

    /// Four empty places and a plus.
    private lazy var blank: CALayer = {
        let l = CALayer(), plus = CALayer()
        for _ in 0..<4 { let q = CALayer(); q.backgroundColor = CGColor(gray: 0.13, alpha: 1); l.addSublayer(q) }
        plus.contents = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 26, weight: .medium).applying(.init(paletteColors: [NSColor(white: 0.82, alpha: 1)])))
        plus.contentsGravity = .center
        plus.contentsScale = 2
        l.addSublayer(plus)
        art.addSublayer(l)
        return l
    }()
    private var isBlank = false {
        didSet {
            guard isBlank || oldValue else { return }
            blank.isHidden = !isBlank
            blank.frame = art.bounds
            let k = (art.bounds.width - 2) / 2
            for (i, q) in blank.sublayers!.enumerated() { q.frame = i == 4 ? blank.bounds : CGRect(x: CGFloat(i % 2) * (k + 2), y: CGFloat(i / 2) * (k + 2), width: k, height: k) }
        }
    }

    static func front(_ look: Entry.Look, _ size: CGSize, covers: Int) -> CGRect {
        switch look {
        case .cover, .face, .blank: CGRect(x: 0, y: 0, width: size.width, height: size.width)
        case .mosaic: CGRect(x: 0, y: 0, width: covers < 4 ? size.width : size.width / 2, height: covers < 4 ? size.width : size.width / 2)
        case .stack: CGRect(x: 0, y: size.width * 0.11, width: size.width * 0.89, height: size.width * 0.89)
        case .hero: CGRect(x: 0, y: 0, width: size.height, height: size.height)
        }
    }

    func dip(_ on: Bool) {
        let l = entry?.look == .hero ? box : art, from = l.presentation()?.value(forKeyPath: "transform.scale") ?? 1
        quietly { l.spring("transform.scale", from, on ? 0.965 : 1, time: on ? 0.16 : 0.3, bounce: on ? 0 : 0.2) }
    }

    var size: CGFloat { let l = entry?.look == .hero ? box : art; return (l.animation(forKey: "transform.scale") == nil ? l : l.presentation() ?? l).transform.m11 }

    /// Draws the cover at another size, with its words following along under it.
    func scale(_ k: CGFloat) {
        for (l, key, v) in scaled(k) { l.removeAnimation(forKey: key); l.setValue(v, forKeyPath: key) }
    }
    func scale(from a: CGFloat, to b: CGFloat, velocity: CGFloat, time: Double) {
        for (from, to) in zip(scaled(a), scaled(b)) { to.0.spring(to.1, from.2, to.2, time: time, velocity: velocity) }
    }
    private func scaled(_ k: CGFloat) -> [(CALayer, String, Any)] {
        let w = box.bounds.width, x = w * (entry?.look == .face ? k : 1) / 2
        return [(art, "transform.scale", k), (art, "position", CGPoint(x: w * k / 2, y: w * k / 2)), (title, "position", CGPoint(x: x, y: w * k + 19)), (sub, "position", CGPoint(x: x, y: w * k + 38.5))]
    }

    func set(_ e: Entry, _ r: CGRect, _ model: Model) {
        for l in [art, title, sub] { l.removeAnimation(forKey: "transform.scale"); l.removeAnimation(forKey: "position") }
        art.transform = CATransform3DIdentity
        let wasHero = entry?.look == .hero
        if missing > 0 { missing = 0; dark.isHidden = true }
        entry = e
        box.frame = r
        let n = e.look == .mosaic ? (e.covers.count < 4 ? 1 : 4) : e.look == .stack ? min(3, e.covers.count) : 1
        while covers.count < n {
            let c = CoverBox()
            covers.append(c)
            art.addSublayer(c.layer)
        }
        for (i, c) in covers.enumerated() {
            c.layer.isHidden = i >= n || i >= e.covers.count
            c.layer.transform = CATransform3DIdentity
            c.layer.opacity = 1
            c.layer.cornerRadius = 0
        }
        let f = Self.front(e.look, r.size, covers: e.covers.count), hero = e.look == .hero, side = r.width
        art.frame = hero ? CGRect(origin: .zero, size: r.size) : CGRect(x: 0, y: 0, width: side, height: side)
        art.masksToBounds = e.look != .stack
        art.cornerRadius = hero ? 16 : e.look == .face ? side / 2 : coverCorner
        art.contents = hero ? e.covers.first.map { WashPicture.of($0, model.colours($0)) } : nil
        isBlank = e.look == .blank
        for i in 0..<min(n, e.covers.count) {
            let c = covers[i]
            switch e.look {
            case .cover, .hero, .face, .blank: c.frame = f
            case .mosaic: c.frame = f.offsetBy(dx: CGFloat(i % 2) * f.width, dy: CGFloat(i / 2) * f.height)
            case .stack:
                c.frame = f
                c.layer.cornerRadius = coverCorner
                c.layer.zPosition = CGFloat(-i)
                let k = [0, 0.064, 0.124][i] * f.width, s = [1, 0.93, 0.86][i]
                c.layer.transform = CATransform3DScale(CATransform3DMakeTranslation(k, -k, 0), s, s, 1)
                c.layer.opacity = [1, 0.8, 0.55][i]
            }
            if e.look != .stack { c.layer.zPosition = 0 }
            if let p = e.photo { c.show(photo: p, model) } else { c.show(e.covers[i], model) }
        }
        for l in [title, sub] { l.alignmentMode = e.look == .face ? .center : .natural }
        if hero, let a = e.covers.first {
            let c = model.colours(a), x = f.maxX + 22, w = max(0, r.width - x - 24), mid = r.height / 2 + (e.note.isEmpty ? 11 : 0)
            title.font = rounded(24, .bold)
            title.fontSize = 24
            title.foregroundColor = NSColor(c.ink).cgColor
            for l in [sub, note] { l.font = rounded(16); l.fontSize = 16; l.foregroundColor = NSColor(c.dim).cgColor }
            // A long title takes a second line, and the words stay centred beside the cover.
            let line = title.font as! NSFont, long = (e.title as NSString).size(withAttributes: [.font: line]).width > w
            let more = long ? ceil(line.ascender - line.descender + line.leading) : 0, up = mid - more / 2
            title.isWrapped = long
            title.frame = CGRect(x: x, y: up - 40, width: w, height: 30 + more)
            sub.frame = CGRect(x: x, y: up + more - 8, width: w, height: 22)
            note.frame = CGRect(x: x, y: up + more + 15, width: w, height: 22)
        } else {
            if wasHero {
                title.font = rounded(15, .semibold)
                title.fontSize = 15
                title.foregroundColor = .white
                sub.font = rounded(14)
                sub.fontSize = 14
                sub.foregroundColor = CGColor(gray: 0.67, alpha: 1)
            }
            title.isWrapped = false
            title.frame = CGRect(x: 0, y: side + 9, width: side, height: 20)
            sub.frame = CGRect(x: 0, y: side + 29, width: side, height: 19)
        }
        title.string = e.title
        sub.string = e.sub
        note.string = e.note
        note.isHidden = !hero
        fade(1)
    }

    /// How far its download is, and the words for that. Nil words are its usual ones.
    func arriving(_ left: Double, _ words: String?, calm: Bool, moving: Bool) {
        guard let entry else { return }
        let was = missing, words = words ?? entry.sub, side = art.bounds.width
        missing = left
        if sub.string as? String != words { quietly { sub.string = words } }
        guard was != left else { return }
        quietly {
            dark.isHidden = left == 0
            let from = (dark.presentation() ?? dark).bounds.height
            dark.position = .zero
            dark.bounds = CGRect(x: 0, y: 0, width: side, height: side * left)
            if was > 0, left > 0, moving {
                let a = CABasicAnimation(keyPath: "bounds.size.height")
                a.fromValue = from
                a.duration = 0.4 * slow
                dark.add(a, forKey: "fill")
            }
            if was > 0, left == 0, moving, !calm { art.spring("transform.scale", 1.06, 1, time: 0.5, bounce: 0.4) }
        }
    }

    var front: (contents: Any?, colour: CGColor?)? { covers.first.map { ($0.layer.contents, $0.layer.backgroundColor) } }

    /// The cover is still in the air. The rest of the tile follows once it lands.
    func wait(_ base: CFTimeInterval, _ go: Double) {
        guard let entry else { return }
        hideFront()
        func appear(_ l: CALayer, _ at: Double, _ time: Double) {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0
            a.beginTime = base + at * slow
            a.duration = time * slow
            a.fillMode = .backwards
            l.add(a, forKey: "arrive")
        }
        let hero = entry.look == .hero
        for l in [title, sub, note] { appear(l, go + (hero ? 0.5 : 0.33), 0.3) }
        guard entry.look != .cover else { return }
        appear(art, go + 0.4, hero ? 0.01 : 0.25)
        guard hero else { return }
        // Its colours open out from behind the cover.
        let m = CALayer(), a = CABasicAnimation(keyPath: "bounds.size.width"), h = box.bounds.height
        m.backgroundColor = .black
        m.cornerRadius = 16
        m.anchorPoint = .zero
        m.bounds = CGRect(origin: .zero, size: box.bounds.size)
        a.fromValue = h
        a.beginTime = base + (go + 0.4) * slow
        a.duration = 0.45 * slow
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.22, 1)
        a.fillMode = .backwards
        m.add(a, forKey: "open")
        art.mask = m
    }

    func land() {
        art.mask = nil
        for l in [art, title, sub, note] { l.removeAnimation(forKey: "arrive") }
    }

    func away(_ gone: Bool) { if !isBlank { hide(gone) } }
    private func hide(_ gone: Bool) { for c in covers.prefix(max(1, entry?.picture.count ?? 1)) { c.layer.isHidden = gone } }

    var isWhole: Bool { isBlank || !covers.prefix(max(1, entry?.picture.count ?? 1)).contains { $0.layer.isHidden } }

    func hideFront() { covers.first?.layer.isHidden = true }

    func fade(_ o: Float) { for l in [title, sub] { l.opacity = o } }
    func fadeWords(from: Float, to: Float, _ time: Double = 0.2, after: Double? = nil) {
        for l in [title, sub] {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = after == nil ? l.presentation()?.opacity ?? from : from
            a.toValue = to
            a.duration = time * slow
            a.beginTime = to == 1 ? CACurrentMediaTime() + (after ?? 0.2) * slow : 0
            a.fillMode = .backwards
            l.opacity = to
            l.add(a, forKey: "opacity")
        }
    }
}

extension Entry {
    var picture: [Album] { look == .mosaic && covers.count > 3 ? Array(covers.prefix(4)) : Array(covers.prefix(1)) }
}

/// Tiles in a grid, or in one row. Only the ones near the screen exist.
final class Shelf: NSView {
    enum Shape { case grid(CGFloat), row(CGFloat) }
    static let gap: CGFloat = 24, line: CGFloat = 26, caption: CGFloat = 48

    private let model: Model
    private var tiles: [Int: Tile] = [:], spare: [Tile] = []
    private let ring = CALayer()
    private var side: CGFloat = 150, margin: CGFloat = 40, pressed: Int?, dipped: Tile?
    private(set) var entries: [Entry] = [], columns = 1
    /// Downloads, whose covers show how much of them is here.
    var keeps = false
    var shape: Shape
    var away: Int? { didSet { quietly { for (i, t) in tiles { t.away(i == away) } } } }
    var selected: Int? { didSet { quietly { circle() } } }

    init(model: Model, _ shape: Shape) {
        self.model = model
        self.shape = shape
        super.init(frame: .zero)
        wantsLayer = true
        ring.borderColor = .white
        ring.borderWidth = 3
        ring.isHidden = true
        ring.zPosition = 200
        layer!.addSublayer(ring)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var low: CGFloat? {
        didSet {
            guard low != oldValue, !gathering else { return }
            quietly {
                for (i, t) in tiles where i >= columns {
                    let y = rect(i).midY
                    if t.box.position.y != y { t.box.position.y = y }
                }
                if selected != nil { circle() }
            }
        }
    }
    private func lift(_ y: CGFloat) -> CGFloat {
        guard let low, y > 0 else { return 0 }
        let u = 1 - max(0, min(1, (low - y) / 220))
        return 27 * u * u
    }

    func rect(_ i: Int) -> CGRect {
        let tall = side + Self.caption
        if case .row = shape {
            let wide = side * 2 + 190, hero = entries.first?.look == .hero
            if hero, i == 0 { return CGRect(x: margin, y: 8, width: wide, height: tall) }
            return CGRect(x: margin + (hero ? wide + 20 : 0) + CGFloat(hero ? i - 1 : i) * (side + 20), y: 8, width: side, height: tall)
        }
        let y = CGFloat(i / columns) * (tall + Self.line)
        return CGRect(x: margin + CGFloat(i % columns) * (side + Self.gap), y: y + lift(y), width: side, height: tall)
    }

    func cover(_ i: Int) -> CGRect {
        let r = rect(i), e = entries[i]
        return Tile.front(e.look, r.size, covers: e.covers.count).offsetBy(dx: r.minX, dy: r.minY)
    }

    func picture(_ i: Int) -> CGRect {
        let r = rect(i)
        return entries[i].picture.count < 4 ? cover(i) : CGRect(x: r.minX, y: r.minY, width: r.width, height: r.width)
    }

    func arrange(width: CGFloat) -> CGSize {
        zoom = nil
        margin = (width * 0.05).rounded()
        var size: CGSize
        switch shape {
        case .grid(let least):
            (columns, side) = across(least, width)
            size = CGSize(width: width, height: CGFloat((entries.count + columns - 1) / columns) * (side + Self.caption + Self.line))
        case .row(let s):
            side = s
            columns = max(1, entries.count)
            size = CGSize(width: entries.isEmpty ? width : rect(entries.count - 1).maxX + margin, height: s + Self.caption + 16)
        }
        // Covers on their way back into a stack finish the trip, whatever the page does around them.
        if gathering { return size }
        quietly {
            for (i, t) in tiles { entries.indices.contains(i) ? put(t, i) : drop(i) }
            circle()
        }
        return size
    }

    /// How many covers fit across, and how large that makes them.
    private func across(_ least: CGFloat, _ width: CGFloat) -> (Int, CGFloat) {
        let m = (width * 0.05).rounded(), n = max(1, Int((width - 2 * m + Self.gap) / (least + Self.gap)))
        return (n, (width - 2 * m - CGFloat(n - 1) * Self.gap) / CGFloat(n))
    }
    func side(_ least: CGFloat) -> CGFloat { across(least, bounds.width).1 }

    /// Covers changing size. Every place in the grid grows or shrinks where it is, and the covers in it change as it goes.
    private struct Zoom {
        /// The covers that are leaving, and the places they're in.
        var going: [(tile: Tile, row: Int, column: Int)] = []
        /// One row stays where you were looking. `y` is where it was when this began.
        var row = 0, y: CGFloat = 0, from: CGFloat = 0
        var size = Motion()
    }
    private var zoom: Zoom?
    private var held: (index: Int, scrolled: CGFloat)?
    private var tall: CGFloat { side + Self.caption + Self.line }

    /// How large the covers are at this moment, and how fast that's changing.
    var sizeNow: (at: CGFloat, speed: CGFloat) { zoom?.size.value(CACurrentMediaTime()) ?? (side, 0) }

    private func spot(_ row: Int, _ column: Int, _ s: CGFloat) -> CGPoint {
        var y = CGFloat(row) * tall
        if let z = zoom, s != side {
            let rest = CGFloat(z.row) * tall, left = abs(z.from - side) < 0.01 ? 0 : (s - side) / (z.from - side)
            y = rest + (z.y - rest) * left + CGFloat(row - z.row) * (s + Self.caption + Self.line)
        }
        return CGPoint(x: margin + CGFloat(column) * (s + Self.gap), y: y + lift(y))
    }
    private func middle(_ t: Tile, _ p: CGPoint) -> CGPoint { CGPoint(x: p.x + t.box.bounds.width / 2, y: p.y + t.box.bounds.height / 2) }
    private var placed: [(tile: Tile, row: Int, column: Int)] { tiles.map { ($1, $0 / columns, $0 % columns) } + (zoom?.going ?? []) }

    /// Lays the grid out for another size, but leaves it looking as it does now. `settle` lays out the page, and scrolls it by as much as it's given.
    func resize(_ least: CGFloat, height: CGFloat, scrolled: CGFloat, settle: (CGFloat) -> CGFloat) {
        let now = sizeNow.at, was = columns, (n, _) = across(least, bounds.width), top = frame.minY - scrolled
        shape = .grid(least)
        guard n != was, !entries.isEmpty, !gathering else { _ = settle(0); return }
        if held?.scrolled != scrolled { held = (min(entries.count - 1, max(0, Int(((60 - top - side / 2) / tall).rounded(.up))) * was), scrolled) }
        let i = held!.index, row = i / was, shift = i / n - row, here = spot(row, 0, now).y, rest = CGFloat(row) * tall
        var old = placed.filter { p in !p.tile.box.isHidden }
        let leftAlready = Set(leaving.map { ObjectIdentifier($0) })
        quietly {
            let before = tiles
            tiles = [:]
            for (j, t) in before where j < was && shift == 0 && row == 0 && j < n { tiles[j] = t }
            let stay = Set(tiles.values.map { ObjectIdentifier($0) })
            old.removeAll { stay.contains(ObjectIdentifier($0.tile)) }
            zoom = nil
            columns = n
            let moved = settle(CGFloat(i / n) * (self.side(least) + Self.caption + Self.line) - rest)
            held = (i, scrolled + moved)
            zoom = Zoom(going: old.map { ($0.tile, $0.row + shift, $0.column) }, row: i / n, y: here + moved, from: now, size: Motion(from: now, to: now))
            var full: Set<Int> = []
            for (t, r, c) in zoom!.going where !leftAlready.contains(ObjectIdentifier(t)) {
                let j = r * n + c, covered = c < n && r >= 0 && tiles[j] != nil
                if covered { full.insert(j) }
                t.box.zPosition = 0
                t.fadeWords(from: 1, to: 0, 0.12)
                // The old cover stays solid until the new one hides it, so the page never darkens.
                leave(t, from: (t.box.presentation() ?? t.box).opacity, covered ? 0.1 : 0.2, after: covered ? 0.2 : 0.01)
            }
            for (j, t) in tiles where !stay.contains(ObjectIdentifier(t)) {
                t.box.zPosition = 1
                t.box.fade(from: 0, to: 1, full.contains(j) ? 0.2 : 0.26)
                t.fadeWords(from: 0, to: 1, 0.2, after: 0.08)
            }
            circle()
            if selected != nil { ring.fade(from: 0, to: 1, 0.2, after: 0.2) }
        }
        hold(now)
    }

    /// Draws every cover at a size between two of the grid's own, under your fingers.
    func hold(_ s: CGFloat) {
        if zoom == nil { zoom = Zoom(from: side) }
        zoom!.size = Motion(from: s, to: s)
        quietly {
            for (t, r, c) in placed {
                t.box.removeAnimation(forKey: "position")
                t.box.position = middle(t, spot(r, c, s))
                t.scale(s / t.box.bounds.width)
            }
        }
    }

    /// Carries on from there to the grid's own size.
    func release(_ speed: CGFloat = 0) {
        guard zoom != nil else { return }
        let s = sizeNow.at, way = side - s, push = abs(way) < 0.5 ? 0 : min(30, max(-30, speed / way)), time = 0.42
        quietly {
            for (t, r, c) in placed {
                let w = t.box.bounds.width
                t.box.spring("position", middle(t, spot(r, c, s)), middle(t, spot(r, c, side)), time: time, velocity: push)
                t.scale(from: s / w, to: side / w, velocity: push, time: time)
            }
        }
        zoom!.size = Motion(from: s, to: side, speed: push * way, start: CACurrentMediaTime(), time: time)
        CATransaction.flush()
    }

    func shows(_ e: [Entry]) -> Bool { e.count == entries.count && zip(e, entries).allSatisfy { $0.go == $1.go && $0.title == $1.title && $0.sub == $1.sub && $0.look == $1.look && $0.paused == $1.paused && $0.covers == $1.covers } }

    private var watch = 0, asked = false
    /// Draws how far each download is, now and whenever that changes.
    private func follow(moving: Bool) {
        watch += 1
        let mine = watch
        withObservationTracking {
            for t in tiles.values { if let e = t.entry { let (left, words) = model.arriving(e.go); t.arriving(left, words, calm: model.calm, moving: moving) } }
        } onChange: { [weak self] in
            DispatchQueue.main.async { if let self, self.watch == mine { self.follow(moving: true) } }
        }
    }

    func show(_ e: [Entry]) {
        entries = e
        away = nil
        quietly { for i in Array(tiles.keys) { drop(i) } }
    }

    func loose(in page: NSView) -> [Flight.Loose] {
        tiles.sorted { $0.key < $1.key }.compactMap { i, t in
            let r = page.convert(cover(i), from: self)
            guard i != away, r.intersects(page.bounds), let f = t.front else { return nil }
            return .init(contents: f.contents, colour: f.colour, rect: r, corner: entries[i].look == .face ? r.width / 2 : coverCorner)
        }
    }
    private var flying = false

    func seats(in page: NSView, row: Int) -> [Flight.Seat] {
        flying = true
        return tiles.compactMap { i, t in
            let r = page.convert(cover(i), from: self)
            guard r.intersects(page.bounds), let a = entries[i].covers.first else { return nil }
            return .init(album: a, rect: r, hero: entries[i].look == .hero, order: 2 * i + row) { t.wait($0, $1) }
        }
    }
    func land() { flying = false; quietly { for (i, t) in tiles { t.land(); t.away(i == away) } } }

    private var leaving: [Tile] = []
    private var kept: Set<ObjectIdentifier> = []

    /// Swaps the entries. In a new order, each tile blends into the one that takes its place. With some added or taken out, what stays moves to its new place and the rest fades. `settle` lays the page out again, back at its top.
    func change(to e: [Entry], scrolled y: CGFloat, height: CGFloat, settle: () -> Void) {
        if e.count == entries.count { return blend(into: e, scrolled: y, height: height, settle: settle) }
        let view = CGRect(x: 0, y: y - 140, width: bounds.width, height: height + 140)
        var was: [Go: (Tile, CGPoint, Float)] = [:]
        for (i, t) in tiles where rect(i).intersects(view) {
            let l = t.box.presentation() ?? t.box
            was[entries[i].go] = (t, CGPoint(x: l.position.x, y: l.position.y - y), l.opacity)
        }
        let used = Set(was.values.map { ObjectIdentifier($0.0) })
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for t in tiles.values where !used.contains(ObjectIdentifier(t)) { t.box.isHidden = true; spare.append(t) }
        tiles = [:]
        entries = e
        away = nil
        // The tiles that stay keep their layers, so their covers don't have to be fetched again.
        for (i, x) in e.enumerated().prefix(columns * (Int(height / 60) + 2)) {
            if let (t, _, _) = was[x.go], tiles[i] == nil { tiles[i] = t }
        }
        let stay = Set(tiles.values.map { ObjectIdentifier($0) })
        kept = stay
        settle()
        kept = []
        let screen = CGRect(x: 0, y: -140, width: bounds.width, height: height + 140)
        for (i, t) in tiles {
            t.box.zPosition = 1
            let to = t.box.position
            if let (_, from, o) = was[e[i].go] {
                if !model.calm, abs(from.x - to.x) + abs(from.y - to.y) > 0.5 { t.box.spring("position", from, to, time: 0.42) }
                if o < 0.99 { t.box.fade(from: o, to: 1, 0.15) }
            } else if rect(i).intersects(screen) {
                t.box.fade(from: 0, to: 1, 0.22, after: 0.09)
                if !model.calm { t.box.spring("transform.scale", 0.92, 1, time: 0.36) }
            }
        }
        for (t, from, o) in was.values where !stay.contains(ObjectIdentifier(t)) {
            t.box.removeAllAnimations()
            t.box.zPosition = 0
            t.box.position = from
            leave(t, from: o, 0.14)
        }
        CATransaction.commit()
    }

    private func blend(into e: [Entry], scrolled y: CGFloat, height: CGFloat, settle: () -> Void) {
        let view = CGRect(x: 0, y: y - 140, width: bounds.width, height: height + 140)
        // Scrolled down, the old rows and the new ones line up and slide to the top together.
        let off = y < 1 || model.calm ? 0 : y.remainder(dividingBy: side + Self.caption + Self.line), aligned = y < 1 || !model.calm
        quietly {
            var old: [(Tile, CGPoint, Float)] = [], same: [Int: Tile] = [:]
            for (i, t) in tiles {
                let l = t.box.presentation() ?? t.box
                if y < 1, e[i].go == entries[i].go { same[i] = t } else if rect(i).intersects(view) { old.append((t, CGPoint(x: l.position.x, y: l.position.y - y), l.opacity)) } else { t.box.isHidden = true; spare.append(t) }
            }
            tiles = same
            entries = e
            away = nil
            kept = Set(same.values.map { ObjectIdentifier($0) })
            settle()
            let screen = CGRect(x: 0, y: -140, width: bounds.width, height: height + 140)
            for (i, t) in tiles where !kept.contains(ObjectIdentifier(t)) && rect(i).intersects(screen) {
                t.box.zPosition = 1
                t.box.fade(from: 0, to: 1, 0.26)
                t.fadeWords(from: 0, to: 1, 0.2, after: 0.08)
                if abs(off) > 0.5 { t.box.spring("position", CGPoint(x: t.box.position.x, y: t.box.position.y - off), t.box.position, time: 0.36) }
            }
            kept = []
            for (t, from, o) in old {
                t.box.removeAllAnimations()
                t.box.zPosition = 0
                t.box.position = CGPoint(x: from.x, y: from.y + off)
                if abs(off) > 0.5 { t.box.spring("position", from, t.box.position, time: 0.36) }
                t.fadeWords(from: 1, to: 0, 0.14)
                // The old cover stays solid until the new one hides it, so the page never darkens.
                let covered = aligned && t.box.frame.minY > -side / 2
                leave(t, from: o, 0.12, after: covered ? 0.2 : 0.01)
            }
        }
    }

    private func leave(_ t: Tile, from o: Float, _ time: Double, after: Double = 0) {
        leaving.append(t)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else { return }
            quietly { t.box.isHidden = true }
            leaving.removeAll { $0 === t }
            zoom?.going.removeAll { $0.tile === t }
            spare.append(t)
        }
        t.box.fade(from: o, to: 0, time, after: after)
        if after == 0, !model.calm { t.box.spring("transform.scale", 1, 0.92, time: 0.2) }
        CATransaction.commit()
    }

    var stray: Int {
        let bad = tiles.filter { i, t in !entries.indices.contains(i) || t.entry?.go != entries[i].go || t.box.isHidden || t.box.opacity != 1 || i != away && !t.isWhole || abs(t.box.frame.minX - rect(i).minX) + abs(t.box.frame.minY - rect(i).minY) > 0.5 }.count
        let boxes = (layer!.sublayers ?? []).filter { $0 !== ring && !$0.isHidden }.count
        return bad + abs(boxes - tiles.count) + leaving.count
    }

    var why: String {
        let bad = tiles.filter { i, t in !entries.indices.contains(i) || t.entry?.go != entries[i].go || t.box.isHidden || t.box.opacity != 1 || abs(t.box.frame.minX - rect(i).minX) + abs(t.box.frame.minY - rect(i).minY) > 0.5 }
        let mine = Set(tiles.values.map { ObjectIdentifier($0.box) }), extra = (layer!.sublayers ?? []).filter { $0 !== ring && !$0.isHidden && !mine.contains(ObjectIdentifier($0)) }
        return "wrong \(bad.map { ($0.key, $0.value.entry?.title ?? "-", $0.value.box.frame, rect($0.key), $0.value.box.isHidden, $0.value.box.opacity) }), extra \(extra.map(\.frame)), leaving \(leaving.count)"
    }

    func fill(_ view: CGRect) {
        guard !entries.isEmpty, !gathering else { return }
        let near: Range<Int>
        if case .row = shape {
            // A row is short, so only its far end waits.
            near = 0..<min(entries.count, Int((view.maxX + 400) / (side + 20)) + 1)
        } else {
            let step = side + Self.caption + Self.line
            let first = max(0, Int(view.minY / step) - 1) * columns
            near = min(first, entries.count)..<max(min(first, entries.count), min(entries.count, (max(0, Int(view.maxY / step)) + 2) * columns))
        }
        quietly {
            for i in Array(tiles.keys) where !near.contains(i) { drop(i) }
            for i in near where tiles[i] == nil {
                let t = spare.popLast() ?? Tile()
                tiles[i] = t
                put(t, i)
                if t.box.superlayer == nil { layer!.addSublayer(t.box) }
                t.box.isHidden = false
            }
        }
    }

    private func put(_ t: Tile, _ i: Int) {
        t.box.removeAllAnimations()
        t.box.transform = CATransform3DIdentity
        t.box.opacity = 1
        let r = rect(i), e = entries[i]
        if kept.contains(ObjectIdentifier(t)), let was = t.entry, was.go == e.go, was.sub == e.sub, was.look == e.look, t.box.bounds.size == r.size { t.box.frame = r } else { t.set(e, r, model) }
        t.away(i == away)
        if flying { t.hideFront() }
        guard keeps else { return }
        let (left, words) = model.arriving(e.go)
        t.arriving(left, words, calm: model.calm, moving: false)
        // Once for all the tiles put in place together.
        if asked { return }
        asked = true
        DispatchQueue.main.async { [weak self] in self?.asked = false; self?.follow(moving: false) }
    }

    private func drop(_ i: Int) {
        guard let t = tiles.removeValue(forKey: i) else { return }
        t.box.isHidden = true
        spare.append(t)
    }

    private func circle() {
        guard let selected, entries.indices.contains(selected) else { return ring.isHidden = true }
        let r = rect(selected), hero = entries[selected].look == .hero
        ring.isHidden = false
        ring.cornerRadius = hero ? 21 : entries[selected].look == .face ? r.width / 2 + 6 : 11
        ring.frame = (hero ? r : entries[selected].look == .stack ? cover(selected) : CGRect(x: r.minX, y: r.minY, width: r.width, height: r.width)).insetBy(dx: -6, dy: -6)
    }

    func seen(_ id: String?) -> CGRect? { tiles.values.first { $0.entry?.covers.first?.id == id && !$0.box.isHidden && $0.box.animation(forKey: "transform") != nil }?.box.presentation().map { let k = $0.transform.m11, f = $0.frame; return CGRect(x: f.minX, y: f.minY, width: side * k, height: side * k) } }
    var topCover: String? { tiles.values.max { $0.box.zPosition < $1.box.zPosition }?.entry?.covers.first?.id }

    /// While its records gather into a stack, their page is on its way out, and nothing may be taken away.
    private var gathering = false

    /// A stack opens out into its records, or its records gather back into the stack. The page can be in another order than the stack, so the stack says which record is on its front.
    func fan(_ stack: CGRect, front: Album?, out: Bool, done: @escaping () -> Void) {
        gathering = !out
        var top = entries.firstIndex { $0.covers.first?.id == front?.id }
        if top == nil, !out, let front {
            // A filter can hide the front record. It still has to be there when the stack closes.
            entries.append(Entry(go: .artist(""), title: "", sub: "", covers: [front], look: .cover))
            top = entries.count - 1
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(done)
        // The front record may be further down the page than what's on screen.
        if let top, tiles[top] == nil {
            let t = spare.popLast() ?? Tile()
            tiles[top] = t
            put(t, top)
            if t.box.superlayer == nil { layer!.addSublayer(t.box) }
            t.box.isHidden = false
        }
        for (i, t) in tiles {
            let r = rect(i), k = stack.width / side, isTop = i == (top ?? 0)
            let dx = stack.midX - r.midX, dy = stack.midY - r.midY + k * (r.height - side) / 2
            let packed = CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), k, k, 1)
            // From far down a long page it would fly past too fast to see, so it starts just outside the screen.
            let near = isTop && !out && !visibleRect.isEmpty ? min(max(r.minY, visibleRect.minY - r.height), visibleRect.maxY) - r.minY : 0
            let from = t.box.animation(forKey: "transform") == nil ? (out ? packed : CATransform3DMakeTranslation(0, near, 0)) : t.box.presentation()?.transform ?? packed
            t.box.zPosition = isTop ? 101 : CGFloat(100 - i)
            t.box.spring("transform", from, out ? CATransform3DIdentity : packed, time: 0.34)
            if !isTop, i > 2 { t.box.spring("opacity", t.box.animation(forKey: "opacity") == nil ? (out ? 0 : 1) : t.box.presentation()?.opacity ?? 0, out ? 1 : 0, time: out ? 0.22 : 0.18) }
            // By then the covers are far enough apart for their words not to cross.
            t.fadeWords(from: out ? 0 : 1, to: out ? 1 : 0, after: out ? 0.3 : nil)
        }
        CATransaction.commit()
        CATransaction.flush()
    }

    private func hit(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        return tiles.keys.first { rect($0).contains(p) }
    }
    private func dip(_ t: Tile?) {
        guard t !== dipped else { return }
        dipped?.dip(false)
        t?.dip(true)
        dipped = t
    }
    override func mouseDown(with e: NSEvent) {
        pressed = hit(e)
        if !model.calm { dip(pressed.flatMap { tiles[$0] }) }
        // The picture sets off now, so it's usually here when you let go.
        if let i = pressed, entries[i].look == .face, case .artist(let a) = entries[i].go { model.fetch(a) }
    }
    func pressedSize(_ i: Int) -> CGFloat { tiles[i]?.size ?? 0 }
    override func mouseDragged(with e: NSEvent) { if let i = pressed, !model.calm { dip(hit(e) == i ? tiles[i] : nil) } }
    override func mouseUp(with e: NSEvent) {
        dip(nil)
        if let i = pressed, i == hit(e) {
            if e.modifierFlags.contains(.shift) { model.enqueue(self, i) } else if e.modifierFlags.contains(.command) { model.start(self, i) } else { model.go(self, i) }
        }
        pressed = nil
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        hit(e).flatMap(menu(at:))
    }

    private func menu(at i: Int) -> NSMenu? {
        let m = NSMenu(), go = entries[i].go
        if go == .new { return nil }
        m.addItem(Choice.item(Say.play) { [model, unowned self] in model.start(self, i) })
        m.addItem(Choice.item(Say.playNext) { [model, unowned self] in model.enqueue(self, i, next: true) })
        m.addItem(Choice.item(Say.addToQueue) { [model, unowned self] in model.enqueue(self, i) })
        if case .record(let r) = go {
            if r.kind == .album, !model.offline { m.addItem(model.addItem(model.songs(r))) }
            if let p = model.playlist(r), p.yours, !model.offline {
                m.addItem(.separator())
                m.addItem(Choice.item(Say.renameMenu) { [model] in model.question = .rename(p) })
                m.addItem(Choice.item(Say.deletePlaylistMenu) { [model] in model.question = .delete(p) })
            }
        }
        let l: [Portable.Keeping] = switch go {
        case .record(let r): model.keeping(r)
        case .artist(let a) where keeps: model.keeping(radio: a, tile: true)
        default: []
        }
        if !l.isEmpty { m.addItem(.separator()) }
        for k in l { m.addItem(Choice.item(k.name, k.act)) }
        return m
    }

    var name = ""
    private var spoken: [Go: Spoken] = [:]
    override func isAccessibilityElement() -> Bool { !entries.isEmpty }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { name }
    override func accessibilityChildren() -> [Any]? {
        var all: [Go: Spoken] = [:]
        let l = entries.enumerated().map { i, e in
            let s = spoken[e.go] ?? Spoken(self)
            s.label = { [weak self] in self?.keeps == true ? self!.model.arriving(e.go).1.map { "\(e.spoken), \($0)" } ?? e.spoken : e.spoken }
            s.place = { [weak self] in if let self, entries.indices.contains(i) { window?.convertToScreen(convert(rect(i), to: nil)) ?? .zero } else { .zero } }
            s.act = { [weak self] in if let self { model.view?.pages.current.pick(self, i); model.go(self, i) } }
            s.pick = { [weak self] in if let self { model.view?.pages.current.pick(self, i) } }
            s.isPicked = { [weak self] in self?.selected == i }
            s.menu = { [weak self] in self?.menu(at: i) }
            all[e.go] = s
            return s
        }
        spoken = all
        return l
    }
}

extension Entry {
    var spoken: String { [title, sub, note].filter { !$0.isEmpty }.joined(separator: ", ").replacingOccurrences(of: dot, with: ", ") }
}
