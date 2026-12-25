import AppKit
import SwiftUI

struct ArtistPlace {
    static let mid: CGFloat = 66, wide: CGFloat = 500, line: CGFloat = 24, song: CGFloat = 58, inset: CGFloat = 118
    let margin: CGFloat, hero: CGFloat, mark: CGSize, from: CGFloat, columns: Int, bio: CGFloat, top: CGFloat, popular: CGFloat
    var row: CGFloat { top - 46 }

    init(_ size: CGSize, logo: CGSize?, name: CGSize, lines: Int, open: Bool, songs: Int, bare: Bool = false) {
        margin = (size.width * 0.05).rounded()
        hero = bare ? 250 : max(230, min(size.width * 0.5, size.height - 330, 700)).rounded()
        let room = size.width - 2 * margin
        if let l = logo, l.height > 0 {
            let a = l.width / l.height, w = min((34_000 * a).squareRoot(), room, 430, 132 * a)
            mark = CGSize(width: w, height: w / a)
        } else {
            let fit = min(1, room / max(1, name.width))
            mark = CGSize(width: name.width * fit, height: name.height * fit)
        }
        from = bare ? 100 : max(96, hero - mark.height * 0.6).rounded()
        columns = max(1, min(3, Int((room + 24) / 274)))
        bio = lines == 0 ? 0 : 10 + Self.line * CGFloat(open ? lines : min(2, lines))
        top = from + mark.height + 18 + 24 + bio + 64 + 80
        popular = songs > 0 ? 42 + CGFloat((songs + columns - 1) / columns) * Self.song : 0
    }
}

@Observable final class ArtistWords {
    var artist: Artist?
    var records = 0
    var lines = 0
    var open = false
    var place = ArtistPlace(.zero, logo: nil, name: .zero, lines: 0, open: false, songs: 0)
    var sort = Sort.year { didSet { if sort != oldValue { resort() } } }
    let filter = Filter(least: 4)
    @ObservationIgnored var faces: [String: CGImage] = [:]
    @ObservationIgnored var visit: (String) -> Void = { _ in }
    @ObservationIgnored var toggle: () -> Void = {}
    @ObservationIgnored var play: () -> Void = {}
    @ObservationIgnored var resort: () -> Void = {}

    var sorts: Bool { records >= 4 }
    func isSorting(_ m: Model) -> Bool { m.menu == .records(filter.id) }
    func hasMenu(_ m: Model) -> Bool { isSorting(m) || filter.isOpen(m) }
    var isNarrow: Bool { filter.isOn }
    var left: Int { filter.isOn ? filter.left : filter.total }
}

final class ArtistPage: Page {
    let name: String
    let shelf: Shelf
    private let words = ArtistWords(), stage = Clear(), above = Clear(), sides = CALayer(), soft = CALayer(), pic = CALayer(), scene = CALayer(), glow = CALayer(), mark = CALayer(), lettering: CATextLayer
    private let fades = [CAGradientLayer(), CAGradientLayer()], dim = CAGradientLayer(), join = CAGradientLayer()
    private var foot: NSHostingView<AnyView>!, back: NSHostingView<AnyView>!
    private var backdrop: Backdrop?, hadMenu = false, logo: CGImage?, nameSize = CGSize.zero, settled = false, task: Task<Void, Never>?
    var came = false
    override var shelves: [Shelf] { [shelf] }
    override var inset: CGFloat { ArtistPlace.inset }

    private final class Clear: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }

    init(model: Model, name: String, back leave: @escaping () -> Void, play: @escaping () -> Void) {
        self.name = name
        shelf = Shelf(model: model, .grid(model.coverSize))
        shelf.name = Say.albumsTab
        lettering = tinytunes.words(64, .bold, .white)
        super.init(model: model, edge: 126, solid: true)
        words.play = play
        words.visit = { [weak self, model] n in model.openArtist(n, face: self?.face(n)) }
        words.toggle = { [weak self] in self?.toggle() }
        words.resort = { [weak self] in self?.sift() }
        words.filter.changed = { [weak self] in self?.sift() }

        addSubview(stage, positioned: .below, relativeTo: contentView)
        stage.wantsLayer = true
        stage.layer!.addSublayer(scene)
        sides.contentsGravity = .resize
        scene.anchorPoint = CGPoint(x: 0.5, y: 0)
        pic.contentsGravity = .resize
        pic.minificationFilter = .trilinear
        scene.masksToBounds = true
        soft.contentsGravity = .resizeAspectFill
        // Clear until it has something to show, or it would fade out without ever fading in.
        soft.opacity = 0
        soft.minificationFilter = .trilinear
        scene.addSublayer(soft)
        scene.addSublayer(sides)
        scene.addSublayer(pic)
        for f in [dim] + fades { scene.addSublayer(f) }
        // The page is black, so darkening the picture is the same as fading it out.
        fades[1].colors = Self.black([0.4, 0])
        let curve = Self.curve
        for l in [dim, join] { (l.startPoint, l.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)) }
        join.colors = Self.black(curve + curve.reversed())
        join.locations = (0...10).map { NSNumber(value: 0.02 * Double($0)) } + (0...10).map { NSNumber(value: 0.8 + 0.02 * Double($0)) }

        paper.addSubview(shelf, positioned: .below, relativeTo: head)
        head.rootView = AnyView(ArtistLead(words: words).environment(model))
        foot = Self.host(AnyView(ArtistFoot(words: words).environment(model)))
        paper.addSubview(foot, positioned: .below, relativeTo: head)

        addSubview(above)
        above.wantsLayer = true
        glow.contentsGravity = .resize
        glow.opacity = 0
        let end = CAGradientLayer()
        end.colors = Self.black(Self.curve.reversed())
        end.locations = (0...10).map { NSNumber(value: 0.7 + 0.03 * Double($0)) }
        glow.mask = end
        above.layer!.addSublayer(glow)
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

    override func face(_ name: String) -> CGImage? { words.faces[name] }

    private var filled: CGRect { let b = scene.bounds; return CGRect(x: 0, y: (b.height - b.width) * 0.22, width: b.width, height: b.width) }
    private var left = 0.0

    func comes(from f: CGImage) {
        came = true
        quietly {
            let steps = Blurred.steps(f)
            soft.contents = steps.count > 2 ? steps[2] : f
            soft.opacity = 1
        }
    }

    func arrive() {
        quietly {
            left = CACurrentMediaTime()
            stage.layer!.glide("opacity", to: 1, 0.3, after: 0.03, from: 0)
            if sides.contents != nil { pic.glide("opacity", to: 1, 0.34, after: 0.1, from: 0) }
            for (v, at, up) in [(head!, 0.12, 14), (above, 0.12, 14), (shelf, 0.17, 18), (foot!, 0.17, 18)] as [(NSView, Double, CGFloat)] where v.alphaValue > 0 {
                v.layer!.glide("opacity", to: 1, 0.34, after: at, from: 0, (0.2, 0.7, 0.2, 1))
                v.layer!.glide("transform.translation.y", to: 0, 0.34, after: at, from: up, (0.2, 0.7, 0.2, 1))
            }
            back.layer!.glide("opacity", to: 1, 0.2, after: 0.12, from: 0)
        }
    }

    override func regather(moving: Bool) { if settled { sift() } else { shelf.show(entries); arrange() } }
    override func kept(moving: Bool) { if words.filter.downloaded { sift() } }

    private var entries: [Entry] { model.entries(.by(name), self.words.sort, self.words.filter) }

    func show() {
        let e = entries
        shelf.show(e)
        words.records = e.count
        let now: Artist? = try? model.engine.now("artist", ["name": name, "ask": false])
        words.artist = now
        // Room for a bio is kept until it's clear there isn't one.
        words.lines = 2
        if let now, now.known || now.art != nil, let b = model.art.ready(now) {
            put(b)
            quietly { soft.opacity = 0 }
        }
        arrange()
        if let now, now.known { return settle(now) }
        hold()
        hide(true)
        task = Task { [weak self, model, name] in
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
                v.alphaValue = 1
                quietly { v.layer!.glide("opacity", to: 1, 0.24, after: max(0, (left + 0.2 * slow - CACurrentMediaTime()) / slow), from: 0) }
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
        hold()
        Task { [weak self, model] in
            guard let b = await model.art.backdrop(a, newest: newest, newest.map(model.colours) ?? .plain), let self, backdrop?.image !== b.image else { return }
            // All in one step, or the picture shows for a frame before it fades in.
            CATransaction.begin()
            defer { CATransaction.commit() }
            put(b)
            pic.fade(from: 0, to: pic.opacity, 0.32)
            sides.fade(from: 0, to: 1, 0.32)
            if soft.contents != nil { soft.fade(from: soft.presentation()?.opacity ?? soft.opacity, to: 0, 0.3, after: b.kind == .wash ? 0 : 0.4) }
        }
    }

    private func hold() {
        guard !came, backdrop == nil, soft.contents == nil else { return }
        let newest = shelf.entries.first?.covers.first
        quietly {
            soft.contents = WashPicture.of(newest, newest.map(model.colours) ?? .plain)
            soft.fade(from: 0, to: 0.6, 0.25, after: 0.08)
        }
    }

    private func put(_ b: Backdrop) {
        backdrop = b
        quietly {
            pic.contents = b.image
            pic.opacity = b.kind == .wash ? 0.6 : 1
            sides.contents = b.sides
            glow.contents = b.sides ?? b.image
            glow.contentsRect = b.sides == nil ? CGRect(x: 0, y: 0, width: 1, height: 1) : CGRect(x: 1.0 / 3, y: 0.2, width: 1.0 / 3, height: 0.4)
            scenery()
            moved()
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

    private var high: CGFloat { place.row - inset }

    private func sift() {
        let l = entries, y = contentView.bounds.minY, to = min(y, max(0, high)), was = foot.layer!.position
        shelf.selected = nil
        shelf.change(to: l, scrolled: y - to, height: bounds.height - 140) { arrange(); scroll(to: to) }
        if !model.calm { quietly { foot.layer!.spring("position", was, foot.layer!.position, time: 0.42) } }
        CATransaction.flush()
    }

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

    private var place: ArtistPlace { words.place }

    override func arrange() {
        guard bounds.width > 0 else { return }
        words.place = ArtistPlace(bounds.size, logo: logo.map { CGSize(width: $0.width, height: $0.height) }, name: nameSize, lines: words.lines, open: words.open, songs: words.artist.map { model.popular($0).count } ?? 0, bare: words.artist?.hasPicture == false)
        let s = shelf.arrange(width: bounds.width), near = words.artist.map { !model.similar($0).isEmpty } == true ? 42 + ArtistFoot.side + 9 + 20 + 26 : CGFloat(0)
        let menu = words.hasMenu(model), none = shelf.entries.isEmpty
        head.frame = CGRect(x: 0, y: 0, width: bounds.width, height: menu ? place.top + bounds.height : place.top + (none ? 200 : 0))
        shelf.frame = CGRect(x: 0, y: place.top, width: bounds.width, height: s.height)
        foot.frame = CGRect(x: 0, y: (none ? place.top + 200 : shelf.frame.maxY) + 6, width: bounds.width, height: place.popular + (place.popular > 0 && near > 0 ? ArtistFoot.apart : 0) + near)
        // With few records left, the page stays tall enough to keep its place.
        let keeps = max(menu || words.isNarrow ? place.row + bounds.height - inset : 0, settled ? min(paper.frame.height, contentView.bounds.minY + bounds.height) : 0)
        paper.setFrameSize(NSSize(width: bounds.width, height: max(bounds.height, foot.frame.maxY + 80, keeps)))
        stage.frame = CGRect(x: 0, y: 0, width: bounds.width, height: place.hero)
        above.frame = bounds
        back.frame = CGRect(x: place.margin, y: ArtistPlace.mid - 18, width: 36, height: 36)
        quietly {
            scene.bounds = stage.bounds
            let bare = words.artist?.hasPicture == false
            fades[0].frame = scene.bounds
            fades[0].colors = Self.black(bare ? Self.curve : [0, 0, 0.07, 0.33, 0.73, 1])
            fades[0].locations = bare ? nil : [0, 0.6, 0.68, 0.79, 0.91, 1]
            fades[1].frame = CGRect(x: 0, y: 0, width: bounds.width, height: 90)
            soft.frame = came ? filled : scene.bounds
            glow.frame = CGRect(x: 0, y: 0, width: bounds.width, height: edge.tall)
            glow.mask?.frame = glow.bounds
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

    /// Stops along a smooth curve, so a fade has no line on a light picture.
    private static let curve = (0...10).map { let u = CGFloat($0) / 10; return u * u * (3 - 2 * u) }

    private static func black(_ l: [CGFloat]) -> [CGColor] { l.map { CGColor(gray: 0, alpha: $0) } }

    private func scenery() {
        guard let b = backdrop else { return }
        let box = scene.bounds.size, a = CGFloat(b.image.width) / CGFloat(b.image.height)
        switch b.kind {
        case .wash: pic.frame = scene.bounds
        case .picture:
            let w = box.height * a, x = (box.width - w) / 2, from = max(0, x - w * 0.55) / box.width, e = min(0.5, max(0, x / box.width) + 0.06) - from
            // In a very wide window the sides are black before the people in them show up again.
            let most = 0.5 + 0.5 * min(1, max(0, (x / w - 0.35) / 0.2))
            pic.frame = CGRect(x: x, y: 0, width: w, height: box.height)
            sides.frame = CGRect(x: x - w, y: 0, width: w * 3, height: box.height)
            join.frame = pic.bounds
            dim.frame = scene.bounds
            dim.colors = (Self.curve + Self.curve.reversed()).map { CGColor(gray: 0, alpha: most * (1 - $0)) }
            dim.locations = (0...10).map { NSNumber(value: from + e * Double($0) / 10) } + (0...10).map { NSNumber(value: 1 - from - e + e * Double($0) / 10) }
        }
        pic.mask = b.kind == .picture ? join : nil
        dim.isHidden = b.kind != .picture
    }

    private static func soft(_ x: CGFloat) -> CGFloat { let u = max(0, min(1, x)); return u * u * (3 - 2 * u) }

    override func moved() {
        super.moved()
        let y = contentView.bounds.minY, p = place, box = p.mark
        shelf.low = model.calm ? nil : contentView.bounds.maxY - p.top
        shelf.fill(contentView.bounds.offsetBy(dx: 0, dy: -p.top))
        guard box.height > 0 else { return }
        let small = min(1, (logo == nil ? 40 : 44) / box.height, 280 / box.width), end = p.from + box.height / 2 - ArtistPlace.mid
        let t = min(1, max(0, y / max(1, end))), s = Self.soft(t), top = Self.soft((y / max(1, end) - 0.82) / 0.3), z = 1 + (small - 1) * s
        quietly {
            mark.transform = CATransform3DMakeScale(z, z, 1)
            mark.position = CGPoint(x: (bounds.width - box.width * z) / 2, y: max(ArtistPlace.mid, p.from + box.height / 2 - y) - box.height * z / 2)
            let near = model.calm ? 0 : 0.06 * min(1, max(0, y / max(1, end * 1.4)))
            scene.position = CGPoint(x: bounds.width / 2, y: y > 0 ? -y * (model.calm ? 0.55 : 0.415) - p.hero * near : 0)
            let grow = 1 + near + max(0, -y) / max(1, p.hero)
            scene.transform = CATransform3DMakeScale(grow, grow, 1)
            scene.opacity = Float(1 - Self.soft((t - 0.25) / 0.7))
            if backdrop?.kind == .picture { pic.opacity = model.calm ? 1 : Float(1 - 0.5 * Self.soft(y / max(1, end * 0.85))) }
            glow.opacity = Float(0.18 * top)
        }
        edge.show(top)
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

    var rowAt: CGFloat { place.row + 18 - contentView.bounds.minY }
    var look: (settled: Bool, logo: Bool, kind: Backdrop.Kind?, mark: CGRect, pic: CGRect, words: ArtistWords, photo: Float, top: CGFloat) { (settled, logo != nil, backdrop?.kind, mark.frame, pic.frame, words, scene.opacity, edge.isHidden ? 0 : edge.alphaValue) }
}

private struct BackButton: View {
    let act: () -> Void
    var body: some View {
        Button(action: act) {
            Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).frame(width: 36, height: 36)
                .background(.black.opacity(0.42), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
        }
        .buttonStyle(Dip(round: .white)).accessibilityLabel(Say.back).focusEffectDisabled()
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
                        .shadow(color: .black.opacity(0.5), radius: 6).frame(maxWidth: .infinity)
                        .accessibilityLabel("\(a.name), \(a.facts(records: words.records))")
                    if words.lines > 0 { Bio(words: words, text: a.bio).frame(maxWidth: .infinity).padding(.top, 10) }
                    HStack(spacing: 10) {
                        Button(action: words.play) {
                            Label(Say.play, systemImage: "play.fill").labelStyle(Snug()).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.black).padding(.leading, 18).padding(.trailing, 22).frame(height: 44).background(.white, in: .capsule)
                        }
                        .buttonStyle(Dip(.black))
                        if !model.offline || !model.downloads.ready(radio: a.name).isEmpty { Button { model.startRadio(a.name) } label: {
                            Label(Say.radio, systemImage: "dot.radiowaves.left.and.right").labelStyle(Snug()).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.white).padding(.leading, 17).padding(.trailing, 21).frame(height: 44).background(.white.opacity(0.14), in: .capsule)
                        }
                        .buttonStyle(Dip(.white)).accessibilityHint(Say.playsRadio)
                        .contextMenu { ForEach(model.keeping(radio: a.name), id: \.name) { k in Button(k.name, action: k.act) } } }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 20)
                    Records(words: words).padding(.top, 34)
                }
                .padding(.top, p.from + p.mark.height + 18).padding(.horizontal, p.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .foregroundStyle(.white).focusEffectDisabled()
        }
    }
}

private struct Records: View {
    @Environment(Model.self) private var model
    let words: ArtistWords

    var body: some View {
        let f = words.filter, n = words.left
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Text(Say.albumsTab)
                    Text(n, format: .number).foregroundStyle(Color(white: 0.67)).monospacedDigit().contentTransition(.numericText(value: Double(n)))
                }
                .font(.system(size: 22, weight: .bold, design: .rounded)).fixedSize().padding(.trailing, 6).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Chosen(filter: f)
                if words.sorts {
                    if f.isWorthIt { FilterButton(filter: f, top: ArtistPlace.inset).zIndex(f.isOpen(model) ? 1 : 0) }
                    SortButton(open: words.isSorting(model), sort: words.sort, choices: Sort.allCases.filter { $0 != .artist }, show: { model.menu = $0 ? .records(f.id) : nil }, pick: { words.sort = $0 })
                        .zIndex(words.isSorting(model) ? 1 : 0)
                }
            }
            .frame(height: 36).zIndex(1)
            if n == 0 {
                VStack(spacing: 16) {
                    Text(Say.nothingMatches).font(.system(size: 20, weight: .semibold, design: .rounded))
                    Button {
                        if f.isOn { f.clear() }
                    } label: { Text(Say.clearFilters).font(.system(size: 15, weight: .semibold, design: .rounded)).padding(.horizontal, 15).frame(height: 36).background(Color(white: 0.11), in: .capsule) }.buttonStyle(Dip())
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
            Text(text).font(.system(size: 16, design: .rounded)).lineSpacing(5).lineLimit(words.open ? nil : 2).multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(over && words.lines > 2 ? 1 : 0.78)).shadow(color: .black.opacity(0.5), radius: 6)
                .frame(width: ArtistPlace.wide, height: words.place.bio - 10, alignment: .top).contentShape(.rect)
        }
        .buttonStyle(Still()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
        .accessibilityHint(words.lines > 2 ? words.open ? Say.showsLess : Say.showsAllOfIt : "")
    }
}

struct SongRow: View {
    @Environment(Model.self) private var model
    let track: Track, album: Album, play: () -> Void
    @State private var over = false
    var body: some View {
        let can = model.canPlay(track), coming = model.downloads.mark(track) == .coming
        Button {
            if !can { return announce(Say.notDownloaded) }
            NSEvent.modifierFlags.contains(.shift) ? model.enqueue(track) : play()
        } label: {
            HStack(spacing: 12) {
                Cover(album: album).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: coverCorner))
                VStack(alignment: .leading, spacing: 0) {
                    Text(track.title).font(.system(size: 16, weight: .medium, design: .rounded)).foregroundStyle(.white).frame(height: 21)
                    Text(album.title).font(.system(size: 14, design: .rounded)).foregroundStyle(Color(white: 0.67)).frame(height: 19)
                }
                .lineLimit(1)
                Spacer(minLength: (over || model.isLiked(track) ? 34 : 0) + (coming || KeptMark.shows(track, model) ? 22 : 0))
            }
            .opacity(can ? 1 : 0.35).background { Landing(track: track, ink: .white).padding(.horizontal, -8) }
            .padding(.horizontal, 8).frame(height: ArtistPlace.song).background(.white.opacity(over ? 0.1 : 0), in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .buttonStyle(Still())
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) {
                if coming { Turning() } else { KeptMark(track: track) }
                if over || model.isLiked(track) { HeartButton(track: track, ink: .white) }
            }
            .foregroundStyle(Color(white: 0.67)).padding(.trailing, over || model.isLiked(track) ? 4 : 14)
        }
        .onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
        .contextMenu {
            Button(Say.play, action: play)
            Button(Say.playNext) { model.enqueue(track, next: true) }
            Button(Say.addToQueue) { model.enqueue(track) }
            if !model.offline { AddMenu(model: model, songs: [track]) }
            Divider()
            Button(model.isLiked(track) ? Say.unlike : Say.like) { model.like(track) }
            if !model.offline { Button(Say.startRadio) { model.startRadio(track) } }
            KeepItems(l: model.keeping(track))
        }
        .accessibilityLabel("\(track.title), \(album.title)").accessibilityHint(Say.playsIt)
    }
}

private struct ArtistFoot: View {
    static let side: CGFloat = 112, gap: CGFloat = 22, apart: CGFloat = 38
    @Environment(Model.self) private var model
    let words: ArtistWords

    var body: some View {
        let p = words.place, fit = max(1, Int((model.size.width - 2 * p.margin + Self.gap) / (Self.side + Self.gap)))
        if let a = words.artist {
            VStack(alignment: .leading, spacing: 0) {
                if p.popular > 0 {
                    Section(title: Say.popular)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: p.columns), spacing: 0) {
                        ForEach(model.popular(a)) { t in if let album = model.lists.byID[t.album] { SongRow(track: t, album: album) { model.play(t) } } }
                    }
                    .padding(.horizontal, -8).padding(.bottom, Self.apart)
                }
                let near = model.similar(a)
                if !near.isEmpty {
                    Section(title: Say.similarArtists)
                    HStack(alignment: .top, spacing: Self.gap) { ForEach(near.prefix(fit), id: \.name) { Face(words: words, near: $0) } }
                }
            }
            .padding(.horizontal, p.margin).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).focusEffectDisabled()
        }
    }

    private struct Face: View {
        @Environment(Model.self) private var model
        let words: ArtistWords, near: Artist.Near
        @State private var image: CGImage?
        var body: some View {
            Button { words.visit(near.name) } label: {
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
                guard let p = near.photo, let i = await model.art.load(photo: p), !Task.isCancelled else { return }
                words.faces[near.name] = i
                withAnimation(.easeOut(duration: 0.18)) { image = i }
            }
        }
    }
}

extension Model {
    /// Without a connection, only what can play.
    func popular(_ a: Artist) -> [Track] { showsPopular ? a.top.filter(canPlay) : [] }
    func similar(_ a: Artist) -> [Artist.Near] { a.similar.filter { can(.artist($0.name)) } }
}
