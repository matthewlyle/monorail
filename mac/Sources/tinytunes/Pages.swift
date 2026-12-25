import AppKit
import SwiftUI

struct Heading {
    var title: String
    var count: Int? = nil
    var back: (() -> Void)? = nil
    var sorts = false
    /// Words for an empty page.
    var none: String?
    /// Which list it is, because each has an order of its own.
    var list: Tab?

    static func list(_ t: Tab, back: (() -> Void)? = nil) -> Heading { Heading(title: t.name, back: back, sorts: true, list: t) }
}

final class Flipped: NSView { override var isFlipped: Bool { true } }

/// What scrolls under the top of the window blurs and fades out. macOS's own version of this draws nothing on a page like ours.
final class Edge: NSView {
    let tall: CGFloat
    private let blur = NSVisualEffectView(), fade = CAGradientLayer()

    init(tall: CGFloat, solid: Bool) {
        self.tall = tall
        super.init(frame: .zero)
        wantsLayer = true
        blur.blendingMode = .withinWindow
        blur.material = .hudWindow
        blur.state = .active
        blur.maskImage = NSImage(size: NSSize(width: 4, height: tall), flipped: false) { r in
            NSGradient(colorsAndLocations: (.clear, 0), (.black.withAlphaComponent(0.5), 0.35), (.black, 0.7), (.black, 1))?.draw(in: r, angle: 90)
            return true
        }
        addSubview(blur)
        let top = NSView()
        top.wantsLayer = true
        fade.startPoint = CGPoint(x: 0.5, y: 1)
        fade.endPoint = CGPoint(x: 0.5, y: 0)
        fade.colors = (0...10).map { let t = 1 - CGFloat($0) / 10; return CGColor(gray: 0, alpha: (solid ? 1 : 0.84) * t * t * (3 - 2 * t)) }
        if solid { fade.locations = (0...10).map { NSNumber(value: 0.7 + 0.03 * Double($0)) } }
        top.layer!.addSublayer(fade)
        addSubview(top)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        for v in subviews { v.frame = bounds }
        quietly { fade.frame = bounds }
    }
    func show(_ much: CGFloat) {
        let a = max(0, min(1, much))
        if isHidden != (a == 0) { isHidden = a == 0 }
        if alphaValue != a { alphaValue = a }
    }
}

class Page: NSScrollView {
    let model: Model
    let paper = Flipped()
    fileprivate(set) var head: NSHostingView<AnyView>!
    let edge: Edge
    var shelves: [Shelf] { [] }
    /// Songs are being picked for a new playlist here.
    fileprivate(set) var picking: Start?

    init(model: Model, edge tall: CGFloat = 76, solid: Bool = false) {
        self.model = model
        edge = Edge(tall: tall, solid: solid)
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        scrollerKnobStyle = .light
        automaticallyAdjustsContentInsets = false
        // Below the queue button, and above the window's round corner.
        scrollerInsets = NSEdgeInsets(top: 48, left: 0, bottom: 12, right: 0)
        wantsLayer = true
        documentView = paper
        head = NSHostingView(rootView: AnyView(EmptyView()))
        head.sizingOptions = []
        head.safeAreaRegions = []
        paper.addSubview(head)
        addSubview(edge)
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// With a mouse, macOS would rather have a wide bar that's always there and takes room from the covers.
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    var inset: CGFloat { 84 }
    /// The grid whose covers change size, on pages that have one.
    var grid: Shelf? { nil }
    /// What moves along when the page scrolls to keep your place.
    var along: [NSView] { [head] }
    private var pinch: (size: CGFloat, speed: CGFloat, at: CFTimeInterval)?

    func resize(_ least: CGFloat) {
        guard let grid else { return }
        guard !model.calm, !isHiddenOrHasHiddenAncestor, window != nil, bounds.width > 0 else {
            grid.shape = .grid(least)
            return arrange()
        }
        let y = contentView.bounds.minY, was = along.map { $0.frame.minY - y }
        grid.resize(least, height: bounds.height, scrolled: y) { by in
            arrange()
            scroll(to: y + by)
            return contentView.bounds.minY - y
        }
        quietly {
            for (v, old) in zip(along, was) {
                let now = v.frame.minY - contentView.bounds.minY, l = v.layer!
                if abs(old - now) > 0.5, min(old, now) < bounds.height, max(old, now) + v.frame.height > 0 { l.spring("position", CGPoint(x: l.position.x, y: l.position.y + old - now), l.position, time: 0.42) }
            }
        }
        if pinch == nil { grid.release(grid.sizeNow.speed) }
    }

    /// The covers follow your fingers, and settle on the nearest size when you let go.
    override func magnify(with e: NSEvent) {
        guard let grid, !grid.entries.isEmpty else { return super.magnify(with: e) }
        pinched(e.magnification, e.phase, at: e.timestamp)
    }
    func pinched(_ much: CGFloat, _ phase: NSEvent.Phase, at t: CFTimeInterval) {
        guard let grid else { return }
        if model.calm {
            if phase == .began || pinch == nil { pinch = (0, 0, t) }
            pinch!.size += much
            if abs(pinch!.size) > 0.22 { model.zoom(pinch!.size > 0 ? 1 : -1); pinch!.size = 0 }
            if phase == .ended || phase == .cancelled { pinch = nil }
            return
        }
        if phase == .began || pinch == nil { pinch = (grid.sizeNow.at, 0, t) }
        let sides = Model.sizes.map(grid.side), low = sides.first!, high = sides.last!
        if much != 0 {
            let was = pinch!.size, now = min(high * 1.5, max(low * 0.6, was * (1 + much))), dt = max(0.004, t - pinch!.at)
            pinch = (now, pinch!.speed * 0.4 + (now - was) / dt * 0.6, t)
        }
        let s = pinch!.size, ends = phase == .ended || phase == .cancelled
        // Past the largest and smallest, it gives a little.
        let shown = s > high ? high + (s - high) * 0.25 : s < low ? low - (low - s) * 0.25 : s
        grid.hold(shown)
        let speed = t - pinch!.at > 0.08 ? 0 : pinch!.speed, want = ends ? shown + min(60, max(-60, speed * 0.12)) : shown
        var i = Model.sizes.firstIndex(of: model.coverSize) ?? 2
        while i > 0, want < sides[i - 1] + (sides[i] - sides[i - 1]) * (ends ? 0.5 : 0.7) || sides[i] == sides[i - 1] && want < sides[i] { i -= 1 }
        while i < sides.count - 1, want > sides[i] + (sides[i + 1] - sides[i]) * (ends ? 0.5 : 0.8), sides[i + 1] > sides[i] || want > sides[i] { i += 1 }
        if Model.sizes[i] != model.coverSize { model.zoom(to: Model.sizes[i]) }
        if ends { pinch = nil; grid.release(speed) }
    }
    func fadeHead() { NSAnimationContext.runAnimationGroup { $0.duration = 0.12 * slow; head.animator().alphaValue = 0 } }
    func moveUp() -> Bool { false }
    /// What can play has changed.
    func regather(moving: Bool) {}
    /// What's downloaded has changed.
    func kept(moving: Bool) {}

    @objc func moved() {
        edge.show((contentView.bounds.minY - 6) / 34)
        if model.titleFlying { model.view?.pages.scrolled(self) }
    }

    var title: TitleFlight.Shown? { nil }
    fileprivate func title(_ text: String, _ count: Int?) -> TitleFlight.Shown? {
        let y = contentView.bounds.minY
        return y > 60 ? nil : .init(text: text, x: (bounds.width * 0.05).rounded(), y: -y, count: count)
    }
    override func layout() {
        super.layout()
        edge.frame = CGRect(x: 0, y: isFlipped ? 0 : bounds.height - edge.tall, width: bounds.width, height: edge.tall)
        arrange()
    }
    func arrange() {}

    func scroll(to y: CGFloat) {
        contentView.setBoundsOrigin(NSPoint(x: 0, y: max(0, min(y, paper.frame.height - bounds.height))))
        reflectScrolledClipView(contentView)
    }

    func reveal(_ s: Shelf, _ i: Int) -> CGRect {
        let r = paper.convert(s.rect(i), from: s), y = contentView.bounds.minY, low = bounds.height - 100
        if r.minY - y < inset - 24 { scroll(to: r.minY - inset) } else if r.maxY - y > low { scroll(to: r.maxY - low) }
        if let rail = s.enclosingScrollView, rail !== self {
            let t = s.rect(i), x = rail.contentView.bounds.minX
            let to = t.minX - x < 40 ? t.minX - 60 : t.maxX - x > bounds.width - 40 ? t.maxX - bounds.width + 60 : x
            rail.contentView.setBoundsOrigin(NSPoint(x: max(0, min(to, s.frame.width - bounds.width)), y: 0))
        }
        return picture(s, i)
    }

    func shown(_ s: Shelf, _ i: Int) -> Int { _ = reveal(s, i); return i }

    func find(_ r: Record) -> (shelf: Shelf, at: Int)? {
        for s in shelves { if let i = s.entries.firstIndex(where: { $0.go == .record(r) }) { return (s, i) } }
        return nil
    }

    func place(_ s: Shelf, _ i: Int) -> CGRect { convert(s.cover(i), from: s) }
    func picture(_ s: Shelf, _ i: Int) -> CGRect { convert(s.picture(i), from: s) }

    func face(_ name: String) -> CGImage? {
        guard let e = shelves.lazy.flatMap(\.entries).first(where: { $0.look == .face && $0.go == .artist(name) }) else { return nil }
        return e.photo.map { model.art.ready(photo: $0) } ?? model.art.ready(e.covers[0], ArtStore.small)
    }
    func home() { for s in shelves { s.away = nil } }

    /// Moves the ring. It's instant, because arrow keys repeat.
    func move(_ dx: Int, _ dy: Int) {
        let all = shelves.filter { !$0.entries.isEmpty }
        guard let first = all.first else { return }
        guard let s = all.first(where: { $0.selected != nil }), let i = s.selected else {
            pick(first, 0)
            announce(first.entries[0].spoken)
            return
        }
        if dy < 0, moveUp() { return }
        var (to, j) = (s, i + dx)
        if dy != 0 {
            if case .grid = s.shape { j = i + dy * s.columns } else if let k = all.firstIndex(of: s), all.indices.contains(k + dy) {
                to = all[k + dy]
                j = min(i, to.entries.count - 1)
            }
        }
        j = min(max(j, 0), to.entries.count - 1)
        pick(to, j)
        announce(to.entries[j].spoken)
    }

    func pick(_ s: Shelf, _ i: Int) {
        guard s.entries.indices.contains(i) else { return }
        for x in shelves where x !== s { x.selected = nil }
        s.selected = i
        _ = reveal(s, i)
    }

    func activate() {
        if let s = shelves.first(where: { $0.selected != nil }), let i = s.selected {
            _ = reveal(s, i)
            model.go(s, i)
        }
    }

    func appear(_ on: Bool, time: Double = 0.12, done: @escaping () -> Void = {}) {
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = layer!.animation(forKey: "opacity") == nil ? (on ? 0 : 1) : layer!.presentation()?.opacity
        a.toValue = on ? 1 : 0
        a.duration = time * slow
        // Without this the page can show for one frame as it will be at the end.
        a.fillMode = .backwards
        layer!.opacity = on ? 1 : 0
        layer!.add(a, forKey: "opacity")
        CATransaction.commit()
    }
}

final class GridPage: Page {
    let shelf: Shelf
    let list: Tab?
    let filter: Filter?
    private let listing: PageList
    private var heading: Heading
    private let letter = CALayer(), mark = words(64, .bold, .white)
    private var last = (y: CGFloat(0), at: CFTimeInterval(0)), hide: DispatchWorkItem?
    override var shelves: [Shelf] { [shelf] }
    override var grid: Shelf? { shelf }
    override var title: TitleFlight.Shown? { heading.back == nil ? title(heading.title, filter?.isOn == true ? filter?.left : heading.count) : nil }

    init(model: Model, heading: Heading, _ listing: PageList, list: Tab? = nil, filters: Bool = false) {
        self.listing = listing
        self.heading = heading
        self.list = list
        filter = filters ? Filter() : nil
        shelf = Shelf(model: model, .grid(model.coverSize))
        shelf.name = heading.title
        super.init(model: model)
        paper.addSubview(shelf, positioned: .below, relativeTo: head)
        filter?.changed = { [weak self] in self?.show(moving: true) }
        letter.backgroundColor = CGColor(gray: 0.13, alpha: 0.94)
        letter.cornerRadius = 30
        letter.opacity = 0
        letter.zPosition = 50
        mark.alignmentMode = .center
        letter.addSublayer(mark)
        layer!.addSublayer(letter)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func regather(moving: Bool) { show(moving: moving) }
    /// The filter counts downloads, and the page can be showing only those.
    override func kept(moving: Bool) {
        guard let filter else { return }
        if filter.downloaded { show(moving: moving) } else { _ = model.entries(listing, .artist, filter) }
    }

    func show(moving: Bool = false) {
        let offline = model.offline
        var l = model.here(model.entries(listing, list.map(model.order) ?? .artist, filter))
        let was = (heading.count, isEmpty, heading.none)
        isEmpty = list == .playlists && l.isEmpty && !model.lists.library.albums.isEmpty && !offline
        heading.count = isEmpty ? nil : filter?.total ?? l.count
        heading.none = offline && l.isEmpty && filter?.isOn != true ? list.offline : nil
        heading.sorts = list != nil && !isEmpty && heading.none == nil
        if heading.count != was.0 || isEmpty != was.1 || heading.none != was.2 { top() }
        if list == .playlists, !l.isEmpty, !offline { l.append(.new) }
        place(l, moving: moving)
        if isEmpty { start() } else if starter != nil { starter?.removeFromSuperview(); (starter, picking) = (nil, nil) }
    }

    /// With no playlists yet, the page is where you make the first.
    private(set) var isEmpty = false
    private var starter: NSView?
    private func start() {
        guard isEmpty, starter == nil, !isHiddenOrHasHiddenAncestor else { return }
        let s = Start(model), v = model.starter(s, Say.firstPlaylist)
        (starter, picking) = (v, s)
        paper.addSubview(v)
        arrange()
    }
    override func viewDidUnhide() { super.viewDidUnhide(); start() }

    private func top(gone: Bool = false) { head.rootView = AnyView(HeadingView(heading: heading, filter: filter, gone: gone).environment(model)) }
    override func fadeHead() { top(gone: true) }

    private func place(_ l: [Entry], moving: Bool) {
        let y = contentView.bounds.minY
        shelf.selected = nil
        if moving, !isHidden {
            shelf.change(to: l, scrolled: y, height: bounds.height - 140) { arrange(); scroll(to: 0) }
        } else {
            shelf.show(l)
            arrange()
            if moving { scroll(to: 0) }
        }
        CATransaction.flush()
    }

    override func arrange() {
        guard bounds.width > 0 else { return }
        let s = shelf.arrange(width: bounds.width)
        head.frame = CGRect(x: 0, y: 0, width: bounds.width, height: needsRoom ? max(440, bounds.height) : 140)
        shelf.frame = CGRect(x: 0, y: 140, width: bounds.width, height: s.height)
        paper.setFrameSize(NSSize(width: bounds.width, height: max(bounds.height, 140 + s.height + 90)))
        shelf.fill(contentView.bounds.offsetBy(dx: 0, dy: -140))
        starter?.frame = CGRect(origin: .zero, size: bounds.size)
    }

    private var needsRoom: Bool { heading.sorts && model.sorting || filter?.isOpen(model) == true || filter.map { $0.isOn && $0.left == 0 } == true || heading.none != nil }

    override func moved() {
        super.moved()
        shelf.fill(contentView.bounds.offsetBy(dx: 0, dy: -140))
        point()
    }

    private func point() {
        let y = contentView.bounds.minY, now = CACurrentMediaTime(), speed = abs(y - last.y) / max(0.004, now - last.at)
        last = (y, now)
        guard heading.sorts, letter.opacity > 0 || speed > 2600, !shelf.entries.isEmpty else { return }
        let i = min(shelf.entries.count - 1, max(0, Int((y + bounds.height * 0.3 - 140) / (shelf.rect(shelf.columns).minY)) * shelf.columns))
        let text = shelf.entries[i].mark
        quietly {
            if mark.string as? String != text || letter.opacity == 0 {
                mark.string = text
                let w = max(120, mark.preferredFrameSize().width + 56)
                letter.frame = CGRect(x: (bounds.width - w) / 2, y: bounds.height * 0.44 - 60, width: w, height: 120)
                mark.frame = CGRect(x: 0, y: 21, width: w, height: 80)
            }
            if letter.opacity == 0 { letter.opacity = 1 }
        }
        hide?.cancel()
        let h = DispatchWorkItem { [letter] in
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            letter.opacity = 0
            CATransaction.commit()
        }
        hide = h
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: h)
    }
}

/// Picking the songs for another playlist.
final class StarterPage: Page {
    private let heading: Heading, starter: NSView

    init(model: Model, back: @escaping () -> Void) {
        heading = Heading(title: Say.newPlaylist, back: back)
        let s = Start(model)
        starter = model.starter(s, Say.noSongsYet)
        super.init(model: model)
        picking = s
        head.rootView = AnyView(HeadingView(heading: heading).environment(model))
        paper.addSubview(starter)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func arrange() {
        head.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 140)
        paper.setFrameSize(bounds.size)
        starter.frame = CGRect(origin: .zero, size: bounds.size)
    }
}

private final class Rail: NSScrollView {
    let shelf: Shelf
    init(model: Model) {
        shelf = Shelf(model: model, .row(150))
        super.init(frame: .zero)
        drawsBackground = false
        hasHorizontalScroller = false
        automaticallyAdjustsContentInsets = false
        verticalScrollElasticity = .none
        documentView = shelf
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func moved() { shelf.fill(contentView.bounds) }
    /// Sizes the row, and gives it its covers.
    func lay(_ side: CGFloat, width: CGFloat) {
        shelf.shape = .row(side)
        let s = shelf.arrange(width: width)
        frame.size = CGSize(width: width, height: s.height)
        shelf.frame = CGRect(origin: .zero, size: s)
        moved()
    }
    private var sideways = false
    override func scrollWheel(with e: NSEvent) {
        if e.phase == .began || e.phase.isEmpty && e.momentumPhase.isEmpty { sideways = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) }
        sideways ? super.scrollWheel(with: e) : nextResponder?.scrollWheel(with: e)
    }
}

final class HomePage: Page {
    private let again: Rail, saved: Rail, new: Rail
    /// Each row's name is a view of its own, so it can move together with the row.
    private var names: [ObjectIdentifier: NSHostingView<AnyView>] = [:]
    private var rest: [(list: Tab, rail: Rail)] = []
    override var shelves: [Shelf] { [again.shelf] + (saved.shelf.entries.isEmpty ? [] : [saved.shelf]) + [new.shelf] + rest.map(\.rail.shelf) }
    /// The rows whose covers fly in with a new library. The others fade in.
    var dealt: [Shelf] { [again.shelf, new.shelf] }
    override var title: TitleFlight.Shown? { title(model.libraryName, nil) }

    init(model: Model) {
        again = Rail(model: model)
        saved = Rail(model: model)
        new = Rail(model: model)
        super.init(model: model)
        saved.shelf.keeps = true
        for r in [again, saved, new] {
            r.wantsLayer = true
            paper.addSubview(r)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    var arriving = false {
        didSet {
            guard arriving != oldValue else { return }
            arrange()
            for r in rest + [(list: .home, rail: saved)] { quietly { r.rail.layer!.fade(from: arriving ? 0 : r.rail.layer!.opacity, to: arriving ? 0 : 1, 0.36) } }
        }
    }

    func show(_ a: [Entry], _ s: [Entry], _ n: [Entry], _ lists: [(Tab, [Entry])], moving: Bool = false) {
        slide(moving) { put in
            put(again, a)
            put(saved, s)
            put(new, n)
            show(lists, put)
        }
    }

    func show(saved l: [Entry], moving: Bool) { slide(moving) { put in put(saved, l) } }

    func show(_ lists: [(Tab, [Entry])]) { slide(false) { put in show(lists, put) } }

    /// Changes some rows. The rows under one that comes or goes slide to their new places.
    private func slide(_ moving: Bool, _ change: ((Rail, [Entry]) -> Void) -> Void) {
        let moving = moving && !isHiddenOrHasHiddenAncestor && window != nil && bounds.width > 0 && !arriving
        guard moving else {
            change { $0.shelf.show($1) }
            return arrange()
        }
        let side = Self.side(bounds.height), all = [again, saved, new] + rest.map(\.rail)
        let was = Dictionary(uniqueKeysWithValues: all.filter { !$0.isHidden }.map { r in (ObjectIdentifier(r), (row: Self.spot(r), name: names[ObjectIdentifier(r)].map(Self.spot))) })
        quietly {
            change { rail, l in
                if rail.isHidden || !rail.shelf.shows(l) { rail.shelf.change(to: l, scrolled: 0, height: rail.bounds.height) { rail.lay(side, width: bounds.width) } }
            }
            place(moving: true)
            for rail in [again, saved, new] + rest.map(\.rail) where !rail.isHidden {
                let name = names[ObjectIdentifier(rail)]!.layer!, going = rail.shelf.entries.isEmpty
                if going { name.fade(from: 1, to: 0, 0.2) }
                guard let from = was[ObjectIdentifier(rail)] else {
                    for l in [rail.layer!, name] { l.fade(from: 0, to: 1, 0.25, after: 0.1) }
                    continue
                }
                if going || model.calm { continue }
                for (l, y) in [(rail.layer!, from.row), (name, from.name ?? name.position)] where abs(y.y - l.position.y) > 0.5 { l.spring("position", y, l.position, time: 0.42) }
            }
        }
        CATransaction.flush()
    }

    private static func spot(_ v: NSView) -> CGPoint { (v.layer!.presentation() ?? v.layer!).position }

    private func show(_ lists: [(Tab, [Entry])], _ put: (Rail, [Entry]) -> Void) {
        for r in rest where !lists.contains(where: { $0.0 == r.list }) { r.rail.removeFromSuperview() }
        rest = lists.map { t, e in
            let rail = rest.first { $0.list == t }?.rail ?? Rail(model: model)
            if rail.superview == nil {
                rail.wantsLayer = true
                paper.addSubview(rail)
            }
            put(rail, e)
            return (t, rail)
        }
    }

    private static func side(_ high: CGFloat) -> CGFloat { min(148, max(112, ((high - 430) / 2).rounded())) }
    /// Where the covers of its first two rows go, one from each in turn, before there's a page.
    static func places(_ s: CGSize) -> (Int) -> CGRect {
        let side = side(s.height), margin = (s.width * 0.05).rounded(), tall = side + Shelf.caption
        return { n in
            let i = CGFloat(n / 2)
            if n % 2 == 1 { return CGRect(x: margin + i * (side + 20), y: 182 + tall + 68, width: side, height: side) }
            return n == 0 ? CGRect(x: margin, y: 182, width: tall, height: tall) : CGRect(x: margin + side * 2 + 210 + (i - 1) * (side + 20), y: 182, width: side, height: side)
        }
    }

    override func arrange() {
        guard bounds.width > 0 else { return }
        for rail in [again, saved, new] + rest.map(\.rail) { rail.lay(Self.side(bounds.height), width: bounds.width) }
        place(moving: false)
    }

    private func place(moving: Bool) {
        let margin = (bounds.width * 0.05).rounded(), arriving = arriving, model = model
        var y: CGFloat = 140, bare = true
        for (rail, name, list) in [(again, Say.pickUpAgain, nil), (saved, Say.downloaded, nil), (new, Say.newlyAdded, nil)] + rest.map({ ($0.rail, $0.list.name, $0.list) }) as [(Rail, String, Tab?)] {
            if rail.shelf.entries.isEmpty {
                let label = names[ObjectIdentifier(rail)]
                if moving, !rail.isHidden {
                    // Its covers fade before the row goes.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3 * slow) { [weak rail, weak label] in
                        guard let rail, rail.shelf.entries.isEmpty else { return }
                        rail.isHidden = true
                        label?.isHidden = true
                    }
                } else {
                    rail.isHidden = true
                    label?.isHidden = true
                }
                continue
            }
            // Not before there's a name to show: one made empty and hidden never draws what it's given later.
            let label = names[ObjectIdentifier(rail)] ?? {
                let v = NSHostingView(rootView: AnyView(EmptyView()))
                v.sizingOptions = []
                v.safeAreaRegions = []
                v.wantsLayer = true
                names[ObjectIdentifier(rail)] = v
                paper.addSubview(v)
                return v
            }()
            (rail.isHidden, label.isHidden, bare) = (false, false, false)
            rail.shelf.name = name
            label.rootView = AnyView(Group {
                if let list { RowName(name: name) { model.go(to: list) } } else {
                    HStack(spacing: 9) {
                        Text(name).font(.system(size: 22, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
                        if rail === saved { Image(systemName: "arrow.down").font(.system(size: 15, weight: .bold)).accessibilityHidden(true) }
                    }
                    .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, margin).frame(maxWidth: .infinity, alignment: .leading).frame(height: 34)
            .offset(y: arriving ? 8 : 0).opacity(arriving ? 0 : 1).animation(arriving ? nil : .smooth(duration: 0.36 * slow), value: arriving).environment(model))
            label.frame = CGRect(x: 0, y: y - 4, width: bounds.width, height: 34)
            rail.setFrameOrigin(CGPoint(x: 0, y: y + 34))
            y = rail.frame.maxY + 18
        }
        let empty = bare && model.offline
        head.rootView = AnyView(ZStack(alignment: .topLeading) {
            HeadingView(heading: Heading(title: model.libraryName, none: empty ? Say.offlineAlbums : nil))
        }.environment(model))
        head.frame = CGRect(x: 0, y: 0, width: bounds.width, height: empty ? bounds.height : 140)
        paper.setFrameSize(NSSize(width: bounds.width, height: max(bounds.height, y + 72)))
    }
}

private struct RowName: View {
    let name: String, act: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: act) {
            HStack(spacing: 6) {
                Text(name).font(.system(size: 22, weight: .bold, design: .rounded))
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(white: over ? 1 : 0.67)).offset(x: over ? 2 : 0)
            }
            .foregroundStyle(.white).contentShape(.rect)
        }
        .buttonStyle(Still()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over).focusEffectDisabled()
        .accessibilityLabel(name).accessibilityHint(Say.showsAllOfThem)
    }
}

final class Pages: NSView {
    private let model: Model
    private(set) var tabs: [Tab: Page] = [:]
    private var over: [Tab: [(page: Page, from: (Shelf, Int)?)]] = [:]
    private var tab = Tab.home
    let flight: TitleFlight

    override var isFlipped: Bool { true }
    var current: Page { over[tab]?.last?.page ?? tabs[tab]! }

    init(model: Model) {
        self.model = model
        flight = TitleFlight(model: model)
        super.init(frame: .zero)
        wantsLayer = true
        layer!.addSublayer(flight.layer)
        tabs = [
            .home: HomePage(model: model),
        ]
        for t in Tab.allCases.dropFirst() { tabs[t] = GridPage(model: model, heading: .list(t), t.listing!, list: t, filters: t == .albums) }
        for (t, p) in tabs {
            addSubview(p)
            p.isHidden = t != tab
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if flight.flying, subviews.first?.frame != bounds { flight.end() }
        for v in subviews { v.frame = bounds }
    }

    func warm() { if bounds.width > 0 { flight.warm(model.tabs.compactMap { tabs[$0]?.title }) } }

    func scrolled(_ p: Page) { if p === current { flight.end() } }

    func go(_ t: Tab) {
        guard t != tab else {
            if isDeep { return back(all: true) }
            return current.scroll(to: 0)
        }
        let old = current, was = old.title
        tab = t
        if !model.calm, !model.isOpen { flight.go(from: was, to: current.title) }
        current.isHidden = false
        current.appear(true)
        old.appear(false) { [weak self] in if let self, old !== self.current { old.isHidden = true } }
    }

    func resize(_ least: CGFloat) { for case let p as Page in subviews { p.resize(least) } }

    var isDeep: Bool { over[tab]?.isEmpty == false }

    func push(_ h: Heading, _ l: PageList, from: (Shelf, Int)?) {
        let p = GridPage(model: model, heading: h, l, filters: true)
        push(p, from: from) { p.show() }
    }

    func pushNew(back: @escaping () -> Void) {
        guard !(current is StarterPage) else { return }
        push(StarterPage(model: model, back: back), from: nil) {}
    }

    /// The page you were picking songs on is done with, behind the moment that covers it.
    func dropNew() {
        guard let p = current as? StarterPage else { return }
        over[tab]?.removeLast()
        p.removeFromSuperview()
        current.isHidden = false
        current.layer!.removeAllAnimations()
        current.layer!.opacity = 1
    }

    func regather(moving: Bool) { for case let p as Page in subviews { p.regather(moving: moving && p === current) } }

    func kept() { for case let p as Page in subviews { p.kept(moving: p === current && !model.isOpen) } }

    func pushSongs(back: @escaping () -> Void) {
        let p = SongsPage(model: model, back: back)
        push(p, from: nil) { p.settle() }
    }

    func lists(_ t: Tab) -> [GridPage] { subviews.compactMap { $0 as? GridPage }.filter { $0.list == t } }

    func push(_ t: Tab, back: @escaping () -> Void) {
        let p = GridPage(model: model, heading: .list(t, back: back), t.listing!, list: t, filters: t == .albums)
        push(p, from: nil) { p.show() }
    }

    func clear(_ t: Tab) {
        for x in over[t] ?? [] { x.page.removeFromSuperview() }
        over[t] = nil
        tabs[t]?.home()
        tabs[t]?.scroll(to: 0)
    }

    func push(artist: String, from: (Shelf, Int)?, face: CGImage?, back: @escaping () -> Void, play: @escaping () -> Void) {
        let p = ArtistPage(model: model, name: artist, back: back, play: play)
        push(p, from: from, face: face) { p.show() }
    }

    private func push(_ p: Page, from: (Shelf, Int)?, face: CGImage? = nil, show: () -> Void) {
        let old = current, stack = from.map { old.place($0.0, $0.1) }
        over[tab, default: []].append((p, from))
        // Going from artist to artist could go on all day. The first page is kept, because it knows the way back to the tab.
        if over[tab]!.count > 8 { over[tab]!.remove(at: 1).page.removeFromSuperview() }
        p.frame = bounds
        addSubview(p)
        if let face, !model.calm { (p as? ArtistPage)?.comes(from: face) }
        show()
        p.layoutSubtreeIfNeeded()
        if let stack, !model.calm {
            from!.0.away = from!.1
            let s = p.shelves[0]
            s.fan(s.convert(stack, from: p), front: from!.0.entries[from!.1].covers.first, out: true) {}
        } else if face != nil, !model.calm, let p = p as? ArtistPage {
            p.arrive()
        } else { p.appear(true, time: 0.13) }
        // Behind an album that's closing, the page before would only shine through.
        if model.isOpen { old.isHidden = true } else { old.appear(false, time: face == nil || model.calm ? 0.13 : 0.09) { [weak self] in if let self, old !== self.current { old.isHidden = true } } }
    }

    func back(all: Bool = false) {
        guard let last = over[tab]?.popLast() else { return }
        let p = last.page
        var from = last.from
        if all, let l = over[tab], !l.isEmpty {
            from = nil
            for x in l {
                x.page.removeFromSuperview()
                x.from?.0.away = nil
            }
            over[tab] = nil
        }
        let under = current
        under.isHidden = false
        under.appear(true, time: 0.14)
        if let (s, i) = from, s.entries.indices.contains(i), !model.calm {
            let to = under.reveal(s, i), mine = p.shelves[0]
            addSubview(p)
            p.fadeHead()
            mine.fan(mine.convert(to, from: p), front: s.entries[i].covers.first, out: false) {
                p.removeFromSuperview()
                s.away = nil
            }
        } else {
            from?.0.away = nil
            under.home()
            if p is GridPage, !model.calm { p.fadeHead() }
            p.appear(false, time: 0.13) { p.removeFromSuperview() }
        }
    }
}

struct HeadingView: View {
    @Environment(Model.self) private var model
    let heading: Heading
    var filter: Filter?
    var gone = false
    @State private var came = false

    var body: some View {
        let here = heading.back == nil || model.calm || came && !gone
        let margin = (model.size.width * 0.05).rounded(), filter = filter.flatMap { $0.isWorthIt ? $0 : nil }
        ZStack(alignment: .topTrailing) {
            if heading.sorts && model.sorting || filter?.isOpen(model) == true {
                Button { model.menu = nil } label: { Color.clear.contentShape(.rect) }.buttonStyle(Still()).accessibilityHidden(true)
            }
            if let none = heading.none {
                Text(none).font(.system(size: 16, design: .rounded)).foregroundStyle(Color(white: 0.67)).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            }
            if let filter, filter.isOn, filter.left == 0 {
                VStack(spacing: 16) {
                    Text(Say.nothingMatches).font(.system(size: 20, weight: .semibold, design: .rounded))
                    Button { filter.clear() } label: { Text(Say.clearFilters).font(.system(size: 15, weight: .semibold, design: .rounded)).padding(.horizontal, 15).frame(height: 36).background(Color(white: 0.11), in: .capsule) }.buttonStyle(Dip())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            }
            HStack(spacing: 14) {
                if let back = heading.back {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36).background(Color(white: 0.11), in: .circle)
                    }
                    .buttonStyle(Dip(round: .white)).accessibilityLabel(Say.back)
                }
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(heading.title).font(.system(size: TitleFlight.size, weight: .bold, design: .rounded)).tracking(TitleFlight.tracking).lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).frame(height: 48).accessibilityAddTraits(.isHeader)
                    if let n = filter?.isOn == true ? filter?.left : heading.count { Text(n, format: .number).font(.system(size: 20, design: .rounded)).foregroundStyle(Color(white: 0.67)).monospacedDigit().contentTransition(.numericText(value: Double(n))).fixedSize() }
                }
                // Without the offset it sits between two pixels, and each page rounds it its own way.
                .frame(height: 48).offset(y: 0.2)
                .opacity(model.titleFlying && heading.back == nil ? 0 : 1).animation(nil, value: model.titleFlying)
                .layoutPriority(1)
                if let filter { Chosen(filter: filter).frame(height: 48) } else { Spacer(minLength: 0) }
            }
            .offset(x: here ? 0 : 16).opacity(here ? 1 : 0)
            .padding(.trailing, (filter == nil ? 0 : 44) + (heading.sorts ? 150 : 0))
            .frame(height: 48).padding(.horizontal, margin).padding(.top, 68)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            HStack(alignment: .top, spacing: 8) {
                if let filter { FilterButton(filter: filter).zIndex(filter.isOpen(model) ? 1 : 0) }
                if let t = heading.list, t != .albums, heading.sorts {
                    SortButton(open: model.sorting, sort: model.order(t), choices: [.artist, .added, .played], name: { $0 == .artist ? Say.name : $0.name }, show: { model.sorting = $0 }, pick: { model.order(t, by: $0) }).zIndex(model.sorting ? 1 : 0)
                } else if heading.sorts { SortButton(open: model.sorting, sort: model.sort, show: { model.sorting = $0 }, pick: { model.sort = $0 }).zIndex(model.sorting ? 1 : 0) }
            }
            .padding(.top, 74).padding(.trailing, margin).opacity(here ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).foregroundStyle(.white).focusEffectDisabled()
        .animation(gone ? .easeOut(duration: 0.12 * slow) : .smooth(duration: 0.34 * slow).delay(0.06 * slow), value: here)
        .onAppear { came = true }
    }
}

struct SortButton: View {
    let open: Bool, sort: Sort
    var choices = Sort.allCases, name: (Sort) -> String = \.name
    let show: (Bool) -> Void, pick: (Sort) -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if open {
                VStack(spacing: 0) {
                    ForEach(choices, id: \.self) { s in row(name(s), on: sort == s) { pick(s) } }
                }
                .padding(8).frame(width: 240).transition(.opacity.animation(.easeOut(duration: 0.16).delay(0.08)))
            } else {
                Button { show(true) } label: { label.contentShape(.capsule) }
                    .buttonStyle(Dip()).fixedSize().accessibilityHint(Say.changesOrder).transition(.opacity.animation(.easeOut(duration: 0.1)))
            }
        }
        .background { RoundedRectangle(cornerRadius: open ? 20 : 18).fill(Color(white: 0.11)) }
        .clipShape(.rect(cornerRadius: open ? 20 : 18))
        .animation(.snappy46, value: open)
        .place(label)
    }

    private var label: some View {
        Label(name(sort), systemImage: "arrow.up.arrow.down").font(.system(size: 15, weight: .semibold, design: .rounded)).labelStyle(Snug()).padding(.horizontal, 15).frame(height: 36)
    }

    private func row(_ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        MenuRow(name: name, on: on) { act(); show(false) }
    }
}

struct Snug: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 8) { configuration.icon.imageScale(.small); configuration.title } }
}

private struct MenuRow: View {
    let name: String, on: Bool, act: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: act) {
            HStack { Text(name); Spacer(); if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)) } }
                .font(.system(size: 16, design: .rounded)).padding(.horizontal, 14).frame(height: 40).background(.white.opacity(over ? 0.12 : 0), in: .rect(cornerRadius: 12)).contentShape(.rect)
        }
        .buttonStyle(Still()).onHover { over = $0 }.accessibilityAddTraits(on ? .isSelected : [])
    }
}

private extension Tab? {
    /// What a list says when nothing on it is downloaded.
    var offline: String {
        switch self {
        case .artists: Say.offlineArtists
        case .playlists: Say.offlinePlaylists
        case .collections: Say.offlineCollections
        default: Say.offlineAlbums
        }
    }
}
