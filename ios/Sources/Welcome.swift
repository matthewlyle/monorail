import SafariServices
import SwiftUI

/// The first time: the icon's speaker fills the screen until there's a library. Its covers come out of the cone and are thrown into Home.
final class WelcomeController: UIViewController, SFSafariViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    private let dusk = UIView(), colours = Speaker.dusk(), speaker = Speaker(), host = UIView()
    private let scroll = UIScrollView(), air = UIView()
    private var words: Words?, list: UIHostingController<ChooseLibrary>?
    private var now: Music.Welcome?, asked: Music.Welcome?, reason: String?, since = ContinuousClock.now
    private var waiting: Task<Void, Never>?, growing: Task<Void, Never>?, throwing: Task<Void, Never>?, offering: Task<Void, Never>?
    private var out: [Thrown] = [], coming: [Piles.Card] = [], free: [Int] = [], skipped = false
    /// How large the speaker is without anything in its way, as a share of the screen's height.
    private static let full = 470.0 / 860, less = 376.0 / 860

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        dusk.layer.addSublayer(colours)
        dusk.isUserInteractionEnabled = false
        host.layer.addSublayer(speaker.layer)
        host.isUserInteractionEnabled = false
        air.isUserInteractionEnabled = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.delaysContentTouches = false
        scroll.topEdgeEffect.isHidden = true
        scroll.bottomEdgeEffect.isHidden = true
        for v in [dusk, scroll, air] { view.addSubview(v); v.frame = view.bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight] }
        scroll.addSubview(host)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        scroll.addGestureRecognizer(tap)
        NotificationCenter.default.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard colours.frame != view.bounds else { return }
        quietly { colours.frame = view.bounds }
        arrange()
    }

    override func updateProperties() {
        super.updateProperties()
        guard let w = model.welcome else { return }
        if w != asked { ask(w) } else if w == .hello, model.trouble != reason { say(w, moving: true) }
        if case .getting(let m) = w {
            for c in model.piles.cards[m] ?? [] where !out.contains(where: { $0.card.id == c.id }) && !coming.contains(where: { $0.id == c.id }) { coming.append(c) }
            toss()
        }
    }

    // MARK: From page to page

    private func ask(_ w: Music.Welcome) {
        asked = w
        waiting?.cancel()
        // Trying again always looks like trying, however quickly it fails.
        let left = Duration.seconds(0.9) - since.duration(to: .now)
        guard now == .finding, w.isLack, left > .zero else { return go(w) }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: left)
            if !Task.isCancelled { self?.go(w) }
        }
    }

    private func go(_ w: Music.Welcome) {
        let was = now
        now = w
        since = .now
        if w != .waiting, let p = presentedViewController, !p.isBeingPresented, !p.isBeingDismissed { p.dismiss(animated: true) }
        growing?.cancel()
        throwing?.cancel()
        throwing = nil
        offering?.cancel()
        clearAir()
        skipped = false
        let lit = !w.isLack, choosing = w == .choosing
        fade(0.5) { self.dusk.alpha = lit && !choosing ? 1 : 0 }
        speaker.turn(on: lit, time: was == nil ? 0 : 0.5 * slow)
        beat()
        if choosing { choose() } else if let l = list { list = nil; leave(l) }
        say(w, moving: was != nil)
        if w.isLack { Touch.no() }
        if case .getting(let m) = w { get(m) }
        guard was != nil else { return }
        UIAccessibility.post(notification: .screenChanged, argument: choosing ? list?.view : words?.first)
    }

    private func beat() { speaker.beat(!model.calm && now?.isLack != true && now != .choosing) }

    private func fade(_ time: Double, after: Double = 0, _ f: @escaping () -> Void, done: @escaping () -> Void = {}) {
        UIView.animate(withDuration: time * slow, delay: after * slow, options: [.beginFromCurrentState, .allowUserInteraction], animations: f) { _ in done() }
    }

    /// Changes the words, and gives the speaker the space they leave.
    private func say(_ w: Music.Welcome, moving: Bool) {
        if w == .hello { reason = model.trouble }
        if let old = words { fade(moving ? 0.12 : 0) { old.alpha = 0 } done: { old.removeFromSuperview() } }
        words = script(w)
        if let words { scroll.addSubview(words) }
        arrange(moving: moving)
        guard let words else { return }
        // Finding is often over before there's anything to read.
        words.arrive(after: w == .finding ? 0.35 : now == nil || !moving ? 0.35 : 0.12)
    }

    private func script(_ w: Music.Welcome) -> Words? {
        func sorry(_ t: String, _ why: String, _ again: String) -> Words {
            Words([.name(t, 28), .line(why, grey)], buttons: [.pill(again) { [weak self] in self?.again() }, .pill("Sign out", quiet: true) { Touch.tap(); model.signOut() }],
                  foot: model.listing.who.isEmpty ? nil : "Signed in as \(model.listing.who)")
        }
        let soft = UIColor(white: 1, alpha: 0.8)
        switch w {
        case .hello:
            return Words([.name("tinytunes", 44)] + (model.trouble.map { [.line($0, soft)] } ?? []), buttons: [.pill("Sign in with Plex") { [weak self] in
                self?.thump(1.6)
                model.signIn()
            }])
        case .waiting:
            return Words([.name("tinytunes", 44), .line("Finish on Plex's page.", soft)], buttons: [.pill("Cancel", quiet: true) { Touch.tap(); model.stopSigningIn() }])
        case .finding: return Words([.line("Finding your libraries", soft)])
        case .choosing: return nil
        case .getting(let m):
            let l = library(m)
            return Words([.name(l?.title ?? "", 22), .count(l?.albums ?? 0, soft)])
        case .none:
            return sorry("No music libraries", "Your Plex account can't open any. Add music to your server, or ask someone to share theirs with you.", "Check again")
        case .away(nil): return sorry("Can't reach Plex", "Check your internet connection.", "Try again")
        case .away(let name?):
            let mine = model.listing.servers.contains { $0.name == name && $0.owned }
            return sorry("Can't reach \(name)", mine ? "Make sure it's turned on and connected to the internet." : "Ask whoever shares it to check that it's on.", "Try again")
        }
    }

    private func library(_ m: Shelfmark) -> Listing.Library? { model.listing.servers.first { $0.id == m.server }?.libraries.first { $0.section == m.section } }

    private func again() {
        Touch.tap()
        Task {
            // It can fail before the next frame, and the page would never hear it had tried.
            ask(.finding)
            await model.look()
        }
    }

    /// The words sit under the speaker. When there are more of them the speaker gets smaller, and after that the page scrolls.
    private func arrange(moving: Bool = false) {
        let all = view.bounds, h = all.height, safe = view.safeAreaInsets
        guard h > 0, let w = now else { return }
        let was = host.layer.presentation()?.frame ?? host.frame
        var top = 572 / 860 * h, tall = 0.0, end = h - safe.bottom - 12
        if let words {
            tall = words.sizeThatFits(CGSize(width: all.width - 64, height: .infinity)).height
            if w.isLack { top = 516 / 860 * h }
            // Clear of the covers that come to rest on both sides under it.
            if case .getting = w { end = 0.76 * h - 46 }
            top = min(top, end - tall)
        }
        let roof = max(safe.top + 14, (w.isLack ? 82 : 92) / 860 * h), high = min((w.isLack ? Self.less : Self.full) * h, max(130, top - 8 - roof))
        top = max(top, roof + high + 8)
        words?.frame = CGRect(x: 32, y: top, width: all.width - 64, height: tall)
        words?.layoutIfNeeded()
        scroll.contentSize = CGSize(width: all.width, height: max(h, top + tall + safe.bottom + 12))
        if !moving { scroll.contentOffset = .zero }
        let to = CGRect(x: (all.width - high * Speaker.shape) / 2, y: roof, width: high * Speaker.shape, height: high), hidden = w == .choosing
        guard moving, !model.calm else {
            host.transform = .identity
            host.frame = to
            speaker.place(center: CGPoint(x: to.width / 2, y: high / 2), height: high)
            return fade(moving ? 0.25 : 0) { self.host.alpha = hidden ? 0 : 1 }
        }
        if hidden {
            return UIView.animate(withDuration: 0.4 * slow, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.host.alpha = 0
                self.host.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
            }
        }
        UIView.performWithoutAnimation {
            host.transform = .identity
            host.frame = to
            speaker.place(center: CGPoint(x: to.width / 2, y: high / 2), height: high)
            if was.height > 0 { host.transform = CGAffineTransform(translationX: was.midX - to.midX, y: was.midY - to.midY).scaledBy(x: was.height / high, y: was.height / high) }
        }
        let a = UIViewPropertyAnimator(duration: 0.55 * slow, controlPoint1: CGPoint(x: 0.3, y: 0), controlPoint2: CGPoint(x: 0.1, y: 1)) { self.host.transform = .identity }
        a.startAnimation()
        fade(0.4) { self.host.alpha = 1 }
    }

    /// The text size changed.
    func resized() {
        guard let w = now else { return }
        say(w, moving: false)
        guard case .getting = w else { return }
        if let b = button { offering?.cancel(); offer(after: b.alpha == 1 ? 0 : max(0, 5 - since.duration(to: .now) / .seconds(1))) }
        clear()
    }

    // MARK: Signing in

    /// Plex's own page, over the speaker. It closes by itself.
    func show(_ page: URL) {
        let s = SFSafariViewController(url: ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"].flatMap(URL.init) ?? page)
        s.modalPresentationStyle = .pageSheet
        s.delegate = self
        s.presentationController?.delegate = self
        // It may have been finished while the page was still opening.
        present(s, animated: true) { [weak s] in if model.stage != .waiting { s?.dismiss(animated: true) } }
    }
    func safariViewControllerDidFinish(_ c: SFSafariViewController) { model.stopSigningIn() }
    func presentationControllerDidDismiss(_ p: UIPresentationController) { model.stopSigningIn() }

    // MARK: Choosing

    private func choose() {
        guard list == nil else { return }
        let l = UIHostingController(rootView: ChooseLibrary())
        l.view.backgroundColor = .clear
        l.view.frame = view.bounds
        l.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(l)
        view.addSubview(l.view)
        l.didMove(toParent: self)
        list = l
    }

    private func leave(_ l: UIViewController) {
        l.view.isUserInteractionEnabled = false
        fade(0.22) { l.view.alpha = 0 } done: {
            l.willMove(toParent: nil)
            l.view.removeFromSuperview()
            l.removeFromParent()
        }
    }

    // MARK: Covers

    private func get(_ m: Shelfmark) {
        growing = Task { await model.piles.grow(m, albums: library(m)?.albums ?? 0) }
        if model.listing.servers.filter(\.reached).flatMap(\.libraries).count > 1 { offer(after: 5) }
        clear()
    }

    /// Covers stay clear of it, so it has its place before it shows.
    private func offer(after: Double) {
        let b = UIButton.pill("Choose another", quiet: true, small: true) { Touch.tap(); model.chooseAgain() }, size = b.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        // Large words push it down.
        b.frame = CGRect(x: (view.bounds.width - size.width) / 2, y: max(0.845 * view.bounds.height - size.height / 2, (words?.frame.maxY ?? 0) + 12), width: size.width, height: size.height)
        b.alpha = 0
        button?.removeFromSuperview()
        button = b
        scroll.addSubview(b)
        offering = Task { [weak self] in
            try? await Task.sleep(for: .seconds(after))
            if !Task.isCancelled { self?.fade(0.4) { b.alpha = 1 } }
        }
    }
    private weak var button: UIButton?

    /// The places where a cover wouldn't be under any words.
    private func clear() {
        let l = Speaker.spots(wide: false), taken = [words?.inked, button?.frame].compactMap(\.self)
        free = l.indices.filter { i in
            let r = CGRect(x: l[i].x * view.bounds.width - Thrown.side / 2, y: l[i].y * view.bounds.height - Thrown.side / 2, width: Thrown.side, height: Thrown.side)
            return !taken.contains { $0.intersects(r) }
        }
        for t in out where !free.contains(t.spot) { fade(0.2) { t.alpha = 0 } }
    }

    /// One at a time, each with a thump.
    private func toss() {
        guard throwing == nil, !coming.isEmpty, !model.calm else { return }
        throwing = Task { [weak self] in
            if let s = self?.since { try? await Task.sleep(for: max(.zero, .seconds(0.42 * slow) - s.duration(to: .now))) }
            while !Task.isCancelled, let self, !coming.isEmpty {
                shoot(coming.removeFirst())
                try? await Task.sleep(for: .seconds((out.count < 3 ? 0.26 : 0.15) * slow))
            }
            if !Task.isCancelled { self?.throwing = nil }
        }
    }

    /// Where the large cone is on screen.
    var mouth: CGPoint { host.convert(speaker.mouth, to: view) }

    private func shoot(_ c: Piles.Card) {
        guard !free.isEmpty else { return }
        let spot = free[out.count % free.count], t = Thrown(c, spot), from = mouth, at = Speaker.spots(wide: false)[spot], lean = Piles.angle(c.lean + (out.count >= free.count ? 5 : 0)) * .pi / 180
        speaker.thump(0.8)
        Touch.soft()
        for o in out { o.nudge(from: from) }
        out.append(t)
        UIView.performWithoutAnimation {
            t.center = from
            t.transform = CGAffineTransform(rotationAngle: -3 * lean).scaledBy(x: 0.14, y: 0.14)
            t.alpha = 0
            air.addSubview(t)
        }
        UIView.animate(withDuration: 0.11 * slow) { t.alpha = 1 }
        let a = UIViewPropertyAnimator(duration: 0.62 * slow, controlPoint1: CGPoint(x: 0.22, y: 1.15), controlPoint2: CGPoint(x: 0.36, y: 1)) { [view = view!] in
            t.center = CGPoint(x: at.x * view.bounds.width, y: at.y * view.bounds.height)
            t.transform = CGAffineTransform(rotationAngle: lean)
        }
        a.startAnimation()
    }

    private func clearAir() {
        coming = []
        let gone = out
        out = []
        fade(0.2) { gone.forEach { $0.alpha = 0 } } done: { gone.forEach { $0.removeFromSuperview() } }
        if let b = button { fade(0.2) { b.alpha = 0 } done: { b.removeFromSuperview() } }
    }

    /// Returns once enough covers are out, or there are no more to come.
    func poured() async {
        guard !model.calm, view.window != nil, case .getting(let m)? = asked else { return }
        let all = library(m)?.albums ?? 0, want = min(all > 3000 ? 24 : 12, all)
        var count = out.count, quiet = ContinuousClock.now
        while !skipped, asked == .getting(m), out.count < want {
            if out.count != count || !coming.isEmpty { (count, quiet) = (out.count, .now) }
            if quiet.duration(to: .now) > .seconds(1.6) { break }
            try? await Task.sleep(for: .milliseconds(30))
        }
        if !skipped { try? await Task.sleep(for: .seconds(0.42 * slow)) }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let now, now != .choosing, !now.isLack else { return }
        if case .getting = now { skipped = true }
        if host.frame.contains(g.location(in: scroll)), !(scroll.hitTest(g.location(in: scroll), with: nil) is UIButton) { thump(1.5) }
    }

    private func thump(_ k: Double) {
        Touch.tap()
        if !model.calm { speaker.thump(k) }
    }

    // MARK: Landing

    var covers: [Thrown] { out }

    /// The library is about to open, so nothing more comes out.
    func stop() { for t in [throwing, growing, offering] { t?.cancel() } }

    /// One last thump. The speaker comes forward and is gone, and its colours fade off Home.
    func burst() {
        Touch.tap()
        speaker.thump(1.8)
        air.isHidden = true
        fade(0.16) { self.words?.alpha = 0; self.button?.alpha = 0 }
        UIView.animate(withDuration: 0.5 * slow, delay: 0.06 * slow, options: .curveEaseOut) { self.host.transform = CGAffineTransform(scaleX: 1.25, y: 1.25) }
        UIView.animate(withDuration: 0.25 * slow, delay: 0.06 * slow) { self.host.alpha = 0 }
        UIView.animate(withDuration: 0.5 * slow, delay: 0.06 * slow) { self.view.alpha = 0 }
    }
}

private extension Music.Welcome {
    /// There's nothing to play yet, and the speaker is off.
    var isLack: Bool { switch self { case .none, .away: true; default: false } }
}

/// A cover that came out of the speaker.
final class Thrown: UIView {
    static let side: CGFloat = 81
    let card: Piles.Card, spot: Int, picture = UIImageView()

    init(_ c: Piles.Card, _ spot: Int) {
        card = c
        self.spot = spot
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        picture.image = UIImage(cgImage: c.image)
        picture.contentMode = .scaleAspectFill
        picture.frame = bounds
        picture.layer.cornerRadius = 4.5
        picture.layer.cornerCurve = .continuous
        picture.layer.minificationFilter = .trilinear
        picture.clipsToBounds = true
        addSubview(picture)
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 8)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 4.5).cgPath
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A copy that stays where it is right now.
    func snapshot() -> UIView {
        let v = UIImageView(image: picture.image), p = layer.presentation() ?? layer
        v.contentMode = .scaleAspectFill
        v.clipsToBounds = true
        v.layer.cornerRadius = 4.5
        v.bounds.size = bounds.size
        v.center = p.position
        v.transform = p.affineTransform()
        return v
    }

    /// Every thump moves the ones already out a little.
    func nudge(from p: CGPoint) {
        let x = center.x - p.x, y = center.y - p.y, far = max(1, hypot(x, y)), a = CAKeyframeAnimation(keyPath: "transform.translation")
        a.values = [CGSize.zero, CGSize(width: x / far * 4, height: y / far * 4), CGSize.zero]
        a.keyTimes = [0, 0.25, 1]
        a.duration = 0.32 * slow
        a.isAdditive = true
        a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        picture.layer.add(a, forKey: "nudge")
    }
}

/// What's under the speaker: a name, a line or two, and buttons.
private final class Words: UIView {
    enum Part { case name(String, CGFloat), line(String, UIColor), count(Int, UIColor) }
    private let stack = UIStackView()

    init(_ parts: [Part], buttons: [UIButton] = [], foot: String? = nil) {
        super.init(frame: .zero)
        stack.axis = .vertical
        for (i, p) in parts.enumerated() {
            let l: UILabel
            switch p {
            case .name(let t, let size):
                l = label(.round(size, .bold), lines: size > 40 ? 1 : 0)
                l.adjustsFontSizeToFitWidth = size > 40
                l.text = t
                l.accessibilityTraits = .header
            case .line(let t, let c): l = label(.round(17), c, lines: 0); l.text = t
            case .count(let n, let c): l = Count(n, c)
            }
            l.textAlignment = .center
            stack.addArrangedSubview(l)
            if case .name(_, let size) = p { stack.setCustomSpacing(i == parts.count - 1 ? 0 : size < 25 ? 0 : 8, after: l) }
        }
        for (i, b) in buttons.enumerated() {
            if let l = stack.arrangedSubviews.last { stack.setCustomSpacing(i == 0 ? 26 : 10, after: l) }
            stack.addArrangedSubview(b)
        }
        if let foot {
            if let l = stack.arrangedSubviews.last { stack.setCustomSpacing(16, after: l) }
            let l = label(.round(15), UIColor(white: 0.57, alpha: 1), lines: 0)
            l.text = foot
            l.textAlignment = .center
            stack.addArrangedSubview(l)
        }
        addSubview(stack)
    }
    required init?(coder: NSCoder) { fatalError() }

    var first: UIView? { stack.arrangedSubviews.first }
    /// Where there's really something written, on screen.
    var inked: CGRect? {
        guard !stack.arrangedSubviews.isEmpty else { return nil }
        let w = min(bounds.width, stack.arrangedSubviews.map { $0.sizeThatFits(CGSize(width: bounds.width, height: .infinity)).width }.max() ?? 0)
        return CGRect(x: frame.midX - w / 2, y: frame.minY, width: w, height: frame.height)
    }

    override func sizeThatFits(_ s: CGSize) -> CGSize { stack.systemLayoutSizeFitting(CGSize(width: s.width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel) }
    override func layoutSubviews() { super.layoutSubviews(); stack.frame = bounds }

    /// One after the other, from just below.
    func arrive(after: Double) {
        for (i, v) in stack.arrangedSubviews.enumerated() {
            let wait = after + (model.calm ? 0 : 0.08 * Double(i))
            v.layer.fade(from: 0, to: 1, model.calm ? 0.25 : 0.4, after: wait)
            if !model.calm { v.layer.glide("transform.translation.y", to: 0, 0.5, after: wait, from: 8, (0.2, 0.9, 0.3, 1)) }
        }
    }

    /// By itself, so counting doesn't touch the rest.
    private final class Count: UILabel {
        private let all: Int
        init(_ n: Int, _ c: UIColor) {
            all = n
            super.init(frame: .zero)
            font = .digits(17)
            textColor = c
            adjustsFontSizeToFitWidth = true
            minimumScaleFactor = 0.6
            accessibilityTraits = .updatesFrequently
            text = "Getting \(Lists.count(all, "album"))"
        }
        required init?(coder: NSCoder) { fatalError() }
        override func updateProperties() {
            super.updateProperties()
            guard model.piles.growing != nil else { return }
            let n = Int(Double(all) * model.piles.arrived), t = n == 0 ? "Getting \(Lists.count(all, "album"))" : "Getting \(n.formatted()) of \(Lists.count(all, "album"))"
            if t != text { text = t }
        }
    }
}

private extension UIButton {
    /// White is the one to press.
    static func pill(_ t: String, quiet: Bool = false, small: Bool = false, _ act: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.attributedTitle = AttributedString(t, attributes: AttributeContainer([.font: UIFont.round(small ? 16 : 17, .semibold)]))
        c.titleAlignment = .center
        c.baseForegroundColor = quiet ? .white : .black
        c.background.backgroundColor = quiet ? UIColor(white: 1, alpha: 0.14) : .white
        c.cornerStyle = .capsule
        c.contentInsets = small ? .init(top: 11, leading: 20, bottom: 11, trailing: 20) : .init(top: 16, leading: 24, bottom: 16, trailing: 24)
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in act() })
        b.configurationUpdateHandler = { b in
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                b.transform = b.isHighlighted && !model.calm ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            }
        }
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: small ? 44 : 54).isActive = true
        return b
    }
}
