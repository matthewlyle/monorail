import SwiftUI

/// Which library plays, and signing out. A sheet as tall as what's in it.
final class SettingsSheet: UIHostingController<SettingsPage> {
    private var tall: CGFloat = 420

    init() {
        super.init(rootView: SettingsPage())
        rootView.grew = { [weak self] h in self?.fit(h) }
        rootView.close = { [weak self] in self?.dismiss(animated: true) }
        view.backgroundColor = UIColor(white: 0.08, alpha: 1)
        overrideUserInterfaceStyle = .dark
        guard let s = sheetPresentationController else { return }
        s.detents = [.custom(identifier: .init("fit")) { [weak self] c in min(self?.tall ?? 420, c.maximumDetentValue) }]
        s.prefersGrabberVisible = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); model.piles.clear() }

    private func fit(_ h: CGFloat) {
        guard abs(h - tall) > 0.5 else { return }
        tall = h
        guard let s = sheetPresentationController else { return }
        if view.window == nil || model.calm { s.invalidateDetents() } else { s.animateChanges { s.invalidateDetents() } }
    }
}

struct SettingsPage: View {
    var grew: (CGFloat) -> Void = { _ in }, close: () -> Void = {}
    @State private var asking = false
    @State private var clearing = false
    /// What downloads take up, in every library.
    @State private var used = 0

    var body: some View {
        let l = model.listing, all = l.servers.flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: Type.points(22), weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).contentShape(.circle) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Close")
            }
            .padding(.leading, 34).padding(.trailing, 20).padding(.top, 22).padding(.bottom, 4)
            ScrollViewReader { reader in ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    choice("Offline", "Shows and plays only what you've downloaded. New downloads wait.", Bindable(model).staysOffline)
                        .background(panel, in: .rect(cornerRadius: 18)).padding(.top, 14)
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
                    GroupName(name: "Tabs").padding(.top, 14)
                    TabPicker()
                    GroupName(name: "Mobile data").padding(.top, 14)
                    VStack(spacing: 0) {
                        choice("Send smaller songs", "Your server makes them 320 kbps. On Wi-Fi you get the original files.", Bindable(model).savesData)
                        Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 14)
                        choice("Download on mobile data", "Otherwise downloads wait for Wi-Fi.", Bindable(model.downloads).roams)
                    }
                    .background(panel).clipShape(.rect(cornerRadius: 18))
                    if used > 0 { kept }
                    GroupName(name: "Plex").padding(.top, 14)
                    account(l.who)
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { grew($0 + 26 + max(44, Type.tall(27, 22))) }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: model.piles.growing) { _, m in if let m { withAnimation(model.calm ? nil : .snappy(duration: 0.4)) { reader.scrollTo(m) } } }
            }
        }
        .foregroundStyle(.white)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: asking)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: clearing)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: used > 0)
        .task(id: [all.count, model.listed ? 1 : 0]) { await model.piles.show(all, ask: model.listed) }
        .task(id: model.heading) {
            guard let m = model.heading, let n = l.servers.first(where: { $0.id == m.server })?.libraries.first(where: { $0.section == m.section })?.albums else { return }
            await model.piles.grow(m, albums: n)
        }
        .task(id: model.downloads.bytes) { used = await model.downloads.measure() }
    }

    private func choice(_ t: String, _ why: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(strong)
                Text(why).font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(Switch()).padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 64)
    }

    @ViewBuilder private var kept: some View {
        GroupName(name: "Downloads").padding(.top, 14)
        VStack(alignment: .leading, spacing: 14) {
            beside {
                VStack(alignment: .leading, spacing: 2) {
                    Text(clearing ? "Remove every download?" : Int64(used).formatted(.byteCount(style: .file))).font(strong).monospacedDigit()
                    Text(clearing ? "This covers all your libraries. Nothing on your server changes." : "Used on this iPhone").font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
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
        .padding(14).frame(minHeight: 64).background(panel, in: .rect(cornerRadius: 18))
    }

    private func account(_ who: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            beside {
                VStack(alignment: .leading, spacing: 2) {
                    Text(asking ? "Sign out of Plex?" : "Signed in").font(strong)
                    if asking || !who.isEmpty {
                        Text(asking ? used > 0 ? "The music stops and your downloads are removed. Nothing on your server changes." : "The music stops. Nothing on your server changes." : who).font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    }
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
        .padding(14).frame(minHeight: 64).background(panel, in: .rect(cornerRadius: 18))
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

/// White tiles are the tabs beside Home. When they're all taken, you switch one off first.
private struct TabPicker: View {
    @State private var full = 0
    @State private var lit = false
    @State private var dimming: Task<Void, Never>?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: Type.isLarge ? 1 : 2), spacing: 10) {
            ForEach(model.filledTabs.dropFirst(), id: \.self) { t in
                let on = model.bar.contains(t)
                Button { press(t, on) } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Image(systemName: t.icon).font(.system(size: 22, weight: .medium)).frame(height: 28)
                        Spacer(minLength: 8)
                        Text(t.name).font(strong)
                    }
                    .foregroundStyle(on ? .black : muted).padding(14).frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                    .background(on ? .white : panel, in: .rect(cornerRadius: 18)).contentShape(.rect)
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
        Text("Three fit beside Home. The others are rows on Home.").font(small).foregroundStyle(lit ? .white : muted)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 10)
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
    var body: some View {
        HStack {
            Text(name).fontWeight(.semibold).lineLimit(Type.isLarge ? 2 : 1).accessibilityAddTraits(.isHeader)
            Spacer()
            if let note { Text(note) }
        }
        .font(small).foregroundStyle(muted).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
    }
}

private struct ServerGroup: View {
    let server: Listing.Server

    var body: some View {
        GroupName(name: server.name, note: !server.reached ? "Can't be reached" : server.owned ? nil : "Shared with you")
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
        let mark = Shelfmark(server: server.id, section: l.section), piles = model.piles, big = piles.growing == mark, coming = model.heading == mark, gone = piles.flying.contains(mark)
        let on = model.heading == nil && model.shelfmark == mark && !gone, count = Lists.count(l.albums, "album")
        return Button { Touch.step(); model.change(to: mark) } label: {
            HStack(spacing: big ? 28 : 14) {
                Pile(cards: gone || on ? [] : piles.cards[mark] ?? [], on: on, side: big ? 116 : 46)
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
                    .transition(model.calm || side < 60 ? .opacity : .asymmetric(insertion: .modifier(active: Falling(on: true, lean: c.lean), identity: Falling(on: false, lean: c.lean)), removal: .identity))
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
    func body(content: Content) -> some View {
        content.scaleEffect(on ? 1.35 : 1).rotationEffect(.degrees(on ? Piles.angle(lean) * 2 : 0)).offset(x: on ? Piles.angle(lean + 3) * 3 : 0, y: on ? -120 : 0).opacity(on ? 0 : 1)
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
