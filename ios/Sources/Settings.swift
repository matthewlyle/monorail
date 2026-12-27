import SwiftUI

/// Settings. A sheet as tall as what's in it.
final class SettingsSheet: UIViewController {
    @Observable final class State { var low: CGFloat = 0 }

    private let state = State()
    private var page: UIViewController!, tall: CGFloat = 420, most = CGFloat.infinity

    init() {
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
        guard let s = sheetPresentationController else { return }
        s.detents = [.custom(identifier: .init("fit")) { [weak self] c in
            guard let self else { return 420 }
            most = c.maximumDetentValue
            return min(tall, most)
        }]
        s.prefersGrabberVisible = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.08, alpha: 1)
        page = UIHostingController(rootView: SettingsPage(state: state, grew: { [weak self] in self?.fit($0) }, close: { [weak self] in self?.dismiss(animated: true) }, share: { [weak self] in self?.share($0) }))
        (page as? UIHostingController<SettingsPage>)?.safeAreaRegions = []
        page.view.backgroundColor = .clear
        addChild(page)
        view.addSubview(page.view)
        page.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let low = view.safeAreaInsets.bottom
        if state.low != low { state.low = low }
        // The page keeps its own height, so nothing in it moves while the sheet grows or shrinks around it.
        UIView.performWithoutAnimation {
            let r = CGRect(x: 0, y: 0, width: view.bounds.width, height: min(tall, most) + low)
            guard page.view.frame != r else { return }
            page.view.frame = r
            page.view.layoutIfNeeded()
        }
    }

    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); model.piles.clear() }

    private func share(_ f: URL) {
        let c = UIActivityViewController(activityItems: [f], applicationActivities: nil)
        c.popoverPresentationController?.sourceView = view
        present(c, animated: true)
    }

    private func fit(_ h: CGFloat) {
        guard abs(h - tall) > 0.5 else { return }
        tall = h
        view.setNeedsLayout()
        guard let s = sheetPresentationController else { return }
        if view.window == nil || model.calm { s.invalidateDetents() } else { s.animateChanges { s.invalidateDetents() } }
    }
}

private struct SettingsPage: View {
    let state: SettingsSheet.State, grew: (CGFloat) -> Void, close: () -> Void, share: (URL) -> Void
    @State private var choosing = false
    @State private var asking = false
    @State private var clearing = false
    /// What downloads take up, in every library.
    @State private var used = 0

    var body: some View {
        let l = model.listing, all = l.servers.flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }
        ScrollViewReader { reader in
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Text(Say.settings).font(.system(size: Type.points(22), weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).contentShape(.circle) }
                        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(Say.close)
                }
                .padding(.leading, 34).padding(.trailing, 20).padding(.top, 22).padding(.bottom, 4)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .padding(.horizontal, 20).padding(.bottom, 24)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { grew($0 + 26 + max(44, Type.tall(27, 22))) }
                        .padding(.bottom, state.low)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .onChange(of: model.piles.growing) { _, m in if let m { withAnimation(model.calm ? nil : .snappy(duration: 0.4)) { reader.scrollTo(m) } } }
        }
        .foregroundStyle(.white)
        .animation(model.calm ? .easeOut(duration: 0.15) : .snappy(duration: 0.35 * slow), value: choosing)
        .animation(quick, value: asking)
        .animation(quick, value: clearing)
        .animation(quick, value: used > 0)
        .task(id: model.downloads.bytes) { used = await model.downloads.measure() }
        .task(id: [all.count, model.listed ? 1 : 0]) { await model.piles.show(all, ask: model.listed) }
        .task(id: model.heading) {
            guard let m = model.heading, let n = l.servers.first(where: { $0.id == m.server })?.libraries.first(where: { $0.section == m.section })?.albums else { return }
            await model.piles.grow(m, albums: n)
        }
    }

    @ViewBuilder private var content: some View {
        InUse(isOpen: choosing) { choosing.toggle() }.background(panel).clipShape(.rect(cornerRadius: 18)).padding(.top, 14).zIndex(1)
        if choosing { Libraries().transition(model.calm ? .opacity : .asymmetric(insertion: .offset(y: -24).combined(with: .opacity.animation(.easeOut(duration: 0.2 * slow).delay(0.13 * slow))), removal: .offset(y: -24).combined(with: .opacity.animation(.easeOut(duration: 0.09 * slow))))) }
        GroupName(name: Say.downloadsAndData).padding(.top, 4)
        VStack(spacing: 0) {
            choice(Say.offline, Say.offlineWhy, Bindable(model).staysOffline)
            line
            choice(Say.smallerSongs, nil, Bindable(model).savesData)
            line
            choice(Say.downloadOnMobile, nil, Bindable(model.downloads).roams)
            if used > 0 {
                line
                kept
            }
        }
        .background(panel).clipShape(.rect(cornerRadius: 18))
        TabPicker()
        GroupName(name: Say.show).padding(.top, 4)
        VStack(spacing: 0) {
            choice(Say.popularSongs, Say.onArtistPage, Bindable(model).showsPopular)
        }
        .background(panel).clipShape(.rect(cornerRadius: 18))
        beside {
            VStack(alignment: .leading, spacing: 2) {
                Text(Say.playbackLog).font(strong).fixedSize(horizontal: false, vertical: true)
                Text(Say.playbackLogWhy).font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            pill(Say.share, on: false) { Task { if let f = await model.playbackLog() { share(f) } } }.fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 58).background(panel, in: .rect(cornerRadius: 18)).padding(.top, 18)
        account(model.listing.who).padding(.top, 18)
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
                    Text(clearing ? Say.removeAllQuestion : Say.isDownloaded(Int64(used).formatted(.byteCount(style: .file)))).font(strong).monospacedDigit()
                    if clearing { Text(Say.removeAllWhy).font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !clearing { pill(Say.removeAll, on: false) { clearing = true }.fixedSize() }
            }
            if clearing {
                HStack(spacing: 10) {
                    pill(Say.cancel, on: false) { clearing = false }
                    pill(Say.removeAll, on: true) { model.downloads.clear(); used = 0; clearing = false }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, clearing || Type.isLarge ? 14 : 7).frame(minHeight: 58)
    }

    private func account(_ who: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            beside {
                VStack(alignment: .leading, spacing: 2) {
                    Text(asking ? Say.signOutQuestion : who.isEmpty ? Say.plex : who).font(strong).lineLimit(Type.isLarge ? 3 : 1).truncationMode(.middle)
                    if asking { Text(used > 0 ? Say.signOutWhyDownloads : Say.signOutWhy).font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !asking { pill(Say.signOut, on: false) { asking = true }.fixedSize() }
            }
            if asking {
                HStack(spacing: 10) {
                    pill(Say.cancel, on: false) { asking = false }
                    pill(Say.signOut, on: true) { model.signOut() }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, asking || Type.isLarge ? 14 : 7).frame(minHeight: 58).background(panel, in: .rect(cornerRadius: 18))
    }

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

private struct InUse: View {
    let isOpen: Bool, turn: () -> Void

    var body: some View {
        let m = model.shelfmark, s = model.listing.servers.first { $0.id == m?.server }, l = s?.libraries.first { $0.section == m?.section }
        let count = Say.albums(l?.albums ?? model.lists.library.albums.count)
        let next = isOpen ? nil : model.listing.servers.first { $0.id == model.heading?.server }?.libraries.first { $0.section == model.heading?.section }
        let name = l?.title ?? model.libraryName, more = next.map { Say.getting($0.title) } ?? [s?.name, count].compactMap(\.self).joined(separator: dot)
        Button { Touch.step(); turn() } label: {
            HStack(spacing: 14) {
                Pile(cards: m.flatMap { model.piles.cards[$0] } ?? [], on: false, side: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(strong).lineLimit(Type.isLarge ? 2 : 1)
                    Text(more).font(small).foregroundStyle(muted).monospacedDigit().lineLimit(Type.isLarge ? 3 : 1)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(muted).rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 68).contentShape(.rect)
        }
        .buttonStyle(Row(top: 18, bottom: 18))
        .accessibilityElement(children: .ignore).accessibilityLabel(Say.libraryIs(name, more).replacingOccurrences(of: dot, with: ", ")).accessibilityHint(isOpen ? Say.hidesLibraries : Say.showsLibraries).accessibilityAddTraits(.isButton)
        .accessibilityAction { turn() }
    }
}

/// White tiles are the tabs beside Home. When they're all taken, you switch one off first.
private struct TabPicker: View {
    @State private var full = 0
    @State private var lit = false
    @State private var dimming: Task<Void, Never>?

    var body: some View {
        GroupName(name: Say.tabsMost, lit: lit).padding(.top, 4)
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
        announce(Say.tabsFull)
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

private struct Libraries: View {
    var body: some View {
        let l = model.listing
        VStack(alignment: .leading, spacing: 0) {
            if l.servers.isEmpty {
                HStack(spacing: 10) {
                    if !model.listed { ProgressView() }
                    Text(model.listed ? Say.cantReachPlexNow : Say.findingLibraries).font(small).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            }
            ForEach(l.servers) { ServerGroup(server: $0) }
            if !l.servers.isEmpty {
                Text(model.refusal ?? Say.changingLibrary).font(small).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 6)
            }
        }
    }
}

struct ChooseLibrary: View {
    @State private var here = false

    var body: some View {
        let l = model.listing, all = l.servers.flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Say.chooseLibrary).font(.system(size: Type.points(32), weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader).modifier(Rise(here, 0))
                Text(Say.chooseLater).font(.system(size: Type.points(17), design: .rounded)).foregroundStyle(muted).padding(.top, 6).padding(.bottom, 8).modifier(Rise(here, 0))
                ForEach(Array(l.servers.enumerated()), id: \.element.id) { i, s in VStack(spacing: 0) { ServerGroup(server: s, first: true) }.modifier(Rise(here, i + 1)) }
                if let r = model.refusal { Text(r).font(strong).padding(.horizontal, 14).padding(.top, 18).modifier(Rise(here, l.servers.count + 1)) }
            }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 30).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden).foregroundStyle(.white)
        .onAppear { here = true; if let r = model.refusal { announce(r) } }
        .task { await model.piles.show(all, ask: true) }
    }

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
        GroupName(name: server.name, note: !server.reached ? Say.cantBeReached : server.owned ? nil : Say.sharedWithYou)
        if !first || !server.libraries.isEmpty { rows }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(server.libraries.enumerated()), id: \.element.section) { i, l in
                if i > 0 { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 14) }
                row(l, first: i == 0, last: i == server.libraries.count - 1)
            }
            if server.libraries.isEmpty {
                Text(Say.hasToBeOn).font(small).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading).padding(.horizontal, 14)
            }
        }
        .background(panel, in: .rect(cornerRadius: 18))
        // Covers fall past the libraries above.
        .zIndex(model.piles.growing?.server == server.id ? 1 : 0)
    }

    private func row(_ l: Listing.Library, first: Bool, last: Bool) -> some View {
        let mark = Shelfmark(server: server.id, section: l.section), piles = model.piles, big = !first && piles.growing == mark, coming = model.heading == mark, gone = piles.flying.contains(mark)
        let on = model.heading == nil && model.shelfmark == mark && !gone, count = Say.albums(l.albums)
        return Button { Touch.step(); model.change(to: mark) } label: {
            HStack(spacing: big ? 28 : 14) {
                Pile(cards: gone || on ? [] : first ? Array((piles.cards[mark] ?? []).suffix(Piles.resting)) : piles.cards[mark] ?? [], on: on, side: big ? 116 : 46, drops: first)
                    .background(Place(mark: mark))
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.title).font(strong).lineLimit(Type.isLarge || big ? 2 : 1).multilineTextAlignment(.leading)
                    if big { Arriving(albums: l.albums, count: count); Coming() } else { Text(count).font(small).foregroundStyle(muted).monospacedDigit() }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, big ? 30 : 14).padding(.trailing, 14).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: big ? 176 : 68).contentShape(.rect)
        }
        .buttonStyle(Row(top: first ? 18 : 0, bottom: last ? 18 : 0)).disabled(!server.reached).opacity(server.reached ? 1 : 0.45)
        .zIndex(big ? 1 : 0).id(mark)
        .animation(model.calm ? nil : .spring(duration: 0.45 * slow, bounce: 0.22), value: big)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(l.title), \(coming ? Say.gettingNow(count) : count)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// How many albums have arrived. By itself, so counting doesn't draw the whole row again.
private struct Arriving: View {
    let albums: Int, count: String
    var body: some View {
        let n = Int(Double(albums) * model.piles.arrived)
        Text(model.heading == nil ? count : n == 0 ? Say.getting(count) : n >= albums ? count : Say.of(n.formatted(), count)).font(small).foregroundStyle(muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }
}

private struct Coming: View {
    var body: some View { Filling(share: model.heading == nil ? 1 : model.piles.arrived) }
}

private struct Pile: View {
    let cards: [Piles.Card], on: Bool, side: CGFloat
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
