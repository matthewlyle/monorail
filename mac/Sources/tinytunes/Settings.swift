import AppKit
import SwiftUI

/// Which library plays, and signing out.
final class SettingsWindow: NSWindow {
    private(set) static var open: SettingsWindow?
    private(set) var model: Model!
    /// Where each library's pile is, from the top left of the window.
    var places: [Shelfmark: CGRect] = [:]
    /// The main window, while covers fly there.
    var parentFrame: CGRect?

    static func show(_ model: Model, quiet: Bool) {
        guard model.stage == .ready else { return }
        model.flight?.end()
        if let open { return open.makeKeyAndOrderFront(nil) }
        model.list()
        let w = SettingsWindow(contentViewController: NSHostingController(rootView: SettingsPage().environment(model)))
        w.model = model
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.title = "Settings"
        w.titlebarAppearsTransparent = true
        w.backgroundColor = .black
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.over = model.view?.window?.frame
        w.layoutIfNeeded()
        w.setFrame(w.frame, display: false)
        open = w
        model.view?.veil.show(true)
        if quiet { w.orderBack(nil) } else { w.makeKeyAndOrderFront(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak w] in w?.over = nil }
    }

    /// The main window, while this one is finding its size.
    private var over: CGRect?
    private var fresh = true

    /// Nothing is chosen until you press Tab.
    override func becomeKey() {
        super.becomeKey()
        guard fresh else { return }
        fresh = false
        makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in _ = self?.makeFirstResponder(nil) }
    }

    /// It opens over the middle of the main window. After that its top stays where it is.
    override func setFrame(_ r: NSRect, display: Bool) {
        var r = r
        if let m = over {
            r.origin = NSPoint(x: (m.midX - r.width / 2).rounded(), y: (m.midY - r.height / 2).rounded())
        } else if r.size != frame.size { r.origin.y = frame.maxY - r.height }
        super.setFrame(r, display: display)
    }

    override func cancelOperation(_ sender: Any?) { close() }
    override func close() {
        super.close()
        guard Self.open === self else { return }
        Self.open = nil
        model.view?.veil.show(false)
        model.piles.clear()
    }
}

private struct SettingsPage: View {
    @Environment(Model.self) private var model
    @State private var asking = false
    @State private var tall: CGFloat = 200

    var body: some View {
        let l = model.listing, all = l.servers.flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }
        ScrollViewReader { reader in ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if l.servers.isEmpty {
                    HStack(spacing: 10) {
                        if !model.listed { ProgressView().controlSize(.small) }
                        Text(model.listed ? "Can't reach Plex." : "Finding your libraries").font(quietFont).foregroundStyle(muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 96)
                }
                ForEach(l.servers) { s in ServerGroup(server: s) }
                Text(model.refusal ?? "Changing library stops the music and empties the queue.").font(quietFont).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 10)
                GroupName("Plex").padding(.top, 14)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(asking ? "Sign out of Plex?" : "Signed in").font(.system(size: 15, weight: .semibold, design: .rounded))
                        if asking || !l.who.isEmpty {
                            Text(asking ? "The music stops. Nothing on your server changes." : l.who).font(quietFont).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if asking { Button("Cancel") { asking = false }.buttonStyle(PillLook(on: false)) }
                    Button("Sign out") {
                        guard asking else { return asking = true }
                        SettingsWindow.open?.close()
                        model.signOut()
                    }
                    .buttonStyle(PillLook(on: asking))
                }
                .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 54).background(Color(white: 0.11), in: .rect(cornerRadius: 12))
            }
            .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 22)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Rows go under the window's title, not through it.
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.02)], startPoint: .top, endPoint: .bottom) }
        // The library in use may be far down the list.
        .onChange(of: tall) { if model.heading == nil, let m = model.shelfmark { reader.scrollTo(m) } }
        .onChange(of: model.piles.growing) { _, m in if let m { withAnimation(.snappy(duration: 0.4)) { reader.scrollTo(m) } } }
        }
        .task(id: [all.count, model.listed ? 1 : 0]) { await model.piles.show(all, ask: model.listed) }
        .task(id: model.heading) {
            guard let m = model.heading, let n = l.servers.first(where: { $0.id == m.server })?.libraries.first(where: { $0.section == m.section })?.albums else { return }
            await model.piles.grow(m, albums: n)
        }
        .frame(width: 440, height: min(tall, 660))
        .foregroundStyle(.white).background(.black).preferredColorScheme(.dark)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: asking)
    }
}

private let muted = Color(white: 0.67), quietFont = Font.system(size: 14, design: .rounded)

private struct GroupName: View {
    let name: String, note: String?
    init(_ name: String, note: String? = nil) { (self.name, self.note) = (name, note) }
    var body: some View {
        HStack {
            Text(name).fontWeight(.semibold).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer()
            if let note { Text(note) }
        }
        .font(quietFont).foregroundStyle(muted).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 7)
    }
}

private struct ServerGroup: View {
    @Environment(Model.self) private var model
    let server: Listing.Server

    var body: some View {
        GroupName(server.name, note: !server.reached ? "Can't be reached" : server.owned ? nil : "Shared with you")
        VStack(spacing: 0) {
            ForEach(Array(server.libraries.enumerated()), id: \.element.section) { i, l in
                if i > 0 { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5) }
                row(l, first: i == 0, last: i == server.libraries.count - 1)
            }
            if server.libraries.isEmpty {
                Text("It has to be on for its libraries to show.").font(quietFont).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).padding(.horizontal, 14)
            }
        }
        .background(Color(white: 0.11), in: .rect(cornerRadius: 14))
        // Covers fall past the libraries above.
        .zIndex(model.piles.growing?.server == server.id ? 1 : 0)
    }

    private func row(_ l: Listing.Library, first: Bool, last: Bool) -> some View {
        let mark = Shelfmark(server: server.id, section: l.section), piles = model.piles, big = piles.growing == mark, coming = model.heading == mark
        let on = model.heading == nil && model.shelfmark == mark && !piles.flying.contains(mark)
        let count = l.albums == 1 ? "1 album" : "\(l.albums.formatted()) albums"
        return Button { model.change(to: mark) } label: {
            HStack(spacing: big ? 28 : 14) {
                Pile(cards: piles.flying.contains(mark) || on ? [] : piles.cards[mark] ?? [], on: on, side: big ? 116 : 42)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { SettingsWindow.open?.places[mark] = $0 }
                VStack(alignment: .leading, spacing: 1) {
                    Text(l.title).font(.system(size: 15, weight: .semibold, design: .rounded)).lineLimit(1)
                    if big { Arriving(albums: l.albums, count: count) } else { Text(count).font(quietFont).foregroundStyle(muted).monospacedDigit() }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, big ? 32 : 13).padding(.trailing, 14).frame(maxWidth: .infinity, minHeight: big ? 176 : 66).contentShape(.rect)
        }
        .buttonStyle(RowLook(top: first ? 14 : 0, bottom: last ? 14 : 0)).disabled(!server.reached).opacity(server.reached ? 1 : 0.45)
        .zIndex(big ? 1 : 0).id(mark)
        .animation(model.calm ? nil : .spring(duration: 0.45 * slow, bounce: 0.22), value: big)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(l.title), \(coming ? "getting " : "")\(count)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// How many albums have arrived. By itself, so counting doesn't draw the whole row again.
private struct Arriving: View {
    @Environment(Model.self) private var model
    let albums: Int, count: String
    var body: some View {
        let n = Int(Double(albums) * model.piles.arrived)
        Text(model.heading == nil ? count : n == 0 ? "Getting \(count)" : n >= albums ? count : "\(n.formatted()) of \(count)").font(quietFont).foregroundStyle(muted).monospacedDigit()
    }
}

/// A library's covers, thrown on top of each other. The one in use has a tick instead: its covers are out on the page.
private struct Pile: View {
    @Environment(Model.self) private var model
    @State private var over = false
    let cards: [Piles.Card], on: Bool, side: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.17).fill(.white.opacity(cards.isEmpty ? 0.07 : 0)).animation(.easeOut(duration: 0.15), value: cards.isEmpty)
            Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).scaleEffect(on ? 1 : 0.5).opacity(on ? 1 : 0)
                .animation(model.calm ? nil : .spring(duration: 0.3, bounce: 0.3), value: on)
            ForEach(Array(cards.enumerated()), id: \.element.id) { i, c in
                let down = cards.count - 1 - i, fan = over && side < 60 && down < 3
                Image(decorative: c.image, scale: 2).resizable().scaledToFill().frame(width: side, height: side).clipShape(.rect(cornerRadius: side * 0.041))
                    .shadow(color: .black.opacity(down < 4 ? 0.5 : 0), radius: 3, y: 1)
                    .rotationEffect(.degrees(fan ? [11, 0, -11][down] : Piles.angle(c.lean)))
                    .offset(x: fan ? [7, 0, -7][down] : 0)
                    .transition(model.calm || side < 60 ? .opacity : .asymmetric(insertion: .modifier(active: Falling(on: true, lean: c.lean), identity: Falling(on: false, lean: c.lean)), removal: .identity))
            }
        }
        .frame(width: side, height: side)
        .animation(model.calm ? .easeOut(duration: 0.2) : .spring(duration: 0.4 * slow, bounce: 0.25), value: cards.map(\.id))
        .animation(model.calm ? nil : .spring(duration: 0.3, bounce: 0.35), value: over)
        .onHover { over = $0 }
    }
}

private struct Falling: ViewModifier {
    let on: Bool, lean: Int
    func body(content: Content) -> some View {
        content.scaleEffect(on ? 1.35 : 1).rotationEffect(.degrees(on ? Piles.angle(lean) * 2 : 0)).offset(x: on ? Piles.angle(lean + 3) * 3 : 0, y: on ? -120 : 0).opacity(on ? 0 : 1)
    }
}

private struct RowLook: ButtonStyle {
    let top: CGFloat, bottom: CGFloat
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(.white.opacity(enabled && configuration.isPressed ? 0.12 : enabled && over ? 0.05 : 0), in: .rect(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top))
            .animation(.easeOut(duration: 0.12), value: over).onHover { over = $0 }
    }
}

private struct PillLook: PrimitiveButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.trigger() } label: {
            configuration.label.font(.system(size: 14, weight: .semibold, design: .rounded)).fixedSize().foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 13).frame(height: 30).background(.white.opacity(on ? 1 : 0.12), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Dip(on ? .black : .white))
    }
}
