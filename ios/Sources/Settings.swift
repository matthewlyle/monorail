import SwiftUI

/// Settings, and the list of libraries one page in. A sheet as tall as the page you're on.
final class SettingsSheet: UIViewController, UIGestureRecognizerDelegate {
    enum Part { case first, library }
    @Observable final class State {
        var part = Part.first
        /// The space under a page that the sheet's bottom edge needs.
        var low: CGFloat = 0
        /// Goes up when the list is about to come in, so it can find the library in use.
        var opened = 0
    }

    private let state = State()
    private var pages: [Part: UIViewController] = [:], tall: [Part: CGFloat] = [:], most = CGFloat.infinity
    private var part: Part { state.part }

    init() {
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
        guard let s = sheetPresentationController else { return }
        s.detents = [.custom(identifier: .init("fit")) { [weak self] c in
            guard let self else { return 420 }
            most = c.maximumDetentValue
            return min(tall[part] ?? 420, most)
        }]
        s.prefersGrabberVisible = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.08, alpha: 1)
        add(.first, SettingsPage(state: state, grew: { [weak self] in self?.fit($0, .first) }, close: { [weak self] in self?.dismiss(animated: true) }, open: { [weak self] in self?.enter() }))
        add(.library, LibraryPage(state: state, grew: { [weak self] in self?.fit($0, .library) }, back: { [weak self] in self?.go(.first) }))
        let g = UIPanGestureRecognizer(target: self, action: #selector(pulled))
        g.delegate = self
        view.addGestureRecognizer(g)
    }

    private func add(_ p: Part, _ page: some View) {
        let c = UIHostingController(rootView: page)
        c.safeAreaRegions = []
        c.view.backgroundColor = .clear
        addChild(c)
        view.addSubview(c.view)
        c.didMove(toParent: self)
        pages[p] = c
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let low = view.safeAreaInsets.bottom
        if state.low != low { state.low = low }
        // Each page keeps its own height, so nothing in it moves while the sheet grows or shrinks around it.
        UIView.performWithoutAnimation {
            for (p, c) in pages {
                let s = CGSize(width: view.bounds.width, height: min(tall[p] ?? 420, most) + low)
                if c.view.bounds.size != s {
                    c.view.bounds.size = s
                    c.view.layoutIfNeeded()
                }
                c.view.center = CGPoint(x: s.width / 2, y: s.height / 2)
            }
        }
        if pulling == nil { place(part == .library ? 1 : 0) }
    }

    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); model.piles.clear() }

    private func fit(_ h: CGFloat, _ p: Part) {
        guard abs(h - (tall[p] ?? 420)) > 0.5 else { return }
        tall[p] = h
        view.setNeedsLayout()
        if p == part { resize() }
    }

    private func resize(_ also: @escaping () -> Void = {}) {
        guard let s = sheetPresentationController else { return }
        if view.window == nil || model.calm { s.invalidateDetents(); also() } else { s.animateChanges { s.invalidateDetents(); also() } }
    }

    // MARK: Going between them

    /// It grows out of the button that opens it. On the list, a swipe to the right goes back a page and doesn't close it.
    func grow(from v: UIView) {
        let o = Transition.ZoomOptions()
        o.interactiveDismissShouldBegin = { [weak self] c in self?.part != .library || c.velocity.dy > abs(c.velocity.dx) }
        preferredTransition = .zoom(options: o) { [weak v] _ in v }
    }

    /// 0 is the first page, 1 is the list.
    private func place(_ t: CGFloat) {
        let w = view.bounds.width
        for (p, c) in pages {
            let x = p == .first ? -0.3 * w * t : w * (1 - t)
            c.view.transform = model.calm ? .identity : CGAffineTransform(translationX: x, y: 0)
            c.view.alpha = p == .first ? 1 - t : t
            c.view.isUserInteractionEnabled = p == part
            c.view.accessibilityElementsHidden = p != part
        }
    }

    private func enter() {
        state.opened += 1
        DispatchQueue.main.async { self.go(.library) }
    }

    private func go(_ p: Part) {
        pulling = nil
        state.part = p
        let t: CGFloat = p == .library ? 1 : 0
        resize { if !model.calm { self.place(t) } }
        if model.calm { UIView.animate(withDuration: 0.2) { self.place(t) } }
    }

    override func accessibilityPerformEscape() -> Bool {
        if part == .library { go(.first) } else { dismiss(animated: true) }
        return true
    }

    /// How far the list has been pulled back towards the right.
    private var pulling: CGFloat?
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard part == .library, let v = (g as? UIPanGestureRecognizer)?.velocity(in: view) else { return false }
        return v.x > abs(v.y)
    }
    @objc private func pulled(_ g: UIPanGestureRecognizer) {
        let w = max(1, view.bounds.width), x = max(0, g.translation(in: view).x)
        switch g.state {
        case .began,
             .changed where pulling != nil:
            pulling = min(1, x / w)
            place(1 - pulling!)
        case .ended where pulling != nil: go(x + g.velocity(in: view).x * 0.2 > w / 2 ? .first : .library)
        case .cancelled where pulling != nil: go(.library)
        default: break
        }
    }
}

/// A title with a round button, over whatever is on the page.
private struct SheetPage<Content: View>: View {
    let state: SettingsSheet.State, part: SettingsSheet.Part, grew: (CGFloat) -> Void, leave: () -> Void
    @ViewBuilder let content: Content
    @AccessibilityFocusState private var heard: Bool

    var body: some View {
        let list = part == .library
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if list { round("chevron.left", "Back") }
                Text(list ? "Library" : "Settings").font(.system(size: Type.points(22), weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($heard)
                Spacer(minLength: 0)
                if !list { round("xmark", "Close") }
            }
            .padding(.leading, list ? 20 : 34).padding(.trailing, 20).padding(.top, 22).padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, 20).padding(.bottom, 24)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { grew($0 + 26 + max(44, Type.tall(27, 22))) }
                    .padding(.bottom, state.low)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(.white)
        .task(id: state.part) {
            // The first time is the sheet opening, which VoiceOver follows by itself.
            guard state.opened > 0, state.part == part else { return }
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { heard = true }
        }
    }

    private func round(_ icon: String, _ name: String) -> some View {
        Button(action: leave) { Image(systemName: icon).font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).contentShape(.circle) }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(name)
    }
}

private struct SettingsPage: View {
    let state: SettingsSheet.State, grew: (CGFloat) -> Void, close: () -> Void, open: () -> Void
    @State private var asking = false
    @State private var clearing = false
    /// What downloads take up, in every library.
    @State private var used = 0

    var body: some View {
        SheetPage(state: state, part: .first, grew: grew, leave: close) {
            InUse(open: open).background(panel).clipShape(.rect(cornerRadius: 18)).padding(.top, 14)
            GroupName(name: "Downloads and data").padding(.top, 4)
            VStack(spacing: 0) {
                choice("Offline", "Only what you've downloaded", Bindable(model).staysOffline)
                line
                choice("Smaller songs on mobile data", nil, Bindable(model).savesData)
                line
                choice("Download on mobile data", nil, Bindable(model.downloads).roams)
                if used > 0 {
                    line
                    kept
                }
            }
            .background(panel).clipShape(.rect(cornerRadius: 18))
            TabPicker()
            account(model.listing.who).padding(.top, 18)
        }
        .animation(quick, value: asking)
        .animation(quick, value: clearing)
        .animation(quick, value: used > 0)
        .task(id: model.downloads.bytes) { used = await model.downloads.measure() }
    }

    private var quick: Animation? { model.calm ? nil : .snappy(duration: 0.25) }

    private var line: some View { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 14) }

    private func choice(_ t: String, _ why: String?, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(strong).fixedSize(horizontal: false, vertical: true)
                if let why { Text(why).font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .toggleStyle(Switch()).padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 58)
    }

    private var kept: some View {
        VStack(alignment: .leading, spacing: 14) {
            beside {
                VStack(alignment: .leading, spacing: 2) {
                    Text(clearing ? "Remove every download?" : "\(Int64(used).formatted(.byteCount(style: .file))) downloaded").font(strong).monospacedDigit()
                    if clearing { Text("This covers all your libraries. Nothing on your server changes.").font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !clearing { pill("Remove all", on: false) { clearing = true }.fixedSize() }
            }
            if clearing {
                HStack(spacing: 10) {
                    pill("Cancel", on: false) { clearing = false }
                    pill("Remove all", on: true) { model.downloads.clear(); used = 0; clearing = false }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, clearing || Type.isLarge ? 14 : 7).frame(minHeight: 58)
    }

    private func account(_ who: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            beside {
                VStack(alignment: .leading, spacing: 2) {
                    Text(asking ? "Sign out of Plex?" : who.isEmpty ? "Plex" : who).font(strong).lineLimit(Type.isLarge ? 3 : 1).truncationMode(.middle)
                    if asking { Text(used > 0 ? "The music stops and your downloads are removed. Nothing on your server changes." : "The music stops. Nothing on your server changes.").font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !asking { pill("Sign out", on: false) { asking = true }.fixedSize() }
            }
            if asking {
                HStack(spacing: 10) {
                    pill("Cancel", on: false) { asking = false }
                    pill("Sign out", on: true) { model.signOut() }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, asking || Type.isLarge ? 14 : 7).frame(minHeight: 58).background(panel, in: .rect(cornerRadius: 18))
    }

    /// With large text, a button goes under its words.
    private var beside: AnyLayout { Type.isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 10)) }

    private func pill(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: Type.points(16), weight: .semibold, design: .rounded)).foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 44).background(.white.opacity(on ? 1 : 0.14), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Press())
    }
}

private let muted = Color(white: 0.67), panel = Color(white: 0.15)
private var small: Font { .system(size: Type.points(15), design: .rounded) }
private var strong: Font { .system(size: Type.points(17), weight: .semibold, design: .rounded) }

private struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// White when it's on, like everything else that's chosen.
private struct Switch: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { Touch.step(); c.isOn.toggle() } label: {
            HStack(spacing: 14) {
                c.label.frame(maxWidth: .infinity, alignment: .leading)
                Capsule().fill(c.isOn ? .white : Color(white: 0.3)).frame(width: 52, height: 30)
                    .overlay(alignment: c.isOn ? .trailing : .leading) { Circle().fill(c.isOn ? .black : .white).frame(width: 24, height: 24).padding(3) }
                    .animation(model.calm ? nil : .spring(duration: 0.3, bounce: 0.15), value: c.isOn)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// The library in use, with its covers. It opens the list of all of them.
private struct InUse: View {
    let open: () -> Void

    var body: some View {
        let m = model.shelfmark, s = model.listing.servers.first { $0.id == m?.server }, l = s?.libraries.first { $0.section == m?.section }
        let count = Lists.count(l?.albums ?? model.lists.library.albums.count, "album")
        let next = model.listing.servers.first { $0.id == model.heading?.server }?.libraries.first { $0.section == model.heading?.section }
        let name = l?.title ?? model.libraryName, more = next.map { "Getting \($0.title)" } ?? [s?.name, count].compactMap(\.self).joined(separator: ", ")
        Button { Touch.step(); open() } label: {
            HStack(spacing: 14) {
                Pile(cards: m.flatMap { model.piles.cards[$0] } ?? [], on: false, side: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(strong).lineLimit(Type.isLarge ? 2 : 1)
                    Text(more).font(small).foregroundStyle(muted).monospacedDigit().lineLimit(Type.isLarge ? 3 : 1)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 68).contentShape(.rect)
        }
        .buttonStyle(Row(top: 18, bottom: 18))
        .accessibilityElement(children: .ignore).accessibilityLabel("Library, \(name), \(more)").accessibilityHint("Shows all your libraries.").accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }
}

/// White tiles are the tabs beside Home. When they're all taken, you switch one off first.
private struct TabPicker: View {
    @State private var full = 0
    @State private var lit = false
    @State private var dimming: Task<Void, Never>?

    var body: some View {
        GroupName(name: "Tabs (3 max)", lit: lit).padding(.top, 4)
        if Type.isLarge {
            VStack(spacing: 10) { tiles }
        } else {
            HStack(spacing: 6) { tiles }.padding(8).background(panel, in: .rect(cornerRadius: 22))
        }
    }

    private var tiles: some View {
        ForEach(model.filledTabs.dropFirst(), id: \.self) { t in
            let on = model.bar.contains(t), large = Type.isLarge
            Button { press(t, on) } label: {
                Group {
                    if large {
                        VStack(alignment: .leading, spacing: 0) {
                            Image(systemName: t.icon).font(.system(size: 22, weight: .medium)).frame(height: 28)
                            Spacer(minLength: 8)
                            Text(t.name).font(strong)
                        }
                        .padding(14).frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                    } else {
                        VStack(spacing: 5) {
                            Image(systemName: t.icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
                            Text(t.name).font(.system(size: Type.points(12, upTo: 15), weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 66)
                    }
                }
                .foregroundStyle(on ? .black : muted)
                .background(on ? .white : large ? panel : .clear, in: .rect(cornerRadius: large ? 18 : 15)).contentShape(.rect)
                .animation(model.calm ? nil : .easeOut(duration: 0.16), value: on)
            }
            .buttonStyle(Press()).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .keyframeAnimator(initialValue: 1.0, trigger: on ? full : 0) { v, k in v.scaleEffect(k) } keyframes: { _ in
                CubicKeyframe(model.calm ? 1 : 0.94, duration: 0.1)
                SpringKeyframe(1, duration: 0.4, spring: .bouncy)
                MoveKeyframe(1)
            }
        }
    }

    private func press(_ t: Tab, _ on: Bool) {
        guard !on, model.bar.count == Model.most else { Touch.step(); return model.choose(t) }
        Touch.no()
        full += 1
        announce("Three fit beside Home. Switch one off first.")
        withAnimation(.easeOut(duration: 0.12)) { lit = true }
        dimming?.cancel()
        dimming = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.6)) { lit = false } }
        }
    }
}

private struct GroupName: View {
    let name: String
    var note: String?
    var lit = false
    var body: some View {
        HStack {
            Text(name).fontWeight(.semibold).lineLimit(Type.isLarge ? 2 : 1).accessibilityAddTraits(.isHeader)
            Spacer()
            if let note { Text(note) }
        }
        .font(small).foregroundStyle(lit ? .white : muted).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
    }
}

/// Every server with music and its libraries.
private struct LibraryPage: View {
    let state: SettingsSheet.State, grew: (CGFloat) -> Void, back: () -> Void

    var body: some View {
        let l = model.listing, all = l.servers.flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }
        ScrollViewReader { reader in
            SheetPage(state: state, part: .library, grew: grew, leave: back) {
                if l.servers.isEmpty {
                    HStack(spacing: 10) {
                        if !model.listed { ProgressView() }
                        Text(model.listed ? "Can't reach Plex." : "Finding your libraries").font(small).foregroundStyle(muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 110)
                }
                ForEach(l.servers) { ServerGroup(server: $0) }
                if !l.servers.isEmpty {
                    Text(model.refusal ?? "Changing library stops the music and empties the queue.").font(small).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 10)
                }
            }
            .onChange(of: state.opened) { if let m = model.heading ?? model.shelfmark { reader.scrollTo(m, anchor: .center) } }
            .onChange(of: model.piles.growing) { _, m in if let m { withAnimation(model.calm ? nil : .snappy(duration: 0.4)) { reader.scrollTo(m) } } }
        }
        .task(id: [all.count, model.listed ? 1 : 0]) { await model.piles.show(all, ask: model.listed) }
        .task(id: model.heading) {
            guard let m = model.heading, let n = l.servers.first(where: { $0.id == m.server })?.libraries.first(where: { $0.section == m.section })?.albums else { return }
            await model.piles.grow(m, albums: n)
        }
    }
}

/// The first time, on a page of its own.
struct ChooseLibrary: View {
    @State private var here = false

    var body: some View {
        let l = model.listing, all = l.servers.flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Choose a library").font(.system(size: Type.points(32), weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader).modifier(Rise(here, 0))
                Text("You can change it later in Settings.").font(.system(size: Type.points(17), design: .rounded)).foregroundStyle(muted).padding(.top, 6).padding(.bottom, 8).modifier(Rise(here, 0))
                ForEach(Array(l.servers.enumerated()), id: \.element.id) { i, s in VStack(spacing: 0) { ServerGroup(server: s, first: true) }.modifier(Rise(here, i + 1)) }
                if let r = model.refusal { Text(r).font(strong).padding(.horizontal, 14).padding(.top, 18).modifier(Rise(here, l.servers.count + 1)) }
            }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 30).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden).foregroundStyle(.white)
        .onAppear { here = true; if let r = model.refusal { announce(r) } }
        .task { await model.piles.show(all, ask: true) }
    }

    /// Comes up from just below, a little after the one before.
    private struct Rise: ViewModifier {
        let here: Bool, i: Int
        init(_ here: Bool, _ i: Int) { (self.here, self.i) = (here, i) }
        func body(content: Content) -> some View {
            content.opacity(here ? 1 : 0).offset(y: here || model.calm ? 0 : 8)
                .animation(model.calm ? .easeOut(duration: 0.25) : .timingCurve(0.2, 0.9, 0.3, 1, duration: 0.45 * slow).delay((0.08 + 0.07 * Double(i)) * slow), value: here)
        }
    }
}

private struct ServerGroup: View {
    let server: Listing.Server
    /// The first time, the covers go somewhere else, and there's nothing in use yet.
    var first = false

    var body: some View {
        GroupName(name: server.name, note: !server.reached ? "Can't be reached" : server.owned ? nil : "Shared with you")
        if !first || !server.libraries.isEmpty { rows }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(server.libraries.enumerated()), id: \.element.section) { i, l in
                if i > 0 { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 14) }
                row(l, first: i == 0, last: i == server.libraries.count - 1)
            }
            if server.libraries.isEmpty {
                Text("It has to be on for its libraries to show.").font(small).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading).padding(.horizontal, 14)
            }
        }
        .background(panel, in: .rect(cornerRadius: 18))
        // Covers fall past the libraries above.
        .zIndex(model.piles.growing?.server == server.id ? 1 : 0)
    }

    private func row(_ l: Listing.Library, first: Bool, last: Bool) -> some View {
        let mark = Shelfmark(server: server.id, section: l.section), piles = model.piles, big = !first && piles.growing == mark, coming = model.heading == mark, gone = piles.flying.contains(mark)
        let on = model.heading == nil && model.shelfmark == mark && !gone, count = Lists.count(l.albums, "album")
        return Button { Touch.step(); model.change(to: mark) } label: {
            HStack(spacing: big ? 28 : 14) {
                Pile(cards: gone || on ? [] : first ? Array((piles.cards[mark] ?? []).suffix(Piles.resting)) : piles.cards[mark] ?? [], on: on, side: big ? 116 : 46, drops: first)
                    .background(Place(mark: mark))
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.title).font(strong).lineLimit(Type.isLarge || big ? 2 : 1).multilineTextAlignment(.leading)
                    if big { Arriving(albums: l.albums, count: count) } else { Text(count).font(small).foregroundStyle(muted).monospacedDigit() }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, big ? 30 : 14).padding(.trailing, 14).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: big ? 176 : 68).contentShape(.rect)
        }
        .buttonStyle(Row(top: first ? 18 : 0, bottom: last ? 18 : 0)).disabled(!server.reached).opacity(server.reached ? 1 : 0.45)
        .zIndex(big ? 1 : 0).id(mark)
        .animation(model.calm ? nil : .spring(duration: 0.45 * slow, bounce: 0.22), value: big)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(l.title), \(coming ? "getting " : "")\(count)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// How many albums have arrived. By itself, so counting doesn't draw the whole row again.
private struct Arriving: View {
    let albums: Int, count: String
    var body: some View {
        let n = Int(Double(albums) * model.piles.arrived)
        Text(model.heading == nil ? count : n == 0 ? "Getting \(count)" : n >= albums ? count : "\(n.formatted()) of \(count)").font(small).foregroundStyle(muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }
}

/// A library's covers, thrown on top of each other. The one in use has a tick instead: its covers are out on the page.
private struct Pile: View {
    let cards: [Piles.Card], on: Bool, side: CGFloat
    /// They fall into place one after the other.
    var drops = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.17).fill(.white.opacity(cards.isEmpty ? 0.07 : 0)).animation(.easeOut(duration: 0.15), value: cards.isEmpty)
            Image(systemName: "checkmark").font(.system(size: 17, weight: .bold)).scaleEffect(on ? 1 : 0.5).opacity(on ? 1 : 0)
                .animation(model.calm ? nil : .spring(duration: 0.3, bounce: 0.3), value: on)
            ForEach(Array(cards.enumerated()), id: \.element.id) { i, c in
                let down = cards.count - 1 - i
                Image(decorative: c.image, scale: 2).resizable().scaledToFill().frame(width: side, height: side).clipShape(.rect(cornerRadius: side * 0.045))
                    .shadow(color: .black.opacity(down < 4 ? 0.5 : 0), radius: 3, y: 1)
                    .rotationEffect(.degrees(Piles.angle(c.lean)))
                    .transition(drops && !model.calm ? .modifier(active: Falling(on: true, lean: c.lean, far: 26), identity: Falling(on: false, lean: c.lean)).animation(.spring(duration: 0.5 * slow, bounce: 0.35).delay(0.05 * Double(i) * slow)) : model.calm || side < 60 ? .opacity : .asymmetric(insertion: .modifier(active: Falling(on: true, lean: c.lean), identity: Falling(on: false, lean: c.lean)), removal: .identity))
            }
        }
        .frame(width: side, height: side)
        .animation(model.calm ? .easeOut(duration: 0.2) : .spring(duration: 0.4 * slow, bounce: 0.25), value: cards.map(\.id))
        // Each one that lands on the pile can be felt.
        .onChange(of: cards.count) { was, now in if side > 60, now > was { Touch.soft() } }
    }
}

private struct Falling: ViewModifier {
    let on: Bool, lean: Int
    var far = 120.0
    func body(content: Content) -> some View {
        content.scaleEffect(on ? 1.35 : 1).rotationEffect(.degrees(on ? Piles.angle(lean) * 2 : 0)).offset(x: on ? Piles.angle(lean + 3) * far / 40 : 0, y: on ? -far : 0).opacity(on ? 0 : 1)
    }
}

/// Knows where a pile is on screen, for its covers to leave from.
private struct Place: UIViewRepresentable {
    let mark: Shelfmark
    func makeUIView(context: Context) -> Deal.Spot { Deal.Spot() }
    func updateUIView(_ v: Deal.Spot, context: Context) { v.mark = mark }
}

private struct Row: ButtonStyle {
    let top: CGFloat, bottom: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(.white.opacity(configuration.isPressed ? 0.1 : 0), in: .rect(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top)).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
