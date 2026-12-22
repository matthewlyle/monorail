import AppKit
import SwiftUI

/// Where things go on an artist's page, at one window size.
struct ArtistPlace {
    static let mid: CGFloat = 66, wide: CGFloat = 500, line: CGFloat = 24, song: CGFloat = 58, inset: CGFloat = 118
    let margin: CGFloat, hero: CGFloat, mark: CGSize, from: CGFloat, columns: Int, bio: CGFloat, top: CGFloat
    /// The top of the row with the word Records and its buttons.
    var row: CGFloat { top - 46 }

    init(_ size: CGSize, logo: CGSize?, name: CGSize, lines: Int, open: Bool, songs: Int) {
        margin = (size.width * 0.05).rounded()
        hero = min(620, max(420, size.height * 0.76)).rounded()
        let room = size.width - 2 * margin
        if let l = logo, l.height > 0 {
            // Every logo gets the same area, so a wide one and a tall one look the same size.
            let a = l.width / l.height, w = min((34_000 * a).squareRoot(), room, 430, 132 * a)
            mark = CGSize(width: w, height: w / a)
        } else {
            let k = min(1, room / max(1, name.width))
            mark = CGSize(width: name.width * k, height: name.height * k)
        }
        from = max(96, size.height * 0.64 - (lines > 0 ? 168 : 110) - mark.height).rounded()
        columns = max(1, min(3, Int((room + 24) / 274)))
        bio = lines == 0 ? 0 : 10 + Self.line * CGFloat(open ? lines : min(2, lines))
        let rows = CGFloat((songs + columns - 1) / columns)
        top = from + mark.height + 18 + 24 + bio + 64 + (songs > 0 ? 80 + rows * Self.song : 0) + 80
    }
}

@Observable final class ArtistWords {
    var artist: Artist?
    var records = 0
    var lines = 0
    var open = false
    var place = ArtistPlace(.zero, logo: nil, name: .zero, lines: 0, open: false, songs: 0)
    /// How the records are ordered here. Every artist's page starts with the newest.
    var sort = Sort.year { didSet { if sort != oldValue { resort() } } }
    var hides = false { didSet { resort() } }
    let filter = Filter(least: 4)
    @ObservationIgnored var toggle: () -> Void = {}
    @ObservationIgnored var play: () -> Void = {}
    @ObservationIgnored var resort: () -> Void = {}

    /// Three records or fewer don't need sorting.
    var sorts: Bool { records >= 4 }
    func isSorting(_ m: Model) -> Bool { m.menu == .records(filter.id) }
    func hasMenu(_ m: Model) -> Bool { isSorting(m) || filter.isOpen(m) }
    var isNarrow: Bool { filter.isOn || hides }
    /// How many are left.
    var left: Int { filter.isOn ? filter.left : filter.total }
}

/// An artist: their picture and logo, a little about them, the songs you've played most, and all their records.
final class ArtistPage: Page {
    let name: String
    let shelf: Shelf
    private let words = ArtistWords(), stage = Clear(), above = Clear(), pic = CALayer(), scene = CALayer(), mark = CALayer(), lettering: CATextLayer
    private let fades = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private var foot: NSHostingView<AnyView>!, back: NSHostingView<AnyView>!
    private var backdrop: Backdrop?, all: [Entry] = [], hadMenu = false, logo: CGImage?, nameSize = CGSize.zero, settled = false, task: Task<Void, Never>?
    override var shelves: [Shelf] { [shelf] }
    override var inset: CGFloat { ArtistPlace.inset }

    /// Only draws. Clicks go through it.
    private final class Clear: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }

    init(model: Model, name: String, back leave: @escaping () -> Void, play: @escaping () -> Void) {
        self.name = name
        shelf = Shelf(model: model, .grid(model.coverSize))
        lettering = tinytunes.words(64, .bold, .white)
        super.init(model: model, edge: 126, solid: true)
        words.play = play
        words.toggle = { [weak self] in self?.toggle() }
        words.resort = { [weak self] in self?.resort() }
        words.filter.isPlayed = { [model] in model.isPlayed($0) }
        words.filter.changed = { [weak self] in self?.sift() }

        addSubview(stage, positioned: .below, relativeTo: contentView)
        stage.wantsLayer = true
        stage.layer!.addSublayer(scene)
        scene.anchorPoint = CGPoint(x: 0.5, y: 0)
        pic.contentsGravity = .resize
        pic.minificationFilter = .trilinear
        scene.masksToBounds = true
        scene.addSublayer(pic)
        for f in fades { scene.addSublayer(f) }
        // The page is black, so darkening the picture is the same as fading it out.
        func black(_ l: [CGFloat]) -> [CGColor] { l.map { CGColor(gray: 0, alpha: $0) } }
        fades[0].colors = black([0, 0, 0.2, 0.6, 0.87, 1])
        fades[0].locations = [0, 0.38, 0.55, 0.74, 0.9, 1]
        fades[1].colors = black([0.66, 0.34, 0])
        fades[1].locations = [0, 0.34, 0.62]
        fades[1].startPoint = CGPoint(x: 0, y: 0.5)
        fades[1].endPoint = CGPoint(x: 1, y: 0.5)
        fades[2].colors = black([0.4, 0])

        paper.addSubview(shelf, positioned: .below, relativeTo: head)
        head.rootView = AnyView(ArtistLead(words: words).environment(model))
        foot = Self.host(AnyView(ArtistFoot(words: words).environment(model)))
        paper.addSubview(foot, positioned: .below, relativeTo: head)

        addSubview(above)
        above.wantsLayer = true
        above.layer!.addSublayer(mark)
        mark.anchorPoint = .zero
        mark.contentsGravity = .resize
        mark.minificationFilter = .trilinear
        mark.shadowOpacity = 0.4
        mark.shadowRadius = 9
        mark.shadowOffset = CGSize(width: 0, height: 2)
        lettering.string = NSAttributedString(string: name, attributes: [.font: rounded(64, .bold), .foregroundColor: NSColor.white, .kern: -1.2])
        nameSize = lettering.preferredFrameSize()
        nameSize.width = ceil(nameSize.width) + 2
        back = Self.host(AnyView(BackButton(act: leave)))
        addSubview(back)
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { task?.cancel() }

    private static func host(_ v: AnyView) -> NSHostingView<AnyView> {
        let h = NSHostingView(rootView: v)
        h.sizingOptions = []
        h.safeAreaRegions = []
        return h
    }

    // MARK: What it shows

    func show(_ e: [Entry]) {
        all = e
        shelf.show(e)
        words.records = e.count
        words.filter.all = e.compactMap(\.covers.first)
        words.filter.count()
        let now: Artist? = try? model.engine.now("artist", ["name": name, "ask": false])
        words.artist = now
        // Room for a bio is kept until it's clear there isn't one.
        words.lines = 2
        arrange()
        if let now, now.known { return settle(now) }
        hide(true)
        task = Task { [weak self, model, name] in
            // A first visit waits a moment for the logo, and then goes without it.
            let late = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                if let self, !settled, let now { settle(now) }
            }
            let a: Artist? = try? await model.engine.call("artist", ["name": name, "ask": true])
            late.cancel()
            guard let self, !settled else { return }
            if let a = a ?? now { settle(a) } else { hide(false) }
        }
    }

    private func hide(_ on: Bool) {
        for v in [head!, foot!, above] as [NSView] {
            if on { v.alphaValue = 0 } else if v.alphaValue < 1 {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.22 * slow; v.animator().alphaValue = 1 }
            }
        }
    }

    private func settle(_ a: Artist) {
        settled = true
        words.artist = a
        words.lines = Self.lines(a.bio)
        if let f = a.logo { logo = ArtStore.clear(f) }
        quietly {
            if let logo { mark.contents = logo } else if lettering.superlayer == nil { mark.addSublayer(lettering) }
        }
        arrange()
        hide(false)
        let newest = shelf.entries.first?.covers.first
        Task { [weak self, model] in
            guard let b = await model.art.backdrop(a, newest: newest, newest.map(model.colours) ?? .plain), let self else { return }
            backdrop = b
            quietly {
                self.pic.contents = b.image
                self.pic.opacity = b.kind == .wash ? 0.6 : 1
                self.scenery()
            }
            pic.fade(from: 0, to: pic.opacity, 0.3)
        }
    }

    private static func style(_ text: String) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 5
        return NSAttributedString(string: text, attributes: [.font: rounded(16), .paragraphStyle: p])
    }
    private static func lines(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let h = style(text).boundingRect(with: CGSize(width: ArtistPlace.wide - 2, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        return max(1, Int((h / ArtistPlace.line).rounded(.up)))
    }

    /// Opens and closes the whole bio. What's under it moves along.
    private func toggle() {
        guard words.lines > 2 else { return }
        let was = [shelf, foot!].map { $0.layer!.position }
        withAnimation(model.calm ? nil : .spring(duration: 0.42 * slow, bounce: 0)) {
            words.open.toggle()
            arrange()
        }
        guard !model.calm else { return }
        quietly { for (v, from) in zip([shelf, foot!], was) { v.layer!.spring("position", from, v.layer!.position, time: 0.42) } }
    }

    // MARK: Filter and sort

    private func resort() {
        all = model.lists.albums(words.sort, hidesSingles: words.hides, by: name)
        words.filter.all = all.compactMap(\.covers.first)
        withAnimation(.snappy46) { words.filter.count() }
        sift()
    }

    /// Where the page is scrolled to when the row with the buttons sits right under the logo.
    private var high: CGFloat { place.row - inset }

    /// Shows what the filters let through. The row with the buttons stays where it is, unless you were further down.
    private func sift() {
        let f = words.filter, l = f.isOn ? all.filter { $0.covers.first.map(f.passes) ?? false } : all
        let y = contentView.bounds.minY, to = min(y, max(0, high)), was = foot.layer!.position
        shelf.selected = nil
        shelf.change(to: l, scrolled: y - to, height: bounds.height - 140) { arrange(); scroll(to: to) }
        if !model.calm { quietly { foot.layer!.spring("position", was, foot.layer!.position, time: 0.42) } }
        CATransaction.flush()
    }

    /// A menu needs room under it, so the page moves up when there isn't enough.
    private func makeRoom() {
        let y = contentView.bounds.minY, low = place.row - y
        guard words.filter.isOpen(model) ? low > inset : low + 250 > bounds.height - 86, high > y else { return }
        if model.calm { return scroll(to: high) }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.32 * slow
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: high))
        }
    }

    // MARK: Layout

    private var place: ArtistPlace { words.place }

    override func arrange() {
        guard bounds.width > 0 else { return }
        words.place = ArtistPlace(bounds.size, logo: logo.map { CGSize(width: $0.width, height: $0.height) }, name: nameSize, lines: words.lines, open: words.open, songs: words.artist?.top.count ?? 0)
        let s = shelf.arrange(width: bounds.width), near = words.artist?.similar.isEmpty == false ? 42 + ArtistFoot.side + 9 + 20 + 26 : CGFloat(0)
        let menu = words.hasMenu(model), none = shelf.entries.isEmpty
        head.frame = CGRect(x: 0, y: 0, width: bounds.width, height: menu ? place.top + bounds.height : place.top + (none ? 200 : 0))
        shelf.frame = CGRect(x: 0, y: place.top, width: bounds.width, height: s.height)
        foot.frame = CGRect(x: 0, y: (none ? place.top + 200 : shelf.frame.maxY) + 6, width: bounds.width, height: near)
        // With few records left, the page stays tall enough to keep its place.
        let keeps = max(menu || words.isNarrow ? place.row + bounds.height - inset : 0, settled ? min(paper.frame.height, contentView.bounds.minY + bounds.height) : 0)
        paper.setFrameSize(NSSize(width: bounds.width, height: max(bounds.height, foot.frame.maxY + 80, keeps)))
        stage.frame = CGRect(x: 0, y: 0, width: bounds.width, height: place.hero)
        above.frame = bounds
        back.frame = CGRect(x: place.margin, y: ArtistPlace.mid - 18, width: 36, height: 36)
        quietly {
            scene.bounds = stage.bounds
            for f in fades.prefix(2) { f.frame = scene.bounds }
            fades[2].frame = CGRect(x: 0, y: 0, width: bounds.width, height: 90)
            scenery()
            mark.bounds = CGRect(origin: .zero, size: place.mark)
            let k = place.mark.width / max(1, nameSize.width)
            lettering.anchorPoint = .zero
            lettering.bounds = CGRect(origin: .zero, size: nameSize)
            lettering.position = .zero
            lettering.transform = CATransform3DMakeScale(k, k, 1)
        }
        moved()
        if menu, !hadMenu { makeRoom() }
        hadMenu = menu
    }

    private func scenery() {
        guard let b = backdrop else { return }
        let box = scene.bounds.size, a = CGFloat(b.image.width) / CGFloat(b.image.height)
        switch b.kind {
        case .side: pic.frame = CGRect(x: box.width - box.height * a, y: 0, width: box.height * a, height: box.height)
        case .wash: pic.frame = scene.bounds
        case .wide:
            // Faces are mostly near the top, so more is cut from the bottom.
            let w = max(box.width, box.height * a), h = w / a
            pic.frame = CGRect(x: (box.width - w) / 2, y: (box.height - h) * 0.22, width: w, height: h)
        }
    }

    /// Scrolling carries the logo up beside the back button, getting smaller as it goes. The picture follows at half the speed.
    override func moved() {
        super.moved()
        let y = contentView.bounds.minY, p = place, box = p.mark
        shelf.fill(contentView.bounds.offsetBy(dx: 0, dy: -p.top))
        guard box.height > 0 else { return }
        let small = min(1, (logo == nil ? 32 : 26) / box.height, 220 / box.width), end = p.from + box.height / 2 - ArtistPlace.mid
        let t = min(1, max(0, y / max(1, end))), s = t * t * (3 - 2 * t), z = 1 + (small - 1) * s
        quietly {
            mark.transform = CATransform3DMakeScale(z, z, 1)
            mark.position = CGPoint(x: p.margin + 52 * s, y: max(ArtistPlace.mid, p.from + box.height / 2 - y) - box.height * z / 2)
            // Pulled down past the top, the picture grows to fill the gap.
            scene.position = CGPoint(x: bounds.width / 2, y: y > 0 ? -y * 0.55 : 0)
            let grow = 1 + max(0, -y) / max(1, p.hero)
            scene.transform = CATransform3DMakeScale(grow, grow, 1)
            scene.opacity = Float(max(0, 1 - y / max(1, end * 1.7)))
        }
        edge.show((t - 0.7) * 3.4)
    }

    override func moveUp() -> Bool {
        guard let i = shelf.selected, i < shelf.columns else { return false }
        shelf.selected = nil
        scroll(to: 0)
        return true
    }

    /// From Room, the cover only shrinks back into a record that's on screen. Going to it would skip the top of the page.
    override func find(_ r: Record) -> (shelf: Shelf, at: Int)? {
        guard let f = super.find(r) else { return nil }
        let at = place(f.shelf, f.at)
        return at.minY > inset && at.maxY < bounds.height - 60 ? f : nil
    }

    override func resize(_ least: CGFloat) {
        shelf.shape = .grid(least)
        arrange()
    }

    override func fadeHead() {
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.14 * slow
            for v in [head!, foot!, above, back!, stage] as [NSView] { v.animator().alphaValue = 0 }
        }
        edge.isHidden = true
    }

    /// For the checks.
    var rowAt: CGFloat { place.row + 18 - contentView.bounds.minY }
    var look: (settled: Bool, logo: Bool, kind: Backdrop.Kind?, mark: CGRect, words: ArtistWords) { (settled, logo != nil, backdrop?.kind, mark.frame, words) }
}

// MARK: Words and buttons

private struct BackButton: View {
    let act: () -> Void
    var body: some View {
        Button(action: act) {
            Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).frame(width: 36, height: 36)
                .background(.black.opacity(0.42), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
        }
        .buttonStyle(Dip(round: .white)).accessibilityLabel("Back").focusEffectDisabled()
    }
}

private struct Section: View {
    let title: String
    var count: Int?
    var body: some View {
        HStack(spacing: 7) {
            Text(title).foregroundStyle(.white)
            if let count { Text(count, format: .number).foregroundStyle(Color(white: 0.67)) }
        }
        .font(.system(size: 22, weight: .bold, design: .rounded)).frame(height: 28).padding(.bottom, 14).accessibilityAddTraits(.isHeader)
    }
}

private struct ArtistLead: View {
    @Environment(Model.self) private var model
    let words: ArtistWords

    var body: some View {
        let p = words.place
        if let a = words.artist {
            ZStack(alignment: .topLeading) {
                if words.hasMenu(model) {
                    Button { model.menu = nil } label: { Color.clear.contentShape(.rect) }.buttonStyle(Still()).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(a.facts(records: words.records)).font(.system(size: 17, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.9)).lineLimit(1).frame(height: 24)
                        .shadow(color: .black.opacity(0.5), radius: 6)
                        .accessibilityLabel("\(a.name), \(a.facts(records: words.records))")
                    if words.lines > 0 { Bio(words: words, text: a.bio).padding(.top, 10) }
                    Button(action: words.play) {
                        Label("Play", systemImage: "play.fill").labelStyle(Snug()).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.black).padding(.leading, 18).padding(.trailing, 22).frame(height: 44).background(.white, in: .capsule)
                    }
                    .buttonStyle(Dip(.black)).padding(.top, 20)
                    if !a.top.isEmpty {
                        Section(title: "Your most played").padding(.top, 38)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: p.columns), spacing: 0) {
                            ForEach(a.top) { t in if let album = model.lists.byID[t.album] { SongRow(track: t, album: album) } }
                        }
                        .padding(.horizontal, -8)
                    }
                    Records(words: words).padding(.top, 34)
                }
                .padding(.top, p.from + p.mark.height + 18).padding(.horizontal, p.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .foregroundStyle(.white).focusEffectDisabled()
        }
    }
}

/// The word, how many, what's chosen, and the same two buttons as on Albums.
private struct Records: View {
    @Environment(Model.self) private var model
    let words: ArtistWords

    var body: some View {
        let f = words.filter, n = words.left
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Text("Albums")
                    Text(n, format: .number).foregroundStyle(Color(white: 0.67)).monospacedDigit().contentTransition(.numericText(value: Double(n)))
                }
                .font(.system(size: 22, weight: .bold, design: .rounded)).fixedSize().padding(.trailing, 6).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Chosen(filter: f)
                if words.sorts {
                    if f.isWorthIt { FilterButton(filter: f, top: ArtistPlace.inset).zIndex(f.isOpen(model) ? 1 : 0) }
                    SortButton(open: words.isSorting(model), sort: words.sort, hides: words.hides, choices: Sort.allCases.filter { $0 != .artist }, show: { model.menu = $0 ? .records(f.id) : nil }, pick: { words.sort = $0 }, hide: { words.hides.toggle() })
                        .zIndex(words.isSorting(model) ? 1 : 0)
                }
            }
            .frame(height: 36).zIndex(1)
            if n == 0 {
                VStack(spacing: 16) {
                    Text("Nothing matches.").font(.system(size: 20, weight: .semibold, design: .rounded))
                    Button {
                        if words.hides { words.hides = false }
                        if f.isOn { f.clear() }
                    } label: { Text("Clear filters").font(.system(size: 15, weight: .semibold, design: .rounded)).padding(.horizontal, 15).frame(height: 36).background(Color(white: 0.11), in: .capsule) }.buttonStyle(Dip())
                }
                .frame(maxWidth: .infinity).padding(.top, 60).transition(.opacity)
            }
        }
    }
}

private struct Bio: View {
    let words: ArtistWords, text: String
    @State private var over = false
    var body: some View {
        Button(action: words.toggle) {
            Text(text).font(.system(size: 16, design: .rounded)).lineSpacing(5).lineLimit(words.open ? nil : 2).multilineTextAlignment(.leading)
                .foregroundStyle(.white.opacity(over && words.lines > 2 ? 1 : 0.78)).shadow(color: .black.opacity(0.5), radius: 6)
                .frame(width: ArtistPlace.wide, height: words.place.bio - 10, alignment: .topLeading).contentShape(.rect)
        }
        .buttonStyle(Still()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
        .accessibilityHint(words.lines > 2 ? words.open ? "Shows less" : "Shows all of it" : "")
    }
}

private struct SongRow: View {
    @Environment(Model.self) private var model
    let track: Track, album: Album
    @State private var over = false
    var body: some View {
        Button {
            NSEvent.modifierFlags.contains(.shift) ? model.enqueue(track) : model.play(track)
        } label: {
            HStack(spacing: 12) {
                Cover(album: album).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: coverCorner))
                VStack(alignment: .leading, spacing: 0) {
                    Text(track.title).font(.system(size: 16, weight: .medium, design: .rounded)).foregroundStyle(.white).frame(height: 21)
                    Text(album.title).font(.system(size: 14, design: .rounded)).foregroundStyle(Color(white: 0.67)).frame(height: 19)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: ArtistPlace.song).background(.white.opacity(over ? 0.1 : 0), in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .buttonStyle(Still()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
        .contextMenu {
            Button("Play") { model.play(track) }
            Button("Play Next") { model.enqueue(track, next: true) }
            Button("Add to Queue") { model.enqueue(track) }
        }
        .accessibilityLabel("\(track.title), \(album.title)").accessibilityHint("Plays it")
    }
}

/// Similar artists, as many as fit in one row.
private struct ArtistFoot: View {
    static let side: CGFloat = 112, gap: CGFloat = 22
    @Environment(Model.self) private var model
    let words: ArtistWords

    var body: some View {
        let p = words.place, fit = max(1, Int((model.size.width - 2 * p.margin + Self.gap) / (Self.side + Self.gap)))
        if let l = words.artist?.similar, !l.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Section(title: "Similar artists you have")
                HStack(alignment: .top, spacing: Self.gap) { ForEach(l.prefix(fit), id: \.name) { Face(near: $0) } }
            }
            .padding(.horizontal, p.margin).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).focusEffectDisabled()
        }
    }

    private struct Face: View {
        @Environment(Model.self) private var model
        let near: Artist.Near
        @State private var image: CGImage?
        var body: some View {
            Button { model.openArtist(near.name) } label: {
                VStack(spacing: 9) {
                    Circle().fill(Color(white: 0.17))
                        .overlay { if let image { Image(decorative: image, scale: 2).resizable().scaledToFill().transition(.opacity) } else if near.photo == nil { Text(near.name.prefix(1)).font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(Color(white: 0.67)) } }
                        .clipShape(.circle).frame(width: ArtistFoot.side, height: ArtistFoot.side)
                    Text(near.name).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(.white).lineLimit(1).frame(width: ArtistFoot.side, height: 20)
                }
                .contentShape(.rect)
            }
            .buttonStyle(Dip(shape: Circle(), ink: .white, lights: false))
            .task(id: near.name) {
                guard let p = near.photo, let i = await model.art.picture(p, 260, 260), !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) { image = i }
            }
        }
    }
}
