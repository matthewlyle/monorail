import SafariServices
import SwiftUI

/// The first time: the app's name on black, then the first library's albums on a wall that comes round and becomes Home.
final class WelcomeController: UIViewController, SFSafariViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    private let front = Front(), air = UIView(), shade = CAGradientLayer(), scroll = UIScrollView()
    private var words: Words?, buttons: Words?, list: UIHostingController<ChooseLibrary>?
    private var now: Music.Welcome?, asked: Music.Welcome?, reason: String?, since = ContinuousClock.now
    private var waiting: Task<Void, Never>?, growing: Task<Void, Never>?, offering: Task<Void, Never>?
    private var wall: Wall?, skipped = false, filled = false

    /// Whether the name is showing.
    @Observable final class Front { var on = false }
    private struct Name: View {
        let front: Front
        var body: some View {
            ZStack {
                if front.on {
                    Grooves(light: .zero, phone: true, calm: model.calm)
                        .transition(.modifier(active: Hazy(by: model.calm ? 0 : 7), identity: Hazy(by: 0)).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea()
            .animation(.easeInOut(duration: 0.45 * slow), value: front.on)
        }
    }
    private struct Hazy: ViewModifier {
        let by: CGFloat
        func body(content: Content) -> some View { content.blur(radius: by) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let name = UIHostingController(rootView: Name(front: front))
        name.view.backgroundColor = .clear
        name.view.isUserInteractionEnabled = false
        name.safeAreaRegions = []
        air.isUserInteractionEnabled = false
        air.clipsToBounds = true
        shade.colors = [UIColor.clear.cgColor, UIColor(white: 0, alpha: 0.85).cgColor]
        shade.endPoint = CGPoint(x: 0.5, y: 0.6)
        shade.opacity = 0
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.delaysContentTouches = false
        scroll.topEdgeEffect.isHidden = true
        scroll.bottomEdgeEffect.isHidden = true
        addChild(name)
        for v in [air, name.view!, scroll] { view.addSubview(v); v.frame = view.bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight] }
        name.didMove(toParent: self)
        view.layer.insertSublayer(shade, below: scroll.layer)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        scroll.addGestureRecognizer(tap)
    }

    private var laid = CGSize.zero
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard laid != view.bounds.size else { return }
        laid = view.bounds.size
        quietly { shade.frame = CGRect(x: 0, y: laid.height - 260, width: laid.width, height: 260) }
        arrange()
    }

    override func updateProperties() {
        super.updateProperties()
        guard let w = model.welcome else { return }
        if w != asked { ask(w) } else if w == .hello, model.trouble != reason { say(w, moving: true) }
    }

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
        offering?.cancel()
        clear()
        skipped = false
        let choosing = w == .choosing
        front.on = w == .hello || w == .waiting || w == .finding
        if choosing { choose() } else if let l = list { list = nil; leave(l) }
        say(w, moving: was != nil)
        if w.isLack { Touch.no() }
        if case .getting(let m) = w { get(m) }
        guard was != nil else { return }
        UIAccessibility.post(notification: .screenChanged, argument: choosing ? list?.view : words?.top ?? buttons?.top)
    }

    private func fade(_ time: Double, after: Double = 0, _ f: @escaping () -> Void, done: @escaping () -> Void = {}) {
        UIView.animate(withDuration: time * slow, delay: after * slow, options: [.beginFromCurrentState, .allowUserInteraction], animations: f) { _ in done() }
    }

    private func say(_ w: Music.Welcome, moving: Bool) {
        if w == .hello { reason = model.trouble }
        for old in [words, buttons].compactMap(\.self) { fade(moving ? 0.12 : 0) { old.alpha = 0 } done: { old.removeFromSuperview() } }
        (words, buttons) = script(w)
        for v in [words, buttons].compactMap(\.self) { scroll.addSubview(v) }
        arrange()
        // Finding is often over before there's anything to read.
        words?.arrive(after: w == .finding || !moving ? 0.35 : 0.12)
        if w == .hello, let b = buttons { b.rise(b.frame.height + view.bounds.height - b.frame.maxY) } else { buttons?.arrive(after: 0.12) }
    }

    /// What's said, and the buttons at the bottom.
    private func script(_ w: Music.Welcome) -> (Words?, Words?) {
        func sorry(_ t: String, _ why: String, _ again: String) -> (Words?, Words?) {
            (Words([.name(t, 28), .line(why, grey)], foot: model.listing.who.isEmpty ? nil : Say.signedInAs(model.listing.who)),
             Words([], buttons: [.pill(again) { [weak self] in self?.again() }, .pill(Say.signOut, quiet: true) { Touch.tap(); model.signOut() }]))
        }
        switch w {
        case .hello: return (model.trouble.map { Words([.line($0, grey)]) }, Words([], buttons: [.pill(Say.signIn) { Touch.tap(); model.signIn() }]))
        case .waiting: return (Words([.line(Say.finishOnPlex, grey)]), Words([], buttons: [.pill(Say.cancel, quiet: true) { Touch.tap(); model.stopSigningIn() }]))
        case .finding: return (Words([.line(Say.findingLibraries, grey)]), nil)
        case .choosing, .getting: return (nil, nil)
        case .none: return sorry(Say.noLibraries, Say.noLibrariesWhy, Say.checkAgain)
        case .away(nil): return sorry(Say.cantReachPlex, Say.checkInternet, Say.tryAgain)
        case .away(let name?):
            let mine = model.listing.servers.contains { $0.name == name && $0.owned }
            return sorry(Say.cantReach(name), mine ? Say.checkServer : Say.checkSharedServer, Say.tryAgain)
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

    /// The words sit under the name, or in the middle without it. With large text they push the buttons down, and after that the page scrolls.
    private func arrange() {
        let all = view.bounds, h = all.height, safe = view.safeAreaInsets
        guard h > 0, let w = now else { return }
        func tall(_ v: Words?) -> CGFloat { v?.sizeThatFits(CGSize(width: all.width - 64, height: .infinity)).height ?? 0 }
        let said = tall(words), low = tall(buttons), named = w == .hello || w == .waiting || w == .finding, top = named ? h / 2 + 34 : max(safe.top + 24, (h - said) / 2 - 16)
        words?.frame = CGRect(x: 32, y: top, width: all.width - 64, height: said)
        let y = max(h - 64 - low, top + said + 24)
        buttons?.frame = CGRect(x: 32, y: y, width: all.width - 64, height: low)
        for v in [words, buttons] { v?.layoutIfNeeded() }
        scroll.contentSize = CGSize(width: all.width, height: buttons == nil ? h : max(h, y + low + safe.bottom + 12))
        scroll.contentOffset = .zero
    }

    func resized() {
        guard let w = now else { return }
        if case .getting(let m) = w { return go(.getting(m)) }
        say(w, moving: false)
    }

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

    private func get(_ m: Shelfmark) {
        filled = false
        growing = Task { [weak self] in
            let count = Task { await model.piles.count(m) }
            defer { count.cancel() }
            await self?.raise(m)
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
        }
        offering = Task { [weak self] in
            // Nothing is written over the wall unless it takes a while.
            if !model.calm { try? await Task.sleep(for: .seconds(3 * slow)) }
            guard !Task.isCancelled, let self else { return }
            let w = Words([.count(library(m)?.albums ?? 0, .white)]), b = model.listing.servers.filter(\.reached).flatMap(\.libraries).count > 1 ? Words([], buttons: [.pill(Say.chooseAnother, quiet: true) { Touch.tap(); model.chooseAgain() }]) : nil
            (words, buttons) = (w, b)
            for v in [w, b].compactMap(\.self) { v.alpha = 0; scroll.addSubview(v) }
            arrange()
            w.frame.origin.y = (b?.frame.minY ?? view.bounds.height - 74) - w.frame.height - 16
            shade.fade(from: 0, to: 1, 0.4)
            fade(0.4) { w.alpha = 1 }
            try? await Task.sleep(for: .seconds(2 * slow))
            if !Task.isCancelled { fade(0.3) { b?.alpha = 1 } }
        }
    }

    private func raise(_ m: Shelfmark) async {
        guard !model.calm else { return }
        // The name is gone before anything else comes.
        let start = ContinuousClock.now, l = await model.piles.first(m), left = Duration.seconds(0.4 * slow) - start.duration(to: .now)
        if left > .zero { try? await Task.sleep(for: left) }
        guard !Task.isCancelled, view.bounds.width > 0 else { return }
        let place = TileCell.places(view.safeAreaInsets.top), seats = l.filter { $0.place != nil }.map { ($0.id, place($0.place!)) }.filter { view.bounds.intersects($0.1) }
        let w = Wall(view.bounds.size, side: TileCell.wide, step: TileCell.wide + 14, line: place(2).origin, seats: seats, rest: l.map(\.id))
        wall = w
        quietly { air.layer.addSublayer(w.layer) }
        w.start()
        await model.piles.fill(w, m, l)
        filled = !Task.isCancelled
    }

    private func clear() {
        if shade.opacity > 0 { shade.fade(from: 1, to: 0, 0.2) }
        guard let w = wall else { return }
        wall = nil
        w.layer.fade(from: 1, to: 0, 0.25)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * slow) { w.layer.removeFromSuperlayer() }
    }

    /// The library is ready. Its covers get a moment to come up, unless you've touched the screen.
    func poured() async {
        guard !model.calm, view.window != nil, case .getting(let m)? = asked else { return }
        let start = ContinuousClock.now
        while !skipped, asked == .getting(m), !filled, start.duration(to: .now) < .seconds(4 * slow) { try? await Task.sleep(for: .milliseconds(30)) }
        while !skipped, asked == .getting(m), let w = wall, w.covers > 0, CACurrentMediaTime() - w.latest < 1 * slow { try? await Task.sleep(for: .milliseconds(30)) }
    }

    @objc private func tapped() { if case .getting = now { skipped = true } }

    func stop() { for t in [growing, offering] { t?.cancel() } }

    /// Turns the wall round onto Home. Gives back which of the seats have a cover coming.
    func land(_ seats: [Wall.Seat], card: CGRect?) -> Set<Int> {
        Touch.tap()
        fade(0.2) { self.scroll.alpha = 0 }
        if shade.opacity > 0 { shade.fade(from: 1, to: 0, 0.3) }
        guard let wall, wall.covers > 0 else { return [] }
        view.backgroundColor = .clear
        return wall.land(seats, card: card)
    }
}

private extension Music.Welcome {
    var isLack: Bool { switch self { case .none, .away: true; default: false } }
}

private final class Words: UIView {
    enum Part { case name(String, CGFloat), line(String, UIColor), count(Int, UIColor) }
    private let stack = UIStackView()

    init(_ parts: [Part], buttons: [UIButton] = [], foot: String? = nil) {
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.alignment = buttons.isEmpty ? .fill : .center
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
            if let l = stack.arrangedSubviews.last { stack.setCustomSpacing(10, after: l) }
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

    var top: UIView? { stack.arrangedSubviews.first }
    override func sizeThatFits(_ s: CGSize) -> CGSize { stack.systemLayoutSizeFitting(CGSize(width: s.width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel) }
    override func layoutSubviews() { super.layoutSubviews(); stack.frame = bounds }

    func arrive(after: Double) {
        for (i, v) in stack.arrangedSubviews.enumerated() {
            let wait = after + (model.calm ? 0 : 0.08 * Double(i))
            v.layer.fade(from: 0, to: 1, model.calm ? 0.25 : 0.4, after: wait)
            if !model.calm { v.layer.glide("transform.translation.y", to: 0, 0.5, after: wait, from: 8, (0.2, 0.9, 0.3, 1)) }
        }
    }

    /// Comes up from under the screen once the name is there.
    func rise(_ far: CGFloat) {
        if model.calm { return layer.fade(from: 0, to: 1, 0.3, after: 1.2) }
        layer.spring("transform.translation.y", far, 0, time: 0.9, bounce: 0.15, after: 1.2)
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
            text = Say.getting(Say.albums(all))
        }
        required init?(coder: NSCoder) { fatalError() }
        override func updateProperties() {
            super.updateProperties()
            guard model.piles.growing != nil else { return }
            let n = Int(Double(all) * model.piles.arrived), t = n == 0 ? Say.getting(Say.albums(all)) : Say.gettingOf(n.formatted(), Say.albums(all))
            if t != text { text = t }
        }
    }
}

private extension UIButton {
    static func pill(_ t: String, quiet: Bool = false, _ act: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.attributedTitle = AttributedString(t, attributes: AttributeContainer([.font: UIFont.round(17, .semibold)]))
        c.titleAlignment = .center
        c.baseForegroundColor = quiet ? .white : .black
        c.background.backgroundColor = quiet ? UIColor(white: 1, alpha: 0.14) : .white
        c.cornerStyle = .capsule
        c.contentInsets = .init(top: 13, leading: 28, bottom: 13, trailing: 28)
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in act() })
        b.configurationUpdateHandler = { b in
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                b.transform = b.isHighlighted && !model.calm ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            }
        }
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        return b
    }
}
