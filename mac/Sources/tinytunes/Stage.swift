import AppKit
import SwiftUI

final class StageView: NSView {
    private let model: Model
    let pages: Pages
    let queue: QueueView
    let search: SearchView
    let veil = Veil(), moment = Moment()
    private let over: Front
    private let back: Back
    private let front: Front
    /// 0 is a cover on its page, 1 fills the window.
    private var motion = Motion(), source = CGRect.zero, plate = CGRect.zero, radius: CGFloat = 6, turn = 0

    private final class Back: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    private final class Front: NSHostingView<AnyView> {
        var takes: (NSPoint) -> Bool = { _ in true }
        override func hitTest(_ p: NSPoint) -> NSView? { takes(p) ? super.hitTest(p) : nil }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    }

    private let dim = CALayer(), room = CALayer(), box = CALayer(), shade = CALayer(), clip = CALayer()
    private var covers: [Picture] = []
    private var washed: Album?

    /// One cover, or a playlist's four.
    private final class Picture {
        let layer = CALayer(), albums: [Album]
        private let boxes: [CoverBox]
        init(_ l: [Album], _ model: Model, side: CGFloat) {
            albums = l
            boxes = l.map { let c = CoverBox(); c.show($0, model, sharp: true); return c }
            for c in boxes { layer.addSublayer(c.layer) }
            fit(side)
        }
        func fit(_ side: CGFloat) {
            layer.frame = CGRect(x: 0, y: 0, width: side, height: side)
            for (i, c) in boxes.enumerated() { c.frame = part(i, layer.bounds) }
        }
        private func part(_ i: Int, _ r: CGRect) -> CGRect {
            guard boxes.count > 1 else { return r }
            let half = r.width / 2
            return CGRect(x: r.minX + CGFloat(i % 2) * half, y: r.minY + CGFloat(i / 2) * half, width: half, height: half)
        }
        func loose(_ r: CGRect) -> [Flight.Loose] { boxes.enumerated().map { i, c in .init(contents: c.layer.contents, colour: c.layer.backgroundColor, rect: part(i, r), corner: boxes.count > 1 ? 0 : coverCorner) } }
    }

    /// What's on top covers the rest for VoiceOver too.
    override func accessibilityChildren() -> [Any]? {
        let under: [NSView] = model.question != nil ? [pages, front, queue, search] : model.searching ? [pages, front, queue] : [search]
        return NSAccessibility.unignoredChildren(from: subviews.filter { !under.contains($0) })
    }

    init(model: Model) {
        self.model = model
        pages = Pages(model: model)
        queue = QueueView(model: model)
        search = SearchView(model: model)
        back = Back()
        front = Front(rootView: AnyView(Contents().environment(model)))
        over = Front(rootView: AnyView(Over().environment(model)))
        super.init(frame: .zero)
        wantsLayer = true
        layer!.backgroundColor = .black
        for v in [pages, back, front, queue, search, over, moment, veil] { addSubview(v) }
        back.wantsLayer = true
        dim.backgroundColor = .black
        dim.opacity = 0
        for l in [room, box] {
            l.anchorPoint = .zero
            l.isHidden = true
        }
        room.masksToBounds = true
        shade.shadowOpacity = 0.34
        shade.shadowRadius = 22
        shade.shadowOffset = CGSize(width: 0, height: 18)
        shade.opacity = 0
        clip.masksToBounds = true
        for l in [shade, clip] { box.addSublayer(l) }
        for l in [dim, room, box] { back.layer!.addSublayer(l) }
        for f in [front, over] { f.sizingOptions = [] }
        over.takes = { p in model.question != nil || model.said.map { Over.place($0, model.size).contains(p) } == true }
        front.takes = { [weak self] p in
            guard self != nil else { return false }
            // The page gets every click except those on the bar.
            return model.stage != .ready || model.isOpen || model.speakers.open || model.bar.frame.contains(p)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        for v in [pages, back, front, queue, search, over, moment, veil] { v.frame = bounds }
        if model.size != bounds.size { model.flight?.end(); moment.gather?.go() }
        model.size = bounds.size
        quietly {
            dim.frame = back.bounds
            guard motion.to == 1 else { return }
            for l in [room, box, clip, shade] { l.removeAllAnimations() }
            place(1)
            for l in room.sublayers ?? [] { l.frame = room.bounds }
            motion = Motion(from: 1, to: 1)
        }
    }

    private func rect(_ t: CGFloat, _ source: CGRect, _ to: CGRect) -> CGRect {
        CGRect(x: source.minX + (to.minX - source.minX) * t, y: source.minY + (to.minY - source.minY) * t, width: source.width + (to.width - source.width) * t, height: source.height + (to.height - source.height) * t)
    }

    /// Every animated value at one moment of the movement, so all of them share one spring.
    private func values(_ t: CGFloat) -> [(CALayer, String, Any)] {
        let r = rect(t, plate, bounds), to = RoomPlace(bounds.size).cover, c = rect(t, source, to)
        return [
            (room, "position", r.origin), (room, "bounds", CGRect(origin: .zero, size: r.size)), (room, "cornerRadius", radius + (10 - radius) * t),
            (box, "position", c.origin), (box, "transform.scale", c.width / to.width),
            // The box is scaled, so its corners are made larger to come out the same.
            (clip, "cornerRadius", coverCorner * (to.width / max(1, source.width) * (1 - t) + t)),
            (shade, "opacity", max(0, min(1, t))), (dim, "opacity", 0.7 * max(0, min(1, t))),
        ]
    }

    private func place(_ t: CGFloat) {
        let side = RoomPlace(bounds.size).side, b = CGRect(x: 0, y: 0, width: side, height: side)
        box.bounds = b
        clip.frame = b
        shade.frame = b
        shade.shadowPath = CGPath(roundedRect: b, cornerWidth: coverCorner, cornerHeight: coverCorner, transform: nil)
        for c in covers where c.layer.animation(forKey: "position.x") == nil { c.fit(side) }
        for (l, k, v) in values(t) { l.setValue(v, forKeyPath: k) }
    }

    private func go(to: CGFloat, done: @escaping () -> Void) {
        turn += 1
        let mine = turn, now = CACurrentMediaTime(), (at, speed) = motion.value(now)
        motion = Motion(from: at, to: to, speed: speed, start: now, time: pace)
        let a = values(at), b = values(to), v = to == at ? 0 : speed / (to - at)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { if mine == self.turn { done() } }
        for (from, end) in zip(a, b) { from.0.spring(from.1, from.2, end.2, time: motion.time, velocity: v) }
        CATransaction.commit()
    }

    /// The tile's picture grows into Room. From the bar or from search it can be a different one, and Room's own fades in on the way.
    func open(_ first: [Album], to p: [Album], wash a: Album, from r: CGRect, plate q: CGRect, radius k: CGFloat) {
        (source, plate, radius) = (r, q, k)
        pages.isHidden = false
        motion = Motion()
        quietly {
            for l in [room, box, clip, shade, dim, back.layer!] { l.removeAllAnimations() }
            back.layer!.opacity = 1
            room.sublayers = nil
            clear()
            room.contents = WashPicture.of(a, model.colours(a))
            washed = a
            add(first)
            place(0)
            room.isHidden = false
            box.isHidden = false
        }
        show(p)
        if model.calm {
            settle(1)
            fade(from: 0, to: 1) { self.pages.isHidden = true }
        } else { go(to: 1) { self.pages.isHidden = true } }
        CATransaction.flush()
    }

    func close(to r: CGRect, plate p: CGRect, radius k: CGFloat, as first: [Album], done: @escaping () -> Void) {
        pages.isHidden = false
        guard !model.calm else { return vanish(done: done) }
        // Closing before it has fully opened keeps the same path, so it can't jump.
        if motion.value(CACurrentMediaTime()).at > 0.98 || motion.to == 0 { (source, plate, radius) = (r, p, k) }
        show(first)
        go(to: 0) { self.end(done) }
        CATransaction.flush()
    }

    func vanish(done: @escaping () -> Void) {
        pages.isHidden = false
        turn += 1
        fade(from: 1, to: 0) { self.end(done) }
        CATransaction.flush()
    }

    private func end(_ done: () -> Void) {
        quietly {
            room.isHidden = true
            box.isHidden = true
            room.sublayers = nil
            clear()
            for l in [room, box, clip, shade, dim, back.layer!] { l.removeAllAnimations() }
            motion = Motion()
            dim.opacity = 0
            back.layer!.opacity = 1
        }
        done()
    }

    private func settle(_ t: CGFloat) {
        quietly { place(t) }
        motion = Motion(from: t, to: t)
    }

    private func fade(from: Float, to: Float, done: @escaping () -> Void) {
        turn += 1
        let mine = turn, l = back.layer!, a = CABasicAnimation(keyPath: "opacity")
        a.fillMode = .backwards
        a.fromValue = l.animation(forKey: "opacity") == nil ? from : l.presentation()?.opacity ?? from
        a.toValue = to
        a.duration = 0.18 * slow
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { if mine == self.turn { done() } }
        l.opacity = to
        l.add(a, forKey: "opacity")
        CATransaction.commit()
    }

    /// Fades to another picture where it is, when it isn't this one already.
    func show(_ p: [Album]) {
        guard covers.last?.albums != p else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let c = add(p), f = CABasicAnimation(keyPath: "opacity")
        CATransaction.setCompletionBlock { self.uncover(c) }
        f.fillMode = .backwards
        f.fromValue = 0
        f.duration = 0.14 * slow
        c.layer.add(f, forKey: "opacity")
        CATransaction.commit()
    }

    /// Takes away what this one now hides.
    private func uncover(_ c: Picture) {
        quietly {
            guard let i = covers.firstIndex(where: { $0 === c }) else { return }
            covers[..<i].forEach { $0.layer.removeFromSuperlayer() }
            covers.removeFirst(i)
        }
    }

    private func clear() {
        covers.forEach { $0.layer.removeFromSuperlayer() }
        covers = []
        washed = nil
    }

    @discardableResult private func add(_ p: [Album]) -> Picture {
        let l = Picture(p, model, side: RoomPlace(bounds.size).side)
        clip.addSublayer(l.layer)
        covers.append(l)
        return l
    }

    /// The next cover slides over the old one while its colours sweep across as one wide, soft edge.
    /// A cover that flies in from the queue arrives on top, so here it only has to be there when it lands.
    /// In a playlist the picture stays, and only the colours change with the song.
    func change(to p: [Album], wash a: Album, side: CGFloat, flying: CGRect? = nil) {
        let same = washed == a
        washed = a
        if model.calm {
            show(p)
            if same { return }
            let f = CATransition()
            f.duration = 0.2
            room.add(f, forKey: "contents")
            return quietly { room.contents = WashPicture.of(a, model.colours(a)) }
        }
        if covers.last?.albums != p { slide(p, side, flying) }
        if !same { sweep(a, side) }
        // Sent now, so nothing the app does next can hold it up.
        CATransaction.flush()
    }

    private func slide(_ p: [Album], _ side: CGFloat, _ flying: CGRect?) {
        var c: Picture!
        quietly { c = add(p) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { self.uncover(c) }
        if let flying, p.count == 1 {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fillMode = .backwards
            f.fromValue = 0
            f.toValue = 0
            f.duration = (pace + 0.02) * slow
            c.layer.add(f, forKey: "opacity")
            queue.fly(p[0], from: flying, to: RoomPlace(bounds.size).cover, sharp: true, time: pace)
        } else { c.layer.spring("position.x", c.layer.position.x + side * c.layer.bounds.width, c.layer.position.x, time: pace) }
        CATransaction.commit()
    }

    private func sweep(_ a: Album, _ side: CGFloat) {
        let w = bounds.width, wash = CALayer(), edge = CAGradientLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            quietly {
                guard let all = self.room.sublayers, let i = all.firstIndex(of: wash) else { return }
                self.room.contents = wash.contents
                all[...i].forEach { $0.removeFromSuperlayer() }
            }
        }
        wash.contents = WashPicture.of(a, model.colours(a))
        wash.frame = bounds
        edge.anchorPoint = .zero
        edge.bounds = CGRect(x: 0, y: 0, width: w * 1.7, height: bounds.height)
        edge.startPoint = CGPoint(x: side > 0 ? 0 : 1, y: 0.5)
        edge.endPoint = CGPoint(x: side > 0 ? 1 : 0, y: 0.5)
        edge.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.5), CGColor(gray: 0, alpha: 1)]
        edge.locations = [0, 0.21, 0.41]
        wash.mask = edge
        room.addSublayer(wash)
        edge.spring("position.x", side > 0 ? w : -1.7 * w, side > 0 ? -0.7 * w : 0, time: 0.46)
        CATransaction.commit()
    }

    /// Light passes over the cover once, when everything on it has been downloaded.
    func shine() {
        guard !model.calm, !box.isHidden, motion.to == 1 else { return }
        let l = CAGradientLayer(), side = clip.bounds.width, a = CABasicAnimation(keyPath: "position.x")
        l.colors = [0, 0.69, 0].map { CGColor(gray: 1, alpha: $0) }
        l.locations = [0.42, 0.5, 0.58]
        l.startPoint = CGPoint(x: 0, y: 0.27)
        l.endPoint = CGPoint(x: 1, y: 0.73)
        l.zPosition = 10
        a.fromValue = -0.6 * side
        a.toValue = 1.6 * side
        a.duration = 0.9 * slow
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.frame = clip.bounds.insetBy(dx: -0.4 * side, dy: -0.4 * side)
        l.position.x = 1.6 * side
        clip.addSublayer(l)
        l.add(a, forKey: "shine")
        CATransaction.commit()
    }

    func recolour() {
        if let a = model.face, room.sublayers?.isEmpty != false { room.contents = WashPicture.of(a, model.colours(a)) }
    }

    func loose() -> [Flight.Loose] {
        if !box.isHidden, let c = covers.last { return c.loose(RoomPlace(bounds.size).cover) }
        let p = pages.current
        return p.shelves.flatMap { $0.loose(in: p) }
    }

    var picture: [Album] { covers.last?.albums ?? [] }
    var layerCount: Int { covers.count + (room.sublayers?.count ?? 0) }
}
