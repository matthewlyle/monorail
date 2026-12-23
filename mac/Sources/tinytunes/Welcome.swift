import AppKit
import SwiftUI

/// The first time: the icon's speaker fills the window, and the first library's covers come out of it.
/// It lies over the pages, and stays until its covers have landed on Home.
final class WelcomeView: NSView {
    private let model: Model
    private let below = Still(), page: NSHostingView<AnyView>, above = Still()
    private let dusk = Speaker.dusk(), speaker = Speaker()
    let keys = Keys()
    private(set) var part: Music.Welcome?
    private var work: Task<Void, Never>?
    private var covers: [Cover] = []
    private var last = ContinuousClock.now, skipped = false
    private var landing: HomePage?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private struct Cover { let id: String, layer: CALayer, image: CALayer, spot: CGPoint, lean: Double }
    private final class Still: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }

    init(model: Model) {
        self.model = model
        page = NSHostingView(rootView: AnyView(EmptyView()))
        super.init(frame: .zero)
        keys.choosing = true
        wantsLayer = true
        layer!.backgroundColor = .black
        for v in [below, page, above] {
            v.wantsLayer = true
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
        page.sizingOptions = []
        page.safeAreaRegions = []
        page.rootView = AnyView(WelcomePage(speak: { [weak self] in self?.thump($0) }, skip: { [weak self] in self?.skipped = true }).environment(model).environment(keys))
        below.layer!.addSublayer(dusk)
        below.layer!.addSublayer(speaker.layer)
        follow()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { landing == nil ? super.hitTest(p) : nil }

    override func layout() {
        super.layout()
        if landing != nil, covers.first.map({ $0.layer.superlayer?.bounds.size != bounds.size }) == true { end() }
        let p = WelcomePlace(bounds.size)
        quietly {
            dusk.frame = bounds
            speaker.place(center: CGPoint(x: p.speaker.midX, y: p.speaker.midY), height: p.speaker.height)
            if landing == nil { for c in covers { c.layer.position = CGPoint(x: c.spot.x * bounds.width, y: c.spot.y * bounds.height) } }
        }
    }

    private func thump(_ k: Double) {
        guard !model.calm, part != Music.Welcome.none else { return }
        if case .away = part { return }
        speaker.thump(k)
    }

    // MARK: From page to page

    private func follow() {
        let now = withObservationTracking { keys.looking ? .finding : model.welcome } onChange: { [weak self] in DispatchQueue.main.async { self?.follow() } }
        // Once there's a library, it waits for Home.
        guard let now, now != part else { return }
        let first = part == nil
        part = now
        work?.cancel()
        work = nil
        clear()
        keys.at = nil
        let on, dark: Bool
        switch now {
        case .none, .away: (on, dark) = (false, true)
        case .choosing: (on, dark) = (true, true)
        default: (on, dark) = (true, false)
        }
        let time = first ? 0.01 : 0.4 * slow
        speaker.turn(on: on, time: time)
        dusk.glide("opacity", to: dark ? 0 : 1, first ? 0.01 : 0.4)
        speaker.layer.glide("opacity", to: now == .choosing ? 0 : 1, first ? 0.01 : 0.3)
        if !model.calm { speaker.layer.glide("transform.scale", to: now == .choosing ? 0.8 : 1, 0.5, (0.3, 0, 0.1, 1)) }
        speaker.beat(!model.calm && [.hello, .waiting, .finding].contains(now))
        if first, !model.calm { speaker.layer.glide("transform.scale", to: 1, 0.6, from: 0.86, (0.2, 1.1, 0.3, 1)) }
        if case .getting(let m) = now { work = Task { await pour(m) } }
    }

    private func clear() {
        for c in covers {
            c.layer.fade(from: 1, to: 0, 0.2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2 * slow) { c.layer.removeFromSuperlayer() }
        }
        covers = []
    }

    // MARK: Covers out

    private static let most = 12
    private var albums: Int { model.listing.albums(model.heading) }
    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s * slow)) }

    /// One cover for each thump, while the library is fetched.
    private func pour(_ m: Shelfmark) async {
        (skipped, last) = (false, .now)
        let grow = Task { await model.piles.grow(m, albums: albums) }
        defer { grow.cancel() }
        guard !model.calm else { while !Task.isCancelled { await wait(1) }; return }
        await wait(0.42)
        while !Task.isCancelled, covers.count < Self.most {
            guard let c = model.piles.cards[m]?.last(where: { c in !covers.contains { $0.id == c.id } }) else { await wait(0.03); continue }
            throwOut(c)
            await wait(covers.count < 3 ? 0.26 : 0.15)
        }
        await wait(0.3)
        // A large library takes longer than its covers do.
        if !Task.isCancelled { speaker.beat(true) }
        while !Task.isCancelled { await wait(1) }
    }

    private func throwOut(_ c: Piles.Card) {
        let n = covers.count, spot = Speaker.spots(wide: bounds.width > bounds.height)[n], lean = Piles.angle(n) * .pi / 180
        let side = min(150, max(96, bounds.height * 0.155)), l = CALayer(), i = CALayer(), mouth = speaker.layer.convert(speaker.mouth, to: above.layer!)
        l.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        i.frame = l.bounds
        i.contents = c.image
        i.contentsGravity = .resizeAspectFill
        i.minificationFilter = .trilinear
        i.masksToBounds = true
        i.cornerRadius = coverCorner
        l.shadowOpacity = 0.5
        l.shadowRadius = 14
        l.shadowOffset = CGSize(width: 0, height: 8)
        l.shadowPath = CGPath(roundedRect: l.bounds, cornerWidth: coverCorner, cornerHeight: coverCorner, transform: nil)
        l.addSublayer(i)
        quietly {
            above.layer!.addSublayer(l)
            let curve: (Float, Float, Float, Float) = (0.22, 1.15, 0.36, 1)
            l.glide("position", to: CGPoint(x: spot.x * bounds.width, y: spot.y * bounds.height), 0.62, from: mouth, curve)
            l.glide("transform.rotation.z", to: lean, 0.62, from: -lean * 3, curve)
            l.glide("transform.scale", to: 1, 0.62, from: 0.1, curve)
            l.fade(from: 0, to: 1, 0.1)
        }
        speaker.thump(0.8)
        covers.append(Cover(id: c.id, layer: l, image: i, spot: spot, lean: lean))
        last = .now
    }

    /// The library is ready. Its covers get a moment to come out, unless you've clicked.
    func poured() async {
        guard !model.calm else { return }
        let start = ContinuousClock.now, all = min(Self.most, albums)
        while !skipped, landing == nil, covers.count < all, start.duration(to: .now) < .seconds(4 * slow), covers.isEmpty || last.duration(to: .now) < .seconds(0.9 * slow) { await wait(0.03) }
        if !skipped { await wait(0.42) }
    }

    // MARK: Onto Home

    /// Home is behind this now, empty until its covers get there.
    func land(on home: HomePage) {
        work?.cancel()
        landing = home
        speaker.beat(false)
        guard !model.calm else {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; animator().alphaValue = 0 }) { MainActor.assumeIsolated { self.end() } }
            return
        }
        home.arriving = true
        let seats = home.dealt.enumerated().flatMap { n, s in s.seats(in: home, row: n) }.sorted { $0.order < $1.order }
        let base = CACurrentMediaTime() + 0.12 * slow, mouth = speaker.layer.convert(speaker.mouth, to: above.layer!)
        quietly {
            layer!.backgroundColor = nil
            speaker.thump(2)
            dusk.glide("opacity", to: 0, 0.45, after: 0.1)
            speaker.layer.glide("transform.scale", to: 1.25, 0.45, after: 0.08, (0.3, 0, 0.2, 1))
            speaker.layer.glide("opacity", to: 0, 0.28, after: 0.1)
            page.layer!.fade(from: 1, to: 0, 0.14)
            for (n, s) in seats.enumerated() { seat(s, n, base, mouth) }
            for c in covers where !seats.contains(where: { $0.album.id == c.id }) { c.layer.fade(from: 1, to: 0, 0.24, after: 0.1) }
        }
        after(0.12 + 0.68) { home.arriving = false }
        after(0.12 + 0.35) { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
        after(0.12 + 0.034 * Double(max(0, seats.count - 1)) + 0.68) { [weak self] in self?.end() }
    }

    private func after(_ t: Double, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t * slow) { [weak self] in if self?.landing != nil { f() } }
    }

    private var boxes: [CoverBox] = []
    private func seat(_ s: Flight.Seat, _ n: Int, _ base: CFTimeInterval, _ mouth: CGPoint) {
        let go = 0.034 * Double(n), known = covers.first { $0.id == s.album.id }, l: CALayer, i: CALayer
        if let known { (l, i) = (known.layer, known.image) } else {
            let b = CoverBox()
            b.frame = CGRect(origin: .zero, size: s.rect.size)
            b.show(s.album, model)
            b.layer.cornerRadius = coverCorner
            boxes.append(b)
            (l, i) = (CALayer(), b.layer)
            l.bounds = b.layer.bounds
            l.addSublayer(i)
            above.layer!.addSublayer(l)
        }
        let k = s.rect.width / l.bounds.width, from = l.presentation() ?? l
        func move(_ l: CALayer, _ key: String, _ from: Any?, _ to: Any, _ time: Double, at: Double = 0) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from
            a.toValue = to
            a.beginTime = base + (go + at) * slow
            a.duration = time * slow
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.05, 0.1, 1)
            a.fillMode = .both
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            l.add(a, forKey: key)
            l.setValue(to, forKeyPath: key)
        }
        move(l, "position", known == nil ? mouth : from.position, CGPoint(x: s.rect.midX, y: s.rect.midY), 0.64)
        move(l, "transform.scale", known == nil ? 0.1 : from.value(forKeyPath: "transform.scale"), k, 0.64)
        move(l, "transform.rotation.z", known == nil ? 0.3 : from.value(forKeyPath: "transform.rotation.z"), 0, 0.64)
        if known == nil { move(l, "opacity", 0, 1, 0.12) }
        move(l, "shadowOpacity", l.shadowOpacity, 0, 0.3, at: 0.3)
        // Its corners have to come out as Home's do, whatever size it was.
        if s.hero { i.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner] }
        move(i, "cornerRadius", i.cornerRadius, (s.hero ? 16 : coverCorner) / k, 0.5)
        s.wait(base, go)
    }

    private func end() {
        guard let home = landing else { return }
        landing = nil
        quietly {
            home.dealt.forEach { $0.land() }
            home.arriving = false
        }
        removeFromSuperview()
        model.welcomed(self)
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func finished() async {
        guard landing != nil else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    // MARK: Keys

    func key(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.isDisjoint(with: [.command, .control, .option]), let part else { return false }
        guard landing == nil else { return true }
        let enter = [36, 76].contains(e.keyCode) && !e.isARepeat, out = e.keyCode == 53
        switch part {
        case .hello: if enter { thump(1.6); model.signIn() }
        case .waiting: if enter { model.signIn() } else if out { model.stopSigningIn() }
        case .none, .away: if enter { keys.lookAgain(model) }
        case .getting: if out, model.listing.several { model.chooseAgain() } else if enter || e.keyCode == 49 { skipped = true }
        case .finding: break
        case .choosing:
            switch e.keyCode {
            case 125, 126: keys.move(e.keyCode == 125 ? 1 : -1, model, down: true)
            case 48: keys.move(e.modifierFlags.contains(.shift) ? -1 : 1, model)
            default: if enter || e.keyCode == 49, !e.isARepeat { keys.press(model) }
            }
        }
        return [36, 76, 53, 125, 126, 48, 49].contains(e.keyCode)
    }

    /// For the checks.
    var out: Int { covers.count }
    var isLanding: Bool { landing != nil }
}

extension Keys {
    /// The answer can come at once, so the speaker lights up first, or it looks as if nothing was pressed.
    func lookAgain(_ model: Model) {
        guard !looking else { return }
        looking = true
        Task {
            try? await Task.sleep(for: .seconds(0.7 * slow))
            looking = false
            await model.look()
        }
    }
}

extension Listing {
    func albums(_ m: Shelfmark?) -> Int { find(m)?.albums ?? 0 }
    func find(_ m: Shelfmark?) -> Library? { servers.first { $0.id == m?.server }?.libraries.first { $0.section == m?.section } }
    /// Whether there's a choice to make.
    var several: Bool { servers.count > 1 || servers.flatMap(\.libraries).count > 1 }
}

struct WelcomePlace {
    let speaker: CGRect, words: CGFloat

    init(_ s: CGSize) {
        let h = min(s.height * 0.58, s.height - 262, 600), top = max(28, (s.height - h - 174) / 2)
        speaker = CGRect(x: (s.width - h * Speaker.shape) / 2, y: top, width: h * Speaker.shape, height: h)
        words = speaker.maxY + 14
    }
}

private struct WelcomePage: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys
    let speak: (Double) -> Void, skip: () -> Void
    /// The last page before Home stays as it was while it fades.
    @State private var kept: Music.Welcome?

    var body: some View {
        let part = keys.looking ? .finding : model.welcome ?? kept
        GeometryReader { g in
            let place = WelcomePlace(g.size)
            ZStack(alignment: .top) {
                Color.clear
                if part != .choosing {
                    Color.clear.frame(width: place.speaker.width, height: place.speaker.height).contentShape(.rect).onTapGesture { speak(1.5) }
                        .offset(y: place.speaker.minY).accessibilityHidden(true)
                }
                Group {
                    switch part {
                    case .hello: Hello(speak: speak)
                    case .waiting: Said("tinytunes", "Finish in your browser, then come back.", name: true) {
                        Button("Open Plex again") { model.signIn() }.buttonStyle(Large())
                        Button("Cancel") { model.stopSigningIn() }.buttonStyle(Large(quiet: true))
                    }
                    case .finding: Said("tinytunes", "Finding your libraries", name: true) {}
                    case .getting(let m): Getting(mark: m).frame(maxWidth: .infinity)
                    case .some(.none): Lacking(title: "No music libraries", why: "Your Plex account can't open any. Add music to your server, or ask someone to share theirs with you.", again: "Check again")
                    case .away(let s): Lacking(title: "Can't reach \(s ?? "Plex")", why: s == nil ? "Check your internet connection." : model.listing.servers.isEmpty ? "Ask whoever shares it to check that it's on." : "Make sure it's turned on and connected to the internet.", again: "Try again")
                    case .choosing, nil: EmptyView()
                    }
                }
                .padding(.horizontal, 32).offset(y: place.words)
                // The last words are gone before new ones can be read through them. The name stays put.
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22 * slow).delay([.waiting, .finding].contains(part) ? 0 : 0.1 * slow)), removal: .opacity.animation(.easeOut(duration: 0.12 * slow))))
                if part == .choosing { Choose().transition(.opacity) }
                if case .getting = part { Color.clear.contentShape(.rect).onTapGesture(perform: skip).accessibilityHidden(true).allowsHitTesting(!model.listing.several) }
            }
        }
        .foregroundStyle(.white).preferredColorScheme(.dark).focusEffectDisabled().ignoresSafeArea()
        .animation(.easeOut(duration: 0.24 * slow), value: part)
        .onChange(of: model.welcome, initial: true) { _, w in if let w { kept = w } }
    }
}

private struct Hello: View {
    @Environment(Model.self) private var model
    let speak: (Double) -> Void
    @State private var here = false

    var body: some View {
        VStack(spacing: 0) {
            Text("tinytunes").font(.system(size: 44, weight: .bold, design: .rounded)).tracking(-0.6).modifier(Rise(on: here, after: 0.25))
            if let t = model.trouble { Text(t).font(.system(size: 17, design: .rounded)).foregroundStyle(.white.opacity(0.8)).padding(.top, 6) }
            Button("Sign in with Plex") { speak(1.6); model.signIn() }.buttonStyle(Large()).padding(.top, 24).modifier(Rise(on: here, after: 0.35))
        }
        .onAppear { here = true }
    }
}

private struct Rise: ViewModifier {
    @Environment(Model.self) private var model
    let on: Bool, after: Double
    func body(content: Content) -> some View {
        content.opacity(on ? 1 : 0).offset(y: on || model.calm ? 0 : 10).animation(.timingCurve(0.2, 0.9, 0.3, 1, duration: 0.5 * slow).delay(after * slow), value: on)
    }
}

/// A line or two under the speaker, and its buttons.
private struct Said<B: View>: View {
    let title: String, why: String, name: Bool
    @ViewBuilder let buttons: B
    init(_ title: String, _ why: String, name: Bool = false, @ViewBuilder buttons: () -> B) { (self.title, self.why, self.name, self.buttons) = (title, why, name, buttons()) }

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: name ? 44 : 28, weight: .bold, design: .rounded)).tracking(name ? -0.6 : -0.2).lineLimit(1).minimumScaleFactor(0.6)
            Text(why).font(.system(size: 17, design: .rounded)).foregroundStyle(name ? .white.opacity(0.8) : Color(white: 0.67)).multilineTextAlignment(.center)
                .frame(maxWidth: 400).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            HStack(spacing: 10) { buttons }.padding(.top, 24)
        }
    }
}

private struct Lacking: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys
    let title: String, why: String, again: String

    var body: some View {
        VStack(spacing: 16) {
            Said(title, why) {
                Button(again) { keys.lookAgain(model) }.buttonStyle(Large())
                Button("Sign out") { model.signOut() }.buttonStyle(Large(quiet: true))
            }
            if !model.listing.who.isEmpty { Text("Signed in as \(model.listing.who)").font(.system(size: 15, design: .rounded)).foregroundStyle(Color(white: 0.56)) }
        }
    }
}

private struct Getting: View {
    @Environment(Model.self) private var model
    let mark: Shelfmark
    @State private var slowly = false
    /// Nothing is being fetched any more, but it's still fading out.
    @State private var most = 0

    var body: some View {
        let l = model.listing.find(mark), all = l?.albums ?? 0, n = min(all, max(most, Int(Double(all) * model.piles.arrived)))
        VStack(spacing: 0) {
            Text(l?.title ?? " ").font(.system(size: 28, weight: .bold, design: .rounded)).tracking(-0.2).lineLimit(1)
            Text(n == 0 ? "Getting \(all.formatted()) \(all == 1 ? "album" : "albums")" : "Getting \(n.formatted()) of \(all.formatted()) \(all == 1 ? "album" : "albums")")
                .font(.system(size: 17, design: .rounded)).monospacedDigit().foregroundStyle(.white.opacity(0.8)).padding(.top, 4)
            if slowly, model.listing.several { Button("Choose another") { model.chooseAgain() }.buttonStyle(Large(quiet: true)).padding(.top, 22).transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.3), value: slowly)
        .onChange(of: n) { _, n in most = max(most, n) }
        .task { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { slowly = true } }
    }
}

/// Every library, the way Settings lists them.
private struct Choose: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys
    @State private var here = false

    var body: some View {
        let l = model.listing
        ScrollViewReader { reader in ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Choose a library").font(.system(size: 36, weight: .bold, design: .rounded)).tracking(-0.4)
                Text(model.refusal ?? "You can change it later in Settings.").font(.system(size: 17, design: .rounded)).foregroundStyle(Color(white: 0.67)).padding(.top, 4).padding(.bottom, 14)
                ForEach(Array(l.servers.enumerated()), id: \.element.id) { i, s in
                    VStack(alignment: .leading, spacing: 0) { ServerGroup(server: s) }.modifier(Rise(on: here, after: 0.08 + Double(min(i, 8)) * 0.05))
                }
            }
            .frame(width: 480, alignment: .leading).padding(.top, 72).padding(.bottom, 44).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0.03), .init(color: .black, location: 0.08)], startPoint: .top, endPoint: .bottom) }
        .onChange(of: keys.at) { _, at in if case .library(let m) = at { withAnimation(model.calm ? nil : .snappy(duration: 0.2)) { reader.scrollTo(m) } } }
        }
        .onAppear { here = true }
        .task { await model.piles.show(l.servers.filter(\.reached).flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }, ask: true) }
    }
}

private struct Large: PrimitiveButtonStyle {
    var quiet = false
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.trigger() } label: {
            configuration.label.font(.system(size: 17, weight: .semibold, design: .rounded)).fixedSize().foregroundStyle(quiet ? .white : .black)
                .padding(.horizontal, 24).frame(height: 44).background(.white.opacity(quiet ? 0.14 : 1), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Dip(quiet ? .white : .black))
    }
}
