import UIKit

/// The first library, thrown out of the welcome's speaker into Home. And changing library: the new one's pile lifts out of Settings, the sheet drops away, and the covers are dealt into Home.
/// It's drawn in a clear window over everything, because the whole app underneath is replaced.
final class Deal {
    /// Marks where a library's pile is.
    final class Spot: UIView { var mark: Shelfmark? }
    private final class Sky: UIWindow {
        var touched: () -> Void = {}
        // A touch finishes it early.
        override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? { self }
        override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { touched() }
    }

    private let sky: Sky, title: TitleFlight.Shown?, piles: Piles
    private var cards: [(id: String, view: UIImageView, lean: Double)] = [], from: CGRect?, page: UIView?, sheet: UIView?
    private var welcome: WelcomeController?
    private var seats: [(cell: TileCell, rect: CGRect)] = [], waiting: [CheckedContinuation<Void, Never>] = [], gone = false, isOver = false

    init(_ window: UIWindow, _ s: SettingsSheet, _ to: Shelfmark, _ piles: Piles, title: TitleFlight.Shown?) {
        self.title = title
        self.piles = piles
        sky = Sky(windowScene: window.windowScene!)
        sky.windowLevel = .normal + 1
        sky.overrideUserInterfaceStyle = .dark
        sky.backgroundColor = .clear
        let at = s.view.convert(s.view.bounds, to: window)
        if let v = Self.spot(to, in: s.view) {
            let r = v.convert(v.bounds, to: window)
            // Scrolled out of view, or on the page that isn't showing, it has nowhere to lift from.
            if r.midY > at.minY + 60, r.midY < window.bounds.height, at.contains(CGPoint(x: r.midX, y: r.midY)) { from = r }
        }
        for c in piles.cards[to] ?? [] {
            let v = UIImageView(image: UIImage(cgImage: c.image)), side = from?.width ?? 116
            v.contentMode = .scaleAspectFill
            v.bounds.size = CGSize(width: side, height: side)
            v.center = from.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: window.bounds.midX, y: window.bounds.midY)
            v.layer.cornerRadius = side * 0.045
            v.clipsToBounds = true
            v.transform = CGAffineTransform(rotationAngle: Piles.angle(c.lean) * .pi / 180)
            v.alpha = from == nil ? 0 : 1
            sky.addSubview(v)
            cards.append((c.id, v, Piles.angle(c.lean) * .pi / 180))
        }
        sky.isHidden = false
        piles.flying = [to]
        if let v = window.resizableSnapshotView(from: at, afterScreenUpdates: false, withCapInsets: .zero) {
            // Its pile is in the air now, so the picture of the sheet gets a patch there.
            if let r = from {
                let patch = UIView(frame: r.offsetBy(dx: -at.minX, dy: -at.minY).insetBy(dx: r.width > 60 ? -20 : -8, dy: r.width > 60 ? -20 : -8))
                patch.backgroundColor = UIColor(white: 0.15, alpha: 1)
                v.addSubview(patch)
            }
            v.frame = at
            v.layer.cornerRadius = 36
            v.layer.cornerCurve = .continuous
            v.clipsToBounds = true
            sheet = v
        }
        let above = CGRect(x: 0, y: 0, width: window.bounds.width, height: at.minY + 36)
        page = window.resizableSnapshotView(from: above, afterScreenUpdates: false, withCapInsets: .zero)
        page?.frame = above
        // If the new library doesn't open after all, nothing is left hanging.
        DispatchQueue.main.async { [weak self] in if let self, !gone { end() } }
    }

    init(_ window: UIWindow, _ w: WelcomeController, _ to: Shelfmark, _ piles: Piles) {
        title = nil
        self.piles = piles
        welcome = w
        sky = Sky(windowScene: window.windowScene!)
        sky.windowLevel = .normal + 1
        sky.overrideUserInterfaceStyle = .dark
        sky.backgroundColor = .clear
        piles.flying = [to]
        DispatchQueue.main.async { [weak self] in if let self, !gone { end() } }
    }

    /// Every cover goes straight from where it rests to its own place on Home. The ones that weren't out yet come from the speaker.
    private func pour(_ w: WelcomeController, to tabs: Tabs) {
        gone = true
        sky.touched = { [weak self] in self?.end() }
        let mouth = w.mouth, out = w.covers.filter { $0.alpha > 0 }
        sky.addSubview(w.view)
        w.view.frame = sky.bounds
        sky.isHidden = false
        tabs.view.layoutIfNeeded()
        seats = tabs.home.seats(in: sky)
        var left = out
        let plan = seats.map { s in left.firstIndex { $0.card.id == s.cell.entry?.covers.first?.id }.map { left.remove(at: $0) } }
        for t in left {
            let v = t.snapshot()
            sky.addSubview(v)
            UIView.animate(withDuration: 0.2 * slow) { v.alpha = 0 }
        }
        for (i, s) in seats.enumerated().reversed() {
            guard let a = s.cell.entry?.covers.first else { continue }
            let box = UIView(), v: UIView, after = (0.06 + 0.028 * Double(i)) * slow
            if let t = plan[i] { v = UIImageView(image: t.picture.image); v.contentMode = .scaleAspectFill; v.clipsToBounds = true } else { let c = CoverView(); c.show(a); v = c }
            box.bounds.size = s.rect.size
            v.frame = box.bounds
            v.layer.cornerRadius = s.cell.entry?.look == .face ? s.rect.width / 2 : coverCorner
            v.layer.cornerCurve = s.cell.entry?.look == .face ? .circular : .continuous
            box.addSubview(v)
            box.layer.shadowOpacity = 0.45
            box.layer.shadowRadius = 12
            box.layer.shadowOffset = CGSize(width: 0, height: 8)
            box.layer.shadowPath = UIBezierPath(roundedRect: box.bounds, cornerRadius: v.layer.cornerRadius).cgPath
            if let t = plan[i] {
                let p = t.layer.presentation() ?? t.layer, m = p.affineTransform(), k = hypot(m.a, m.b) * Thrown.side / s.rect.width
                box.center = p.position
                box.transform = CGAffineTransform(rotationAngle: atan2(m.b, m.a)).scaledBy(x: k, y: k)
            } else {
                box.center = mouth
                box.transform = CGAffineTransform(rotationAngle: Piles.angle(i) * -3 * .pi / 180).scaledBy(x: 0.1, y: 0.1)
                box.alpha = 0
                UIView.animate(withDuration: 0.12 * slow, delay: after) { box.alpha = 1 }
            }
            sky.addSubview(box)
            let fly = UIViewPropertyAnimator(duration: 0.62 * slow, controlPoint1: CGPoint(x: 0.3, y: 0.05), controlPoint2: CGPoint(x: 0.1, y: 1)) {
                box.center = CGPoint(x: s.rect.midX, y: s.rect.midY)
                box.transform = .identity
            }
            // The page's own cover takes over, which may be under the tab bar.
            fly.addCompletion { [weak self] _ in
                guard let self, !isOver else { return }
                s.cell.front.isHidden = false
                UIView.animate(withDuration: 0.16 * slow, delay: 0, options: .curveEaseIn) { box.alpha = 0 }
            }
            fly.startAnimation(afterDelay: after)
            box.layer.fadeShadow(after: after / slow + 0.2)
            s.cell.wait(after / slow + 0.34)
        }
        tabs.flight.go(from: nil, to: tabs.home.title(in: tabs.view))
        tabs.home.hold(0.4)
        w.burst()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6 * slow) { [weak self] in if self?.isOver == false { Touch.soft() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + (0.06 + 0.028 * Double(seats.count) + 0.9) * slow) { [weak self] in self?.end() }
    }

    private static func spot(_ m: Shelfmark, in v: UIView) -> Spot? {
        if let s = v as? Spot { return s.mark == m ? s : nil }
        for c in v.subviews { if let s = spot(m, in: c) { return s } }
        return nil
    }

    func go(to tabs: Tabs) {
        if let welcome { return pour(welcome, to: tabs) }
        gone = true
        sky.touched = { [weak self] in self?.end() }
        if let v = sheet { sky.insertSubview(v, at: 0) }
        if let v = page { sky.insertSubview(v, at: 0) }
        seats = tabs.home.seats(in: sky)
        let mid = CGPoint(x: sky.bounds.midX, y: sky.bounds.height * 0.4), side: CGFloat = 150, used = Set(seats.compactMap { $0.cell.entry?.covers.first?.id })
        tabs.view.layoutIfNeeded()
        tabs.flight.go(from: title, to: tabs.home.title(in: tabs.view))
        // The large album takes the top one.
        for (up, s) in seats.enumerated().reversed() {
            guard let a = s.cell.entry?.covers.first else { continue }
            let mine = cards.first { $0.id == a.id }, lean = mine?.lean ?? Piles.angle(up) * .pi / 180, box = UIView(), v: UIView
            if let mine { v = mine.view; v.transform = .identity } else { let c = CoverView(); c.show(a); v = c }
            v.layer.cornerRadius = coverCorner
            box.bounds.size = s.rect.size
            v.frame = box.bounds
            box.addSubview(v)
            box.layer.shadowOpacity = 0.45
            box.layer.shadowRadius = 12
            box.layer.shadowOffset = CGSize(width: 0, height: 8)
            box.layer.shadowPath = UIBezierPath(roundedRect: box.bounds, cornerRadius: coverCorner).cgPath
            func at(_ p: CGPoint, _ w: CGFloat, _ turn: Double) { box.center = p; box.transform = CGAffineTransform(rotationAngle: turn).scaledBy(x: w / s.rect.width, y: w / s.rect.width) }
            let start = from.map { CGPoint(x: $0.midX, y: $0.midY) } ?? mid, go = 0.5 + 0.045 * Double(up)
            at(start, from?.width ?? 90, lean)
            box.alpha = mine == nil || from == nil ? 0 : 1
            sky.addSubview(box)
            UIView.animate(withDuration: 0.14 * slow, delay: 0.08 * slow) { box.alpha = 1 }
            UIView.animate(springDuration: 0.46 * slow, bounce: 0.12, delay: (0.04 + 0.005 * Double(up)) * slow) { at(CGPoint(x: mid.x + Piles.angle(up) * 0.8, y: mid.y - CGFloat(up) * 1.2), side, lean * 0.6) }
            UIView.animate(springDuration: 0.5 * slow, bounce: 0.14, delay: go * slow, options: .beginFromCurrentState) { at(CGPoint(x: s.rect.midX, y: s.rect.midY), s.rect.width, 0) }
            box.layer.fadeShadow(after: go + 0.2)
            s.cell.wait(go + 0.3)
        }
        // Covers Home doesn't show first sink back with the sheet.
        for c in cards where !used.contains(c.id) { UIView.animate(withDuration: 0.1 * slow) { c.view.alpha = 0 } }
        tabs.home.hold(0.7)
        UIView.animate(withDuration: 0.25 * slow, delay: 0.1 * slow) { self.page?.alpha = 0 }
        UIView.animate(springDuration: 0.5 * slow, bounce: 0, delay: 0.12 * slow) { if let v = self.sheet { v.center.y += v.bounds.height + 40 } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85 * slow) { [weak self] in if self?.isOver == false { Touch.soft() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + (0.5 + 0.045 * Double(seats.count) + 0.65) * slow) { [weak self] in self?.end() }
    }

    /// Everything is where it belongs.
    private func end() {
        guard !isOver else { return }
        isOver = true
        for s in seats { s.cell.land() }
        piles.clear()
        // The page's own covers are drawn before these go.
        DispatchQueue.main.async { [sky] in sky.isHidden = true; sky.windowScene = nil }
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func finished() async {
        guard !isOver else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
}

private extension CALayer {
    func fadeShadow(after: Double) {
        let a = CABasicAnimation(keyPath: "shadowOpacity")
        a.fromValue = shadowOpacity
        a.toValue = 0
        a.beginTime = CACurrentMediaTime() + after * slow
        a.duration = 0.36 * slow
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        add(a, forKey: "shadow")
    }
}
