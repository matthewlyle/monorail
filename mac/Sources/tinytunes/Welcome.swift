import AppKit
import SwiftUI

/// The first time: the app's name on black, then the first library's albums on a wall that comes round and becomes Home.
/// It lies over the pages, and stays until its covers have landed.
final class WelcomeView: NSView {
    private let model: Model
    private let below = Still(), page: NSHostingView<AnyView>
    let keys = Keys()
    private(set) var part: Music.Welcome?
    private var work: Task<Void, Never>?
    private var wall: Wall?, seats: [Flight.Seat] = []
    private var skipped = false, filled = false
    private var landing: HomePage?, landed = CGSize.zero
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private final class Still: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }

    init(model: Model) {
        self.model = model
        page = NSHostingView(rootView: AnyView(EmptyView()))
        super.init(frame: .zero)
        (keys.choosing, keys.only) = (true, true)
        wantsLayer = true
        layer!.backgroundColor = .black
        for v in [below, page] {
            v.wantsLayer = true
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
        below.layer!.masksToBounds = true
        page.sizingOptions = []
        page.safeAreaRegions = []
        page.rootView = AnyView(WelcomePage(skip: { [weak self] in self?.skipped = true }).environment(model).environment(keys))
        follow()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { landing == nil ? super.hitTest(p) : nil }

    override func layout() {
        super.layout()
        if landing != nil { if landed != bounds.size { end() } } else if let w = wall, w.layer.bounds.size != bounds.size, case .getting(let m) = part {
            clear()
            work?.cancel()
            work = Task { await pour(m) }
        }
    }

    private func follow() {
        let now = withObservationTracking { keys.looking ? .finding : model.welcome } onChange: { [weak self] in DispatchQueue.main.async { self?.follow() } }
        guard let now, now != part else { return }
        part = now
        work?.cancel()
        work = nil
        clear()
        keys.at = nil
        if case .getting(let m) = now { work = Task { await pour(m) } }
    }

    private func clear() {
        guard let w = wall else { return }
        wall = nil
        w.layer.fade(from: 1, to: 0, 0.25)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * slow) { w.layer.removeFromSuperlayer() }
    }

    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s * slow)) }

    private func pour(_ m: Shelfmark) async {
        (skipped, filled) = (false, false)
        let count = Task { await model.piles.count(m) }
        defer { count.cancel() }
        guard !model.calm else { while !Task.isCancelled { await wait(1) }; return }
        // The name is gone before anything else comes.
        let start = ContinuousClock.now, l = await model.piles.first(m)
        let left = Duration.seconds(0.4 * slow) - start.duration(to: .now)
        if left > .zero { try? await Task.sleep(for: left) }
        guard !Task.isCancelled, bounds.width > 0 else { return }
        let place = HomePage.places(bounds.size), seats = l.filter { $0.place != nil }.map { ($0.id, place($0.place!)) }.filter { bounds.intersects($0.1) }
        let w = Wall(bounds.size, side: place(1).width, step: place(3).minX - place(1).minX, line: place(2).origin, seats: seats, rest: l.map(\.id))
        wall = w
        quietly { below.layer!.addSublayer(w.layer) }
        w.start()
        await model.piles.fill(w, m, l)
        filled = true
        while !Task.isCancelled { await wait(1) }
    }

    /// The library is ready. Its covers get a moment to come up, unless you've clicked.
    func poured() async {
        guard !model.calm else { return }
        let start = ContinuousClock.now
        while !skipped, landing == nil, !filled, start.duration(to: .now) < .seconds(4 * slow) { await wait(0.03) }
        while !skipped, landing == nil, let w = wall, w.covers > 0, CACurrentMediaTime() - w.latest < 1 * slow { await wait(0.03) }
    }

    func land(on home: HomePage) {
        work?.cancel()
        landing = home
        landed = bounds.size
        guard !model.calm, let w = wall, w.covers > 0 else { return fade(0.25) }
        seats = home.dealt.enumerated().flatMap { n, s in s.seats(in: home, row: n) }.sorted { $0.order < $1.order }
        let card = seats.first(where: \.hero).map { s in home.dealt[0].convert(home.dealt[0].rect(0), to: home).union(s.rect) }, base = CACurrentMediaTime()
        layer!.backgroundColor = nil
        page.layer!.fade(from: 1, to: 0, 0.2)
        let met = w.land(seats.map { .init(id: $0.album.id, rect: $0.rect, corner: $0.hero ? 16 : coverCorner) }, card: card)
        quietly { for (i, s) in seats.enumerated() where met.contains(i) { s.wait(base, 0) } }
        after(Wall.turn * 0.55) { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
        after(Wall.turn + 0.03) { [weak self] in
            home.dealt.forEach { $0.land() }
            self?.fade(0.12)
        }
    }

    private func fade(_ time: Double) {
        NSAnimationContext.runAnimationGroup({ $0.duration = time * slow; animator().alphaValue = 0 }) { MainActor.assumeIsolated { self.end() } }
    }

    private func after(_ t: Double, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t * slow) { [weak self] in if self?.landing != nil { f() } }
    }

    private func end() {
        guard let home = landing else { return }
        landing = nil
        quietly { home.dealt.forEach { $0.land() } }
        removeFromSuperview()
        model.welcomed(self)
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func finished() async {
        guard landing != nil else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func key(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.isDisjoint(with: [.command, .control, .option]), let part else { return false }
        guard landing == nil else { return true }
        let enter = [36, 76].contains(e.keyCode) && !e.isARepeat, out = e.keyCode == 53
        switch part {
        case .hello: if enter { model.signIn() }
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

    var out: Int { wall?.covers ?? 0 }
    var isLanding: Bool { landing != nil }
}

extension Keys {
    /// The answer can come at once, so it says it's looking first, or it seems as if nothing was pressed.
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
    var several: Bool { servers.count > 1 || servers.flatMap(\.libraries).count > 1 }
}

private struct WelcomePage: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys
    let skip: () -> Void
    /// The last page before Home stays as it was while it fades.
    @State private var kept: Music.Welcome?
    @State private var light = CGSize.zero

    var body: some View {
        let part = keys.looking ? .finding : model.welcome ?? kept, named = part == .hello || part == .waiting || part == .finding
        GeometryReader { g in
            ZStack {
                Color.clear.contentShape(.rect).onContinuousHover { h in
                    if case .active(let p) = h { light = CGSize(width: tanh((p.x / g.size.width - 0.5) / 0.55), height: tanh((p.y / g.size.height - 0.42) / 0.55)) } else { light = .zero }
                }
                if named { Grooves(light: light, phone: false, calm: model.calm).transition(.modifier(active: Hazy(by: model.calm ? 0 : 7), identity: Hazy(by: 0)).combined(with: .opacity).animation(.easeInOut(duration: 0.45 * slow))) }
                Group {
                    switch part {
                    case .hello: if let t = model.trouble { Line(t).offset(y: 66) }
                    case .waiting: Line(Say.finishInBrowser).offset(y: 66)
                    case .finding: Line(Say.findingLibraries).offset(y: 66)
                    case .some(.none): Lacking(title: Say.noLibraries, why: Say.noLibrariesWhy)
                    case .away(let s): Lacking(title: Say.cantReach(s ?? Say.plex), why: s == nil ? Say.checkInternet : model.listing.servers.isEmpty ? Say.checkSharedServer : Say.checkServer)
                    case .getting, .choosing, nil: EmptyView()
                    }
                }
                .padding(.horizontal, 32).transition(Self.words)
                Group {
                    switch part {
                    case .hello: Button(Say.signIn) { model.signIn() }.buttonStyle(Large()).modifier(FromBelow())
                    case .waiting: HStack(spacing: 10) {
                        Button(Say.openPlexAgain) { model.signIn() }.buttonStyle(Large())
                        Button(Say.cancel) { model.stopSigningIn() }.buttonStyle(Large(quiet: true))
                    }
                    case .some(.none), .away: HStack(spacing: 10) {
                        Button(part == Music.Welcome.none ? Say.checkAgain : Say.tryAgain) { keys.lookAgain(model) }.buttonStyle(Large())
                        Button(Say.signOut) { model.signOut() }.buttonStyle(Large(quiet: true))
                    }
                    case .getting, .finding, .choosing, nil: EmptyView()
                    }
                }
                .padding(.bottom, 72).frame(maxHeight: .infinity, alignment: .bottom).transition(Self.words)
                if part == .choosing { Choose().transition(.opacity) }
                if case .getting(let m) = part {
                    Color.clear.contentShape(.rect).onTapGesture(perform: skip).accessibilityHidden(true)
                    Getting(mark: m).transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .foregroundStyle(.white).preferredColorScheme(.dark).focusEffectDisabled().ignoresSafeArea()
        .animation(.easeOut(duration: 0.24 * slow), value: part)
        .onChange(of: model.welcome, initial: true) { _, w in if let w { kept = w } }
    }

    // The last words are gone before new ones can be read through them.
    private static let words = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.24 * slow).delay(0.12 * slow)), removal: .opacity.animation(.easeOut(duration: 0.12 * slow)))
}

private struct Hazy: ViewModifier {
    let by: CGFloat
    func body(content: Content) -> some View { content.blur(radius: by) }
}

/// Once the name is there, the button comes up from under the window.
private struct FromBelow: ViewModifier {
    @Environment(Model.self) private var model
    @State private var here = false
    func body(content: Content) -> some View {
        content.offset(y: here || model.calm ? 0 : 130).opacity(here || !model.calm ? 1 : 0)
            .animation((model.calm ? Animation.easeOut(duration: 0.3 * slow) : .spring(duration: 0.9 * slow, bounce: 0.15)).delay(1.2 * slow), value: here)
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

private struct Line: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View {
        Text(words).font(.system(size: 17, design: .rounded)).foregroundStyle(Color(white: 0.67)).multilineTextAlignment(.center).frame(maxWidth: 400).fixedSize(horizontal: false, vertical: true)
    }
}

private struct Lacking: View {
    @Environment(Model.self) private var model
    let title: String, why: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 36, weight: .semibold, design: .rounded)).tracking(-0.6).lineLimit(1).minimumScaleFactor(0.6)
            Line(why)
            if !model.listing.who.isEmpty { Text(Say.signedInAs(model.listing.who)).font(.system(size: 15, design: .rounded)).foregroundStyle(Color(white: 0.56)).padding(.top, 8) }
        }
        .offset(y: -10)
    }
}

/// Nothing is written over the wall unless it takes a while.
private struct Getting: View {
    @Environment(Model.self) private var model
    let mark: Shelfmark
    @State private var long = false
    @State private var longer = false
    @State private var most = 0

    var body: some View {
        let l = model.listing.find(mark), all = l?.albums ?? 0, n = min(all, max(most, Int(Double(all) * model.piles.arrived))), several = model.listing.several
        VStack(spacing: 18) {
            Text(n == 0 ? Say.getting(Say.albums(all)) : Say.gettingOf(n.formatted(), Say.albums(all))).font(.system(size: 17, weight: .medium, design: .rounded)).monospacedDigit()
            if several { Button(Say.chooseAnother) { model.chooseAgain() }.buttonStyle(Large(quiet: true)).opacity(longer ? 1 : 0).allowsHitTesting(longer).accessibilityHidden(!longer) }
        }
        .padding(.bottom, several ? 72 : 84).padding(.top, 110).frame(maxWidth: .infinity)
        .background { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .center).allowsHitTesting(false) }
        .opacity(long || model.calm ? 1 : 0)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .animation(.easeOut(duration: 0.4 * slow), value: long).animation(.easeOut(duration: 0.3 * slow), value: longer)
        .onChange(of: n) { _, n in most = max(most, n) }
        .task {
            try? await Task.sleep(for: .seconds(3 * slow))
            guard !Task.isCancelled else { return }
            long = true
            try? await Task.sleep(for: .seconds(2 * slow))
            if !Task.isCancelled { longer = true }
        }
    }
}

private struct Choose: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys
    @State private var here = false

    var body: some View {
        let l = model.listing
        ScrollViewReader { reader in ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Say.chooseLibrary).font(.system(size: 36, weight: .bold, design: .rounded)).tracking(-0.4)
                Text(model.refusal ?? Say.chooseLater).font(.system(size: 17, design: .rounded)).foregroundStyle(Color(white: 0.67)).padding(.top, 4).padding(.bottom, 14)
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
                .padding(.horizontal, 28).frame(height: 48).background(.white.opacity(quiet ? 0.14 : 1), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Dip(quiet ? .white : .black))
    }
}
