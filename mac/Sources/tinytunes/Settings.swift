import AppKit
import SwiftUI

final class SettingsWindow: NSWindow {
    private(set) static var open: SettingsWindow?
    private(set) var model: Model!
    var places: [Shelfmark: CGRect] = [:]
    var parentFrame: CGRect?

    static func show(_ model: Model, quiet: Bool, choosing: Bool = false) {
        guard model.stage == .ready else { return }
        model.flight?.end()
        if let open { return open.makeKeyAndOrderFront(nil) }
        model.list()
        let keys = Keys()
        keys.choosing = choosing
        let page = NSHostingController(rootView: SettingsPage().environment(model).environment(keys))
        // The window sets its own height, so it can move there.
        page.sizingOptions = []
        page.view.frame.size = NSSize(width: 440, height: 300)
        let w = SettingsWindow(contentViewController: page)
        w.keys = keys
        w.model = model
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.title = Say.settings
        w.titlebarAppearsTransparent = true
        w.backgroundColor = .black
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        keys.turned = { [weak w] in w?.places = [:] }
        w.over = model.view?.window?.frame
        open = w
        w.layoutIfNeeded()
        w.fit(keys.tall)
        model.view?.veil.show(true)
        if quiet { w.orderBack(nil) } else { w.makeKeyAndOrderFront(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak w] in w?.over = nil }
    }

    private var over: CGRect?
    private(set) var keys = Keys()

    override func sendEvent(_ e: NSEvent) {
        guard e.type == .keyDown, e.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
            if e.type == .leftMouseDown { keys.at = nil }
            return super.sendEvent(e)
        }
        guard model.flight == nil else { model.flight?.end(); return }
        switch e.keyCode {
        case 125, 126: keys.move(e.keyCode == 125 ? 1 : -1, model, down: true)
        case 123 where keys.choosing && keys.inList: keys.turn(false)
        case 124 where keys.at == .open: keys.turn(true)
        case 123, 124: keys.move(e.keyCode == 124 ? 1 : -1, model)
        case 48: keys.move(e.modifierFlags.contains(.shift) ? -1 : 1, model)
        case 36, 76, 49: if !e.isARepeat { keys.press(model) }
        case 53: if keys.asking { keys.asking = false; keys.at = .out } else if keys.clearing { keys.clearing = false; keys.at = .clear } else { close() }
        default: break
        }
    }

    /// Makes room for the page showing, without outgrowing the main window. `tall` is without the title.
    func fit(_ tall: CGFloat) {
        let most = (model.view?.window?.frame.height ?? .infinity) - 48
        let h = min(min(tall, 660) + frame.height - contentLayoutRect.height, most).rounded()
        guard h != goal else { return }
        if frame != placed { middle = frame.midY }
        (begun, start, goal) = (CACurrentMediaTime(), frame.height, h)
        guard over == nil, !model.calm, isVisible else { return setHeight(h) }
        guard link == nil else { return }
        link = displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }
    private var goal: CGFloat = 0, start: CGFloat = 0, begun: CFTimeInterval = 0
    private var link: CADisplayLink?

    @objc private func step(_ l: CADisplayLink) {
        let t = min(1, max(0, (l.targetTimestamp - begun) / (0.3 * slow)))
        setHeight((start + (goal - start) * (1 - pow(1 - t, 4))).rounded())
        if t >= 1 { l.invalidate(); link = nil }
    }
    /// It grows and shrinks around `middle`, which only moves when you drag the window.
    private var middle: CGFloat = 0
    private var placed: CGRect?
    private var placing = false
    private func setHeight(_ h: CGFloat) {
        var y = (middle - h / 2).rounded()
        if let s = screen?.visibleFrame { y = max(s.minY, min(y, s.maxY - h)) }
        placing = true
        setFrame(NSRect(x: frame.minX, y: y, width: frame.width, height: h), display: true)
        placing = false
        placed = frame
        if over != nil { middle = frame.midY }
    }

    override func setFrame(_ r: NSRect, display: Bool) {
        var r = r
        if let m = over {
            r.origin = NSPoint(x: (m.midX - r.width / 2).rounded(), y: (m.midY - r.height / 2).rounded())
        } else if !placing, r.size != frame.size { r.origin.y = frame.maxY - r.height }
        super.setFrame(r, display: display)
    }

    override func close() {
        link?.invalidate()
        link = nil
        super.close()
        guard Self.open === self else { return }
        Self.open = nil
        model.view?.veil.show(false)
        model.piles.clear()
    }
}

@Observable final class Keys {
    enum Spot: Hashable { case open, library(Shelfmark), offline, keep, clear, tab(Tab), popular, log, restart, cancel, out }
    var at: Spot?
    var asking = false
    /// It asks before it removes every download.
    var clearing = false
    /// How much room downloads take.
    var used = 0
    /// The list of libraries is open under the one in use.
    var choosing = false
    /// The welcome has only the list.
    var only = false
    var looking = false
    var tall: CGFloat = 270
    @ObservationIgnored var turned: () -> Void = {}
    @ObservationIgnored var sharing = CGRect.zero

    func turn(_ to: Bool) {
        guard to != choosing else { return }
        asking = false
        choosing = to
        if !to, inList { at = .open }
        turned()
    }

    var inList: Bool { if case .library = at { true } else { at == .open } }

    func move(_ by: Int, _ model: Model, down: Bool = false) {
        var tabs = model.filledTabs.dropFirst().map(Spot.tab)
        // Up and down go past the tabs, which are side by side.
        if down { tabs = [at.flatMap { tabs.contains($0) ? $0 : nil } ?? tabs[0]] }
        let libraries = model.listing.servers.filter(\.reached).flatMap { s in s.libraries.map { Spot.library(Shelfmark(server: s.id, section: $0.section)) } }
        let all = only ? libraries : [.open] + (choosing ? libraries : []) + [.offline] + (used == 0 ? [] : clearing ? [.keep, .clear] : [.clear]) + tabs + [.popular, .log] + (model.updates.isReady ? [.restart] : []) + (asking ? [.cancel, .out] : [.out])
        guard let i = at.flatMap({ all.firstIndex(of: $0) }) else { return at = by > 0 ? all.first : all.last }
        at = all[min(max(0, i + by), all.count - 1)]
    }

    func press(_ model: Model) {
        switch at {
        case .open: turn(!choosing)
        case .library(let m): model.change(to: m)
        case .offline: model.staysOffline.toggle()
        case .keep: (clearing, at) = (false, .clear)
        case .clear:
            let was = clearing
            clear(model)
            at = was ? .offline : .keep
        case .tab(let t): model.choose(t)
        case .popular: model.showsPopular.toggle()
        case .log: share(model)
        case .restart: model.updates.restart()
        case .cancel: (asking, at) = (false, .out)
        case .out:
            let was = asking
            signOut(model)
            // Pressing Return twice doesn't sign you out.
            if !was { at = .cancel }
        case nil: break
        }
    }

    func clear(_ model: Model) {
        guard clearing else { return clearing = true }
        model.downloads.clear()
        (clearing, used) = (false, 0)
    }

    func share(_ model: Model) {
        Task {
            guard let f = await model.playbackLog(), let v = SettingsWindow.open?.contentView else { return }
            // It opens beside the button, wherever the page has scrolled to.
            NSSharingServicePicker(items: [f]).show(relativeTo: sharing.isEmpty ? v.bounds : sharing, of: v, preferredEdge: .minY)
        }
    }

    func signOut(_ model: Model) {
        guard asking else { return asking = true }
        SettingsWindow.open?.close()
        model.signOut()
    }
}

private struct SettingsPage: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys

    var body: some View {
        @Bindable var keys = keys
        let l = model.listing, all = l.servers.flatMap { s in s.libraries.map { Shelfmark(server: s.id, section: $0.section) } }
        Choices(tall: $keys.tall)
        .task(id: [all.count, model.listed ? 1 : 0]) { await model.piles.show(all, ask: model.listed) }
        .task(id: model.heading) {
            guard let m = model.heading, let n = l.servers.first(where: { $0.id == m.server })?.libraries.first(where: { $0.section == m.section })?.albums else { return }
            await model.piles.grow(m, albums: n)
        }
        .task(id: model.downloads.bytes) { keys.used = await model.downloads.measure() }
        .frame(width: 440, alignment: .top).frame(maxHeight: .infinity, alignment: .top).clipped()
        .onChange(of: keys.tall, initial: true) { SettingsWindow.open?.fit(keys.tall) }
        .foregroundStyle(.white).background(.black).preferredColorScheme(.dark).focusEffectDisabled()
        .animation(model.calm ? .easeOut(duration: 0.15) : .snappy(duration: 0.32 * slow), value: keys.choosing)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: keys.asking)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: keys.clearing)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: keys.used > 0)
    }
}

private struct Choices: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys
    @Binding var tall: CGFloat

    var body: some View {
        let asking = keys.asking, who = model.listing.who
        ScrollViewReader { reader in ScrollView { VStack(alignment: .leading, spacing: 0) {
            current.id(Keys.Spot.open).zIndex(1)
            // The list is gone before what's under it can be read through it.
            if keys.choosing { Libraries().transition(model.calm ? .opacity : .asymmetric(insertion: .offset(y: -24).combined(with: .opacity.animation(.easeOut(duration: 0.2 * slow).delay(0.05 * slow))), removal: .offset(y: -24).combined(with: .opacity.animation(.easeOut(duration: 0.09 * slow))))) }
            else if let r = model.refusal { Text(r).font(quietFont).foregroundStyle(muted).padding(.horizontal, 14).padding(.top, 10) }
            GroupName(Say.downloads).padding(.top, 8)
            VStack(spacing: 0) {
                Showing(name: Say.offline, why: Say.offlineWhy, spot: .offline, on: Bindable(model).staysOffline).id(Keys.Spot.offline)
                if keys.used > 0 {
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5)
                    kept.id(Keys.Spot.clear)
                }
            }
            .background(Color(white: 0.11), in: .rect(cornerRadius: 14))
            GroupName(Say.tabs).padding(.top, 8)
            TabPicker().id(Below.tabs)
            GroupName(Say.show).padding(.top, 8)
            VStack(spacing: 0) {
                Showing(name: Say.popularSongs, why: Say.onArtistPage, spot: .popular, on: Bindable(model).showsPopular)
            }
            .background(Color(white: 0.11), in: .rect(cornerRadius: 14)).id(Keys.Spot.popular)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Say.playbackLog).font(rowFont)
                    Text(Say.playbackLogWhy).font(quietFont).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(Say.share) { keys.share(model) }.buttonStyle(PillLook(on: false)).overlay { Ring(on: keys.at == .log, in: .capsule) }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { keys.sharing = $0 }
            }
            .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 58).background(Color(white: 0.11), in: .rect(cornerRadius: 14)).padding(.top, 20).id(Keys.Spot.log)
            if model.updates.isReady {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Say.updateReady).font(rowFont)
                        Text(Say.updateWhenQuit).font(quietFont).foregroundStyle(muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(Say.restart) { model.updates.restart() }.buttonStyle(PillLook(on: true)).overlay { Ring(on: keys.at == .restart, in: .capsule) }
                }
                .padding(.horizontal, 14).frame(minHeight: 58).background(Color(white: 0.11), in: .rect(cornerRadius: 14)).padding(.top, 20).id(Keys.Spot.restart)
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(asking ? Say.signOutQuestion : who.isEmpty ? Say.signedIn : who).font(rowFont).lineLimit(1).truncationMode(.middle)
                    if asking { Text(keys.used > 0 ? Say.signOutWhyDownloads : Say.signOutWhy).font(quietFont).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if asking { Button(Say.cancel) { keys.asking = false }.buttonStyle(PillLook(on: false)).overlay { Ring(on: keys.at == .cancel, in: .capsule) } }
                Button(Say.signOut) { keys.signOut(model) }.buttonStyle(PillLook(on: asking)).overlay { Ring(on: keys.at == .out, in: .capsule) }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 54).background(Color(white: 0.11), in: .rect(cornerRadius: 14)).padding(.top, 20).id(Keys.Spot.out)
        }
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24).fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Rows go under the window's title, not through it.
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.02)], startPoint: .top, endPoint: .bottom) }
        .onChange(of: keys.at) { _, at in
            guard let at else { return }
            withAnimation(model.calm ? nil : .snappy(duration: 0.2)) {
                switch at {
                case .library(let m): reader.scrollTo(m)
                case .tab: reader.scrollTo(Below.tabs)
                case .cancel: reader.scrollTo(Keys.Spot.out)
                case .keep: reader.scrollTo(Keys.Spot.clear)
                default: reader.scrollTo(at)
                }
            }
        }
        .onChange(of: model.piles.growing) { _, m in if let m, keys.choosing { withAnimation(.snappy(duration: 0.4)) { reader.scrollTo(m) } } }
        }
    }
    private enum Below { case tabs }

    private var removes: some View { Button(Say.removeAll) { keys.clear(model) }.buttonStyle(PillLook(on: keys.clearing)).overlay { Ring(on: keys.at == .clear, in: .capsule) } }

    private var kept: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(keys.clearing ? Say.removeAllQuestion : Say.isDownloaded(Int64(keys.used).formatted(.byteCount(style: .file)))).font(rowFont).monospacedDigit()
                    if keys.clearing { Text(Say.removeAllWhy).font(quietFont).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !keys.clearing { removes }
            }
            if keys.clearing {
                HStack(spacing: 10) {
                    Button(Say.cancel) { keys.clearing = false }.buttonStyle(PillLook(on: false)).overlay { Ring(on: keys.at == .keep, in: .capsule) }
                    removes
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 58)
    }

    private var current: some View {
        let mark = keys.choosing ? model.shelfmark : model.heading ?? model.shelfmark, s = model.listing.servers.first { $0.id == mark?.server }, l = s?.libraries.first { $0.section == mark?.section }
        let count = l.map { Say.albums($0.albums) } ?? ""
        return Button { keys.turn(!keys.choosing) } label: {
            HStack(spacing: 14) {
                Pile(cards: mark.flatMap { model.piles.flying.contains($0) ? nil : model.piles.cards[$0].map { Array($0.suffix(3)) } } ?? [], on: false, side: 42)
                    // While the list is open, each library's place is its row there.
                    .background { if let mark, !keys.choosing { Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { SettingsWindow.open?.places[mark] = $0 }.id(mark) } }
                VStack(alignment: .leading, spacing: 1) {
                    Text(l?.title ?? model.libraryName).font(rowFont).lineLimit(1)
                    if let l, model.heading != nil, !keys.choosing { Arriving(albums: l.albums, count: count) } else {
                        Text(s.map { l == nil ? $0.name : $0.name + dot + count } ?? (model.listed ? Say.cantReachPlexNow : Say.findingLibraries)).font(quietFont).foregroundStyle(muted).monospacedDigit().lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(muted).rotationEffect(.degrees(keys.choosing ? 90 : 0))
            }
            .padding(.leading, 13).padding(.trailing, 16).frame(maxWidth: .infinity, minHeight: 66).contentShape(.rect)
        }
        .buttonStyle(RowLook(top: 14, bottom: 14)).background(Color(white: 0.11), in: .rect(cornerRadius: 14))
        .overlay { Ring(on: keys.at == .open, in: .rect(cornerRadius: 17)) }
        .accessibilityHint(keys.choosing ? Say.hidesLibraries : Say.showsLibraries)
    }
}

private struct Libraries: View {
    @Environment(Model.self) private var model

    var body: some View {
        let l = model.listing
        VStack(alignment: .leading, spacing: 0) {
            if l.servers.isEmpty {
                HStack(spacing: 10) {
                    if !model.listed { ProgressView().controlSize(.small) }
                    Text(model.listed ? Say.cantReachPlexNow : Say.findingLibraries).font(quietFont).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, minHeight: 96)
            }
            ForEach(l.servers) { s in ServerGroup(server: s) }
            Text(model.refusal ?? Say.changingLibrary).font(quietFont).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 8)
        }
    }
}

private struct Ring<S: InsettableShape>: View {
    let on: Bool, shape: S
    init(on: Bool, in shape: S) { (self.on, self.shape) = (on, shape) }
    var body: some View { shape.inset(by: -3).strokeBorder(.white, lineWidth: 2).opacity(on ? 1 : 0).allowsHitTesting(false) }
}

private let muted = Color(white: 0.67), quietFont = Font.system(size: 14, design: .rounded), rowFont = Font.system(size: 15, weight: .semibold, design: .rounded)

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

/// Which lists have a tab. Home always has one, so it isn't here, and neither is an empty list.
private struct TabPicker: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys

    var body: some View {
        HStack(spacing: 6) {
            ForEach(model.filledTabs.dropFirst(), id: \.self) { t in
                let on = model.tabs.contains(t)
                Button { model.choose(t) } label: {
                    VStack(spacing: 7) {
                        Image(systemName: t.icon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                        Text(t.name).font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(on ? .black : muted).frame(maxWidth: .infinity).frame(height: 70)
                    .background(.white.opacity(on ? 1 : 0), in: .rect(cornerRadius: 12)).contentShape(.rect)
                }
                .buttonStyle(Dip(shape: RoundedRectangle(cornerRadius: 12), ink: on ? .black : .white))
                .overlay { Ring(on: keys.at == .tab(t), in: .rect(cornerRadius: 15)) }
                .animation(.easeOut(duration: 0.15), value: on)
                .accessibilityLabel(t.name).accessibilityAddTraits(on ? [.isToggle, .isSelected] : .isToggle)
            }
        }
        .padding(8).background(Color(white: 0.11), in: .rect(cornerRadius: 18))
    }
}

private struct Showing: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys
    let name: String, why: String, spot: Keys.Spot
    @Binding var on: Bool

    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(rowFont)
                    Text(why).font(quietFont).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
                Capsule().fill(on ? .white : Color(white: 0.3)).frame(width: 40, height: 24)
                    .overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? .black : .white).frame(width: 18, height: 18).padding(3) }
                    .animation(model.calm ? nil : .spring(duration: 0.3, bounce: 0.15), value: on)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 58).contentShape(.rect)
        }
        .buttonStyle(RowLook(top: 14, bottom: 14))
        .overlay { if keys.at == spot { RoundedRectangle(cornerRadius: 14).strokeBorder(.white, lineWidth: 2).allowsHitTesting(false) } }
        .accessibilityRepresentation { Toggle(isOn: $on) { Text(name); Text(why) } }
    }
}

struct ServerGroup: View {
    @Environment(Model.self) private var model
    @Environment(Keys.self) private var keys
    let server: Listing.Server

    var body: some View {
        GroupName(server.name, note: !server.reached ? Say.cantBeReached : server.owned ? nil : Say.sharedWithYou)
        VStack(spacing: 0) {
            ForEach(Array(server.libraries.enumerated()), id: \.element.section) { i, l in
                if i > 0 { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5) }
                row(l, first: i == 0, last: i == server.libraries.count - 1)
            }
            if server.libraries.isEmpty {
                Text(Say.hasToBeOn).font(quietFont).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).padding(.horizontal, 14)
            }
        }
        .background(Color(white: 0.11), in: .rect(cornerRadius: 14))
        // Covers fall past the libraries above.
        .zIndex(model.piles.growing?.server == server.id ? 1 : 0)
    }

    private func row(_ l: Listing.Library, first: Bool, last: Bool) -> some View {
        let mark = Shelfmark(server: server.id, section: l.section), piles = model.piles, big = piles.growing == mark, coming = model.heading == mark
        let on = model.heading == nil && model.shelfmark == mark && !piles.flying.contains(mark)
        let count = Say.albums(l.albums)
        return Button { model.change(to: mark) } label: {
            HStack(spacing: big ? 28 : 14) {
                Pile(cards: piles.flying.contains(mark) || on ? [] : piles.cards[mark] ?? [], on: on, side: big ? 116 : 42)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in if keys.choosing { SettingsWindow.open?.places[mark] = r } }
                VStack(alignment: .leading, spacing: 1) {
                    Text(l.title).font(.system(size: 15, weight: .semibold, design: .rounded)).lineLimit(1)
                    if big { Arriving(albums: l.albums, count: count); Coming() } else { Text(count).font(quietFont).foregroundStyle(muted).monospacedDigit() }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, big ? 32 : 13).padding(.trailing, 14).frame(maxWidth: .infinity, minHeight: big ? 176 : 66).contentShape(.rect)
        }
        .buttonStyle(RowLook(top: first ? 14 : 0, bottom: last ? 14 : 0))
        .overlay {
            let t: CGFloat = first ? 14 : 0, b: CGFloat = last ? 14 : 0
            if keys.at == .library(mark) { UnevenRoundedRectangle(topLeadingRadius: max(t, 5), bottomLeadingRadius: max(b, 5), bottomTrailingRadius: max(b, 5), topTrailingRadius: max(t, 5)).strokeBorder(.white, lineWidth: 2).allowsHitTesting(false) }
        }
        .disabled(!server.reached).opacity(server.reached ? 1 : 0.45)
        .zIndex(big ? 1 : 0).id(mark)
        .animation(model.calm ? nil : .spring(duration: 0.45 * slow, bounce: 0.22), value: big)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(l.title), \(coming ? Say.gettingNow(count) : count)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// How many albums have arrived. By itself, so counting doesn't draw the whole row again.
private struct Arriving: View {
    @Environment(Model.self) private var model
    let albums: Int, count: String
    var body: some View {
        let n = Int(Double(albums) * model.piles.arrived)
        Text(model.heading == nil ? count : n == 0 ? Say.getting(count) : n >= albums ? count : Say.of(n.formatted(), count)).font(quietFont).foregroundStyle(muted).monospacedDigit()
    }
}

private struct Coming: View {
    @Environment(Model.self) private var model
    var body: some View { Filling(share: model.heading == nil ? 1 : model.piles.arrived) }
}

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

struct RowLook: ButtonStyle {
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
    var height: CGFloat = 30
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.trigger() } label: {
            configuration.label.font(.system(size: 14, weight: .semibold, design: .rounded)).fixedSize().foregroundStyle(on ? .black : .white)
                .padding(.horizontal, height < 30 ? 10 : 13).frame(height: height).background(.white.opacity(on ? 1 : 0.12), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Dip(on ? .black : .white))
    }
}
