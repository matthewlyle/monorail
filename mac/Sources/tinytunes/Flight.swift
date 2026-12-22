import AppKit

/// Changing library: the covers on screen go back to their stack in Settings, and the new library's pile lifts out and is dealt into Home.
/// It's drawn in a clear window over both, so covers can cross from one to the other.
final class Flight {
    /// A cover on its way out. Its place is in the main window, from the top left.
    struct Loose { let contents: Any?, colour: CGColor?, rect: CGRect, corner: CGFloat }
    /// Where a cover lands.
    struct Seat { let album: Album, rect: CGRect, hero: Bool, order: Int, wait: (CFTimeInterval, Double) -> Void }
    struct Departure { let loose: [Loose], title: TitleFlight.Shown?, from: Shelfmark?, to: Shelfmark, cards: [Piles.Card] }

    private let over: NSWindow, sky = Flipped(), settings: SettingsWindow
    private let origin: CGPoint
    private var landed: () -> Void
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOver = false
    private var base: CFTimeInterval = 0

    init(main: NSWindow, settings: SettingsWindow, landed: @escaping () -> Void) {
        (self.settings, self.landed) = (settings, landed)
        let m = main.frame, s = settings.frame, all = m.union(s)
        over = NSWindow(contentRect: all, styleMask: .borderless, backing: .buffered, defer: false)
        over.backgroundColor = .clear
        over.isOpaque = false
        over.hasShadow = false
        over.ignoresMouseEvents = true
        over.isReleasedWhenClosed = false
        over.contentView = sky
        sky.wantsLayer = true
        origin = CGPoint(x: m.minX - all.minX, y: all.maxY - m.maxY)
        // Nothing shows outside the two windows.
        let mask = CAShapeLayer(), p = CGMutablePath()
        for w in [m, s] { p.addPath(CGPath(roundedRect: CGRect(x: w.minX - all.minX, y: all.maxY - w.maxY, width: w.width, height: w.height), cornerWidth: 16, cornerHeight: 16, transform: nil)) }
        mask.path = p
        sky.layer!.mask = mask
    }

    func go(_ d: Departure, seats: [Seat]) {
        settings.addChildWindow(over, ordered: .above)
        base = CACurrentMediaTime() + 0.03
        let s = settings.frame, from = place(d.to), home = d.from.flatMap { place($0) ?? edge($0) }
        quietly {
            for (i, c) in d.loose.enumerated() { putAway(c, i, to: home) }
            let mid = CGPoint(x: origin.x + (settings.parentFrame?.width ?? s.width) / 2, y: origin.y + (settings.parentFrame?.height ?? s.height) * 0.45)
            for (up, seat) in seats.sorted(by: { $0.order < $1.order }).enumerated().reversed() { deal(seat, up, d.cards, from: from, over: mid) }
        }
        CATransaction.flush()
        after(0.43) { [settings] in NSAnimationContext.runAnimationGroup { $0.duration = 0.2 * slow; settings.animator().alphaValue = 0 } }
        after(0.56 + 0.35) { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
        after(0.56 + 0.042 * Double(max(0, seats.count - 1)) + 0.66) { [weak self] in self?.end() }
    }

    /// A pile's place in Settings, unless it's scrolled out of view.
    private func place(_ m: Shelfmark) -> CGRect? {
        guard let r = settings.places[m], r.midY > 30, r.midY < settings.frame.height - 10 else { return nil }
        let main = settings.parentFrame ?? settings.frame
        return r.offsetBy(dx: settings.frame.minX - main.minX + origin.x, dy: main.maxY - settings.frame.maxY + origin.y)
    }

    /// Where a pile that's scrolled out of view would be: just past that end of the list.
    private func edge(_ m: Shelfmark) -> CGRect? {
        guard let r = settings.places[m] else { return nil }
        let main = settings.parentFrame ?? settings.frame, y = r.midY < settings.frame.height / 2 ? -r.height : settings.frame.height
        return CGRect(x: r.minX, y: y, width: r.width, height: r.height).offsetBy(dx: settings.frame.minX - main.minX + origin.x, dy: main.maxY - settings.frame.maxY + origin.y)
    }

    private func after(_ t: Double, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t * slow) { [weak self] in if self?.isOver == false { f() } }
    }

    private func move(_ l: CALayer, _ key: String, _ from: Any, _ to: Any, at: Double, _ time: Double, _ curve: CAMediaTimingFunction, first: Bool = true) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.beginTime = base + at * slow
        a.duration = time * slow
        a.timingFunction = curve
        a.fillMode = first ? .both : .forwards
        a.isRemovedOnCompletion = false
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        l.add(a, forKey: "\(key)-\(first)")
    }

    private static let lift = CAMediaTimingFunction(controlPoints: 0.3, 0.7, 0.2, 1), settle = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.22, 1), home = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.15, 1), plain = CAMediaTimingFunction(name: .linear)

    private func putAway(_ c: Loose, _ i: Int, to: CGRect?) {
        let l = CALayer(), at = Double(max(0, 8 - i)) * 0.012
        l.contents = c.contents
        l.backgroundColor = c.colour
        l.contentsGravity = .resizeAspectFill
        l.minificationFilter = .trilinear
        l.masksToBounds = true
        l.cornerRadius = c.corner
        l.frame = c.rect.offsetBy(dx: origin.x, dy: origin.y)
        sky.layer!.addSublayer(l)
        let k = to.map { $0.width / c.rect.width } ?? 0.9
        if let to {
            move(l, "position", l.position, CGPoint(x: to.midX, y: to.midY), at: at, 0.4, Self.home)
            move(l, "transform.rotation.z", 0, Piles.angle(i) * .pi / 180, at: at, 0.4, Self.home)
        }
        move(l, "transform.scale", 1, k, at: at, 0.4, Self.home)
        // It sharpens out of the blur behind Settings.
        move(l, "opacity", 0, 1, at: 0, 0.1, Self.plain)
        move(l, "opacity", 1, 0, at: at + (to == nil ? 0.12 : 0.32), to == nil ? 0.2 : 0.1, Self.plain, first: false)
    }

    private func deal(_ s: Seat, _ up: Int, _ cards: [Piles.Card], from: CGRect?, over mid: CGPoint) {
        let l = CALayer(), box = CoverBox(), side = s.rect.width, card = cards.first { $0.id == s.album.id }, model: Model = settings.model
        l.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        l.shadowOpacity = 0.45
        l.shadowRadius = 12
        l.shadowOffset = CGSize(width: 0, height: 8)
        l.shadowPath = CGPath(roundedRect: l.bounds, cornerWidth: coverCorner, cornerHeight: coverCorner, transform: nil)
        box.frame = l.bounds
        box.show(s.album, model)
        if let card { box.layer.contents = card.image }
        box.layer.cornerRadius = coverCorner
        if s.hero { box.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner] }
        l.addSublayer(box.layer)
        sky.layer!.addSublayer(l)
        boxes.append(box)

        let lean = Piles.angle(card?.lean ?? up) * .pi / 180, size = from.map { $0.width / side } ?? 0.3, start = from.map { CGPoint(x: $0.midX, y: $0.midY) } ?? mid
        let high = CGPoint(x: mid.x + Piles.angle(up) * 0.8, y: mid.y - CGFloat(up) * 1.2), end = CGPoint(x: s.rect.midX + origin.x, y: s.rect.midY + origin.y)
        let rise = 0.12 + 0.005 * Double(up), go = 0.56 + 0.042 * Double(up), k = 166 / side
        l.position = end
        move(l, "opacity", card == nil || from == nil ? 0 : 1, 1, at: rise, 0.14, Self.plain)
        move(l, "position", start, high, at: rise, 0.43, Self.lift)
        move(l, "transform.scale", size, k, at: rise, 0.43, Self.lift)
        move(l, "transform.rotation.z", lean, lean * 0.6, at: rise, 0.43, Self.lift)
        move(l, "position", high, end, at: go, 0.64, Self.settle, first: false)
        move(l, "transform.scale", k, 1, at: go, 0.64, Self.settle, first: false)
        move(l, "transform.rotation.z", lean * 0.6, 0, at: go, 0.64, Self.settle, first: false)
        move(l, "shadowOpacity", 0.45, 0, at: go + 0.2, 0.36, Self.plain)
        if s.hero { move(box.layer, "cornerRadius", coverCorner, 16, at: go, 0.4, Self.settle) }
        s.wait(base, go)
    }
    private var boxes: [CoverBox] = []

    /// Everything is where it belongs. A click or a key gets here early.
    func end() {
        guard !isOver else { return }
        isOver = true
        landed()
        CATransaction.flush()
        settings.removeChildWindow(over)
        over.orderOut(nil)
        settings.close()
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func finished() async {
        guard !isOver else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
}
