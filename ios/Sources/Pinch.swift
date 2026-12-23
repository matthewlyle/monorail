import UIKit

/// Two, three or four covers across. The grid follows two fingers, and settles on the nearest when they let go.
final class Pinch: NSObject, UIGestureRecognizerDelegate {
    /// The grid at rest: how many across, a cover's width, and where the held cover and the page are.
    private struct Rest { let n: Int, side: CGFloat, at: CGPoint, top: CGFloat }

    private unowned let page: Page
    private var list: UICollectionView { page.list }
    private var held: IndexPath?, from: Rest?, to: Rest?
    /// `list` always shows `to`. This is a picture of `from`.
    private var ghost: UIView?, title: UIView?
    private var top: CGFloat = 0, base: CGFloat = 1, side: CGFloat = 1, start = CGPoint.zero, drag = CGPoint.zero, level = 0, isOver = false
    private var settling: UUID?
    private let step = UISelectionFeedbackGenerator(), bump = UIImpactFeedbackGenerator(style: .soft)

    init(_ p: Page) {
        page = p
        super.init()
        let g = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        g.delegate = self
        p.list.addGestureRecognizer(g)
    }

    /// Two fingers moving at a slant start a scroll first, and the pinch takes over from it.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { o == list.panGestureRecognizer }
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { !Type.isLarge && (settling != nil || nearest(g.location(in: list)) != nil) }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began:
            list.panGestureRecognizer.isEnabled = false
            list.panGestureRecognizer.isEnabled = true
            settling == nil ? begin(g) : grab()
            guard from != nil else { return }
            base = side / g.scale
            start = CGPoint(x: g.location(in: page.view).x - drag.x, y: g.location(in: page.view).y - drag.y)
            step.prepare()
            bump.prepare()
        case .changed:
            guard from != nil else { return }
            if g.numberOfTouches == 2 { let p = g.location(in: page.view); drag = CGPoint(x: p.x - start.x, y: p.y - start.y) }
            follow(base * g.scale)
        case .ended, .cancelled, .failed: settle(g.scale > 0 ? g.velocity / g.scale : 0)
        default: break
        }
    }

    private func nearest(_ p: CGPoint) -> IndexPath? {
        func far(_ i: IndexPath) -> CGFloat { list.layoutAttributesForItem(at: i).map { hypot($0.frame.midX - p.x, $0.frame.midY - p.y) } ?? .infinity }
        return list.indexPathsForVisibleItems.filter { page.isGrid($0.section) }.min { far($0) < far($1) }
    }

    private func begin(_ g: UIPinchGestureRecognizer) {
        guard let p = nearest(g.location(in: list)), let r = rest(p) else { return }
        (held, from, to, top, side, drag, level, isOver) = (p, r, nil, r.top, r.side, .zero, r.n, false)
        let most = Int(list.bounds.height / page.side(4) + 1) * 4
        page.collectionView(list, prefetchItemsAt: (max(0, p.item - most)..<p.item + most).map { IndexPath(item: $0, section: p.section) })
        if let h = list.visibleSupplementaryViews(ofKind: "head").first, let s = h.snapshotView(afterScreenUpdates: false) {
            s.frame = h.convert(h.bounds, to: page.view)
            page.view.insertSubview(s, belowSubview: page.edge)
            title = s
        }
    }

    private func rest(_ p: IndexPath) -> Rest? {
        list.layoutAttributesForItem(at: p).map { Rest(n: page.across, side: $0.frame.width, at: CGPoint(x: $0.frame.midX, y: $0.frame.midY - list.contentOffset.y), top: list.contentOffset.y) }
    }

    /// Lays the list out with `n` across, with the held cover as near to where it was as the page's ends allow.
    private func lay(_ n: Int, _ old: Rest) -> Rest? {
        guard let held else { return nil }
        list.transform = .identity
        list.alpha = 1
        page.lay(n)
        guard let a = list.layoutAttributesForItem(at: held) else { return nil }
        let low = -list.adjustedContentInset.top, high = max(low, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
        list.contentOffset.y = min(max(a.frame.midY - old.at.y, low), high)
        list.layoutIfNeeded()
        list.visibleSupplementaryViews(ofKind: "head").forEach { $0.alpha = 0 }
        return rest(held)
    }

    private func picture() {
        ghost?.removeFromSuperview()
        let low = list.visibleSupplementaryViews(ofKind: "head").first.map { max(0, $0.frame.maxY - list.contentOffset.y) } ?? 0
        let box = UIView(frame: list.frame), r = CGRect(x: 0, y: list.contentOffset.y + low, width: list.bounds.width, height: list.bounds.height - low)
        if let s = list.resizableSnapshotView(from: r, afterScreenUpdates: false, withCapInsets: .zero) { s.frame.origin.y = low; box.addSubview(s) }
        box.isUserInteractionEnabled = false
        ghost = box
    }

    private func follow(_ want: CGFloat) {
        guard var a = from else { return }
        let least = page.side(4), most = page.side(2), past = want > most ? want / most : want < least ? least / want : 1
        let give = 1 + (want > most ? 0.14 : 0.08) * (1 - 1 / (1 + 2 * (past - 1)))
        side = want > most ? most * give : want < least ? least / give : want
        if past > 1.03 { if !isOver { isOver = true; bump.impactOccurred(intensity: 0.7) } } else { isOver = false }

        if let b = to, (side - b.side) * (b.side - a.side) > 0, (2...4).contains(2 * b.n - a.n) {
            draw()
            list.transform = .identity
            list.alpha = 1
            picture()
            (a, from, to) = (b, b, lay(2 * b.n - a.n, b))
            stack()
        } else if to.map({ (side - a.side) * ($0.side - a.side) < 0 }) ?? (side != a.side) {
            let n = a.n + (side > a.side ? -1 : 1)
            if (2...4).contains(n) {
                if to == nil { picture() }
                to = lay(n, a)
                stack()
            }
        }
        draw()
        if let b = to { feel(progress > turn ? b.n : a.n) }
    }

    /// The grid with fewer across goes in front. Shrunk, it doesn't reach the screen's edges, and the other one always does.
    private func stack() {
        guard let ghost, let from, let to else { return }
        if to.n > from.n { page.view.insertSubview(ghost, aboveSubview: list) } else { page.view.insertSubview(ghost, belowSubview: list) }
        [list, ghost].forEach { $0.layer.removeAnimation(forKey: "opacity") }
        list.alpha = 0
        ghost.alpha = 1
    }

    /// Two grids mixed together are hard to look at, so one takes over from the other quickly however slowly the fingers move.
    private func show(_ n: Int) {
        guard let ghost, let from, let to else { return }
        let front: UIView = to.n > from.n ? ghost : list, back: UIView = to.n > from.n ? list : ghost, isFront = n == min(from.n, to.n)
        UIView.animate(withDuration: (isFront ? 0.16 : 0.06) * slow, delay: isFront ? 0.1 * slow : 0, options: [.beginFromCurrentState, .allowUserInteraction]) { back.alpha = isFront ? 0 : 1 }
        UIView.animate(withDuration: 0.18 * slow, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) { front.alpha = isFront ? 1 : 0 }
    }

    /// Where one grid takes over: nearer the one with fewer across, so its sides are almost at the edges by then.
    private var turn: CGFloat { from.flatMap { a in to.map { $0.n < a.n ? 0.6 : 0.4 } } ?? 0.5 }

    private var progress: CGFloat { from.flatMap { a in to.map { CoreGraphics.log(side / a.side) / CoreGraphics.log($0.side / a.side) } } ?? 0 }

    private func draw() {
        guard let a = from else { return }
        let t = progress, b = to ?? a, c = list.center
        let q = CGPoint(x: a.at.x + (b.at.x - a.at.x) * t + drag.x, y: a.at.y + (b.at.y - a.at.y) * t + drag.y)
        func moved(_ r: Rest) -> CGAffineTransform {
            let s = side / r.side, w = abs(s - 1) * c.x, h = abs(s - 1) * c.y
            // Enlarged, it always covers the screen. Shrunk, it always stays inside it.
            return CGAffineTransform(translationX: min(w, max(-w, q.x - c.x - s * (r.at.x - c.x))), y: min(h, max(-h, q.y - c.y - s * (r.at.y - c.y)))).scaledBy(x: s, y: s)
        }
        list.transform = moved(b)
        ghost?.transform = moved(a)
        title?.transform = CGAffineTransform(translationX: 0, y: top - a.top - (b.top - a.top) * t)
    }

    private func feel(_ n: Int) {
        guard n != level else { return }
        level = n
        show(n)
        step.selectionChanged()
        step.prepare()
    }

    /// Fingers came back while it was settling, so it carries on from where it is.
    private func grab() {
        guard let b = to ?? from, let l = list.layer.presentation(), let a = from else { return settling = nil }
        settling = nil
        side = b.side * l.affineTransform().a
        let at = CGPoint(x: list.center.x + l.affineTransform().tx + side / b.side * (b.at.x - list.center.x), y: list.center.y + l.affineTransform().ty + side / b.side * (b.at.y - list.center.y)), t = progress
        drag = CGPoint(x: at.x - a.at.x - (b.at.x - a.at.x) * t, y: at.y - a.at.y - (b.at.y - a.at.y) * t)
        for v in [list, ghost, title] { v?.layer.removeAllAnimations() }
        draw()
    }

    private func settle(_ speed: CGFloat) {
        guard let a = from, settling == nil else { return }
        let b = to ?? a, coming = side * exp(min(0.5, max(-0.5, speed * 0.12)))
        let goes = to != nil && CoreGraphics.log(coming / a.side) / CoreGraphics.log(b.side / a.side) > turn, end = goes ? b : a, way = end.side - side
        feel(end.n)
        let id = UUID()
        settling = id
        UIView.animate(springDuration: 0.4 * slow, bounce: model.calm ? 0 : 0.14, initialSpringVelocity: abs(way) > 1 ? min(12, max(-12, speed * side / way)) : 0, options: .allowUserInteraction) { [self] in
            side = end.side
            drag = .zero
            draw()
        } completion: { [weak self] _ in if self?.settling == id { self?.finish() } }
    }

    /// A scroll began before it had settled.
    func rest() { if settling != nil { finish() } }

    private func finish() {
        guard let a = from else { return }
        settling = nil
        for v in [list, ghost, title] { v?.layer.removeAllAnimations() }
        if level == a.n, to != nil { _ = lay(a.n, a); list.contentOffset.y = a.top }
        list.transform = .identity
        list.alpha = 1
        list.visibleSupplementaryViews(ofKind: "head").forEach { $0.alpha = 1 }
        ghost?.removeFromSuperview()
        title?.removeFromSuperview()
        (from, to, held, ghost, title) = (nil, nil, nil, nil, nil)
        Page.keep(across: level)
    }
}
