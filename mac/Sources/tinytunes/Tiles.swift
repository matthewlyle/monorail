import AppKit

/// One tile's layers. They're used again for another entry when it scrolls away.
final class Tile {
    let box = CALayer()
    private let art = CALayer(), title = words(15, .semibold, .white), sub = words(14, .regular, NSColor(white: 0.67, alpha: 1)), note = words(16, .regular, .white)
    private var covers: [CoverBox] = []
    private(set) var entry: Entry?

    init() {
        art.masksToBounds = true
        for l in [art, title, sub, note] { box.addSublayer(l) }
        title.isWrapped = false
    }

    /// Where the cover that flies into the window sits, inside the tile.
    static func front(_ look: Entry.Look, _ size: CGSize, covers: Int) -> CGRect {
        switch look {
        case .cover, .face: CGRect(x: 0, y: 0, width: size.width, height: size.width)
        case .mosaic: CGRect(x: 0, y: 0, width: covers < 4 ? size.width : size.width / 2, height: covers < 4 ? size.width : size.width / 2)
        case .stack: CGRect(x: 0, y: size.width * 0.11, width: size.width * 0.89, height: size.width * 0.89)
        case .hero: CGRect(x: 0, y: 0, width: size.height, height: size.height)
        }
    }

    /// The cover gives a little under the pointer. A hero's words are on its picture, so they move too.
    func dip(_ on: Bool) {
        let l = entry?.look == .hero ? box : art, from = l.presentation()?.value(forKeyPath: "transform.scale") ?? 1
        quietly { l.spring("transform.scale", from, on ? 0.965 : 1, time: on ? 0.16 : 0.3, bounce: on ? 0 : 0.2) }
    }

    var size: CGFloat { let l = entry?.look == .hero ? box : art; return (l.animation(forKey: "transform.scale") == nil ? l : l.presentation() ?? l).transform.m11 }

    func set(_ e: Entry, _ r: CGRect, _ model: Model) {
        art.removeAnimation(forKey: "transform.scale")
        art.transform = CATransform3DIdentity
        let wasHero = entry?.look == .hero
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
        for i in 0..<min(n, e.covers.count) {
            let c = covers[i]
            switch e.look {
            case .cover, .hero, .face: c.frame = f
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

    /// What the front cover shows, for one that flies off by itself.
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

    /// What has flown into the window isn't in the grid too: the cover, or all four of a playlist's.
    func away(_ gone: Bool) { for c in covers.prefix(max(1, entry?.four.count ?? 1)) { c.layer.isHidden = gone } }

    /// For the checks: every cover it should show is there.
    var isWhole: Bool { !covers.prefix(max(1, entry?.four.count ?? 1)).contains { $0.layer.isHidden } }

    /// Only the front cover flies in when the library changes.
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
    /// A playlist's four covers, when its picture is made of them.
    var four: [Album] { look == .mosaic && covers.count > 3 ? Array(covers.prefix(4)) : [] }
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

    /// The bottom of the window, on a page whose rows rise into place as they come in.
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

    /// The whole tile.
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

    /// The cover inside the tile that grows into the window.
    func cover(_ i: Int) -> CGRect {
        let r = rect(i), e = entries[i]
        return Tile.front(e.look, r.size, covers: e.covers.count).offsetBy(dx: r.minX, dy: r.minY)
    }

    /// All of the picture on the tile, which is more than the front cover when there are four.
    func picture(_ i: Int) -> CGRect {
        let r = rect(i)
        return entries[i].four.isEmpty ? cover(i) : CGRect(x: r.minX, y: r.minY, width: r.width, height: r.width)
    }

    /// Fits the tiles to a width, and says how much room they need.
    func arrange(width: CGFloat) -> CGSize {
        margin = (width * 0.05).rounded()
        var size: CGSize
        switch shape {
        case .grid(let least):
            columns = max(1, Int((width - 2 * margin + Self.gap) / (least + Self.gap)))
            side = (width - 2 * margin - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)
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

    func show(_ e: [Entry]) {
        entries = e
        away = nil
        quietly { for i in Array(tiles.keys) { drop(i) } }
    }

    /// The front covers in view, and where they are in the window.
    func loose(in page: NSView) -> [Flight.Loose] {
        tiles.sorted { $0.key < $1.key }.compactMap { i, t in
            let r = page.convert(cover(i), from: self)
            guard i != away, r.intersects(page.bounds), let f = t.front else { return nil }
            return .init(contents: f.contents, colour: f.colour, rect: r, corner: entries[i].look == .face ? r.width / 2 : coverCorner)
        }
    }
    /// Its covers are in the air, on their way in or out.
    private var flying = false

    /// Places for covers that are about to be dealt out.
    func seats(in page: NSView, row: Int) -> [Flight.Seat] {
        flying = true
        return tiles.compactMap { i, t in
            let r = page.convert(cover(i), from: self)
            guard r.intersects(page.bounds), let a = entries[i].covers.first else { return nil }
            return .init(album: a, rect: r, hero: entries[i].look == .hero, order: 2 * i + row) { t.wait($0, $1) }
        }
    }
    func land() { flying = false; quietly { for (i, t) in tiles { t.land(); t.away(i == away) } } }

    /// Tiles still fading out after a change.
    private var leaving: [Tile] = []
    /// Tiles that already show the right record and only have to move.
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
            spare.append(t)
        }
        t.box.fade(from: o, to: 0, time, after: after)
        if after == 0, !model.calm { t.box.spring("transform.scale", 1, 0.92, time: 0.2) }
        CATransaction.commit()
    }

    /// For the checks: tiles that aren't where they belong, or are shown twice.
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

    /// For the checks: where a record's tile is on screen right now.
    func seen(_ id: String?) -> CGRect? { tiles.values.first { $0.entry?.covers.first?.id == id && !$0.box.isHidden && $0.box.animation(forKey: "transform") != nil }?.box.presentation().map { let k = $0.transform.m11, f = $0.frame; return CGRect(x: f.minX, y: f.minY, width: side * k, height: side * k) } }
    /// For the checks: the cover on top while a stack opens or closes.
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
            // The stack's place, measured from this tile's middle to its cover's middle.
            let dx = stack.midX - r.midX, dy = stack.midY - r.midY + k * (r.height - side) / 2
            let packed = CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), k, k, 1)
            // From far down a long page it would fly past too fast to see, so it starts just outside the screen.
            let near = isTop && !out && !visibleRect.isEmpty ? min(max(r.minY, visibleRect.minY - r.height), visibleRect.maxY) - r.minY : 0
            let from = t.box.animation(forKey: "transform") == nil ? (out ? packed : CATransform3DMakeTranslation(0, near, 0)) : t.box.presentation()?.transform ?? packed
            t.box.zPosition = isTop ? 101 : CGFloat(100 - i)
            t.box.spring("transform", from, out ? CATransform3DIdentity : packed, time: 0.34)
            if !isTop, i > 2 { t.box.spring("opacity", t.box.animation(forKey: "opacity") == nil ? (out ? 0 : 1) : t.box.presentation()?.opacity ?? 0, out ? 1 : 0, time: out ? 0.22 : 0.18) }
            t.fadeWords(from: out ? 0 : 1, to: out ? 1 : 0)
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
    /// For the checks: how large a tile's cover is on screen right now.
    func pressedSize(_ i: Int) -> CGFloat { tiles[i]?.size ?? 0 }
    /// Off the tile, letting go does nothing, so it comes back up.
    override func mouseDragged(with e: NSEvent) { if let i = pressed, !model.calm { dip(hit(e) == i ? tiles[i] : nil) } }
    override func mouseUp(with e: NSEvent) {
        dip(nil)
        if let i = pressed, i == hit(e) {
            if e.modifierFlags.contains(.shift) { model.enqueue(self, i) } else if e.modifierFlags.contains(.command) { model.start(entries[i].go) } else { model.go(self, i) }
        }
        pressed = nil
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        guard let i = hit(e) else { return nil }
        let m = NSMenu(), go = entries[i].go
        m.addItem(Choice.item("Play") { [model] in model.start(go) })
        m.addItem(Choice.item("Play Next") { [model, unowned self] in model.enqueue(self, i, next: true) })
        m.addItem(Choice.item("Add to Queue") { [model, unowned self] in model.enqueue(self, i) })
        return m
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityChildren() -> [Any]? {
        tiles.keys.sorted().map { i in
            let e = entries[i]
            return Spoken([e.title, e.sub, e.note].filter { !$0.isEmpty }.joined(separator: ", "), window?.convertToScreen(convert(rect(i), to: nil)) ?? .zero, self) { [model, unowned self] in model.go(self, i) }
        }
    }
}
