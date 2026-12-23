import CoreImage.CIFilterBuiltins
import UIKit

/// An artist: their picture and logo, a little about them, the songs you've played most, their albums, and similar artists.
final class ArtistPage: Page {
    let artist: String
    private var facts: Artist?, albums: [Entry] = [], open = false, settled = false, steady = false, asking: Task<Void, Never>?
    private let scene = UIView(), wash = UIImageView(), soft = UIImageView(), sharp = UIView(), small = UIImageView(), pic = UIImageView()
    private let low = Fade([0, 0, 0.13, 0.4, 0.73, 0.93, 1].map { UIColor(white: 0, alpha: $0) }, [0, 0.56, 0.66, 0.77, 0.88, 0.95, 1])
    /// The picture melts into the soft copies above and below it.
    private let melt = Fade([0, 0.1, 0.5, 0.9, 1, 1, 0.9, 0.5, 0.1, 0].map { UIColor(white: 0, alpha: $0) }, [0, 0.04, 0.1, 0.16, 0.2, 0.8, 0.84, 0.9, 0.96, 1])
    private let high = Fade([UIColor(white: 0, alpha: 0.45), UIColor(white: 0, alpha: 0)], [0, 1]), shade = Fade([.black, .black, UIColor(white: 0, alpha: 0)], [0, 0.8, 1])
    private let mark = UIView(), logo = UIImageView(), lettering = label(.round(48, .bold), lines: 2), back = UIButton(type: .system)
    private weak var words: LeadView?
    /// There's no picture to wait for, so the top is short.
    private var bare = false
    private var laid = CGSize.zero, laidTop: CGFloat = 0, hero: CGFloat = 0, markSize = CGSize.zero, from: CGFloat = 0, bio = (short: CGFloat(0), all: CGFloat(0))
    /// The picture's shape, once there is one, and where all of it is at the top of the page.
    private var aspect: CGFloat?, span = CGRect.zero, melted = CGRect.zero

    init(_ name: String, photo: UIImage? = nil) {
        artist = name
        super.init(name, deep: true, sift: Sift(Sort.allCases.filter { $0 != .artist }, first: .year, least: 4) { model.lists.albums($0, by: name) })
        if let photo { hold(photo) }
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { asking?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        list.backgroundColor = .clear
        list.register(LeadView.self, forSupplementaryViewOfKind: "lead", withReuseIdentifier: "lead")
        edge.isHidden = true
        scene.clipsToBounds = true
        scene.isUserInteractionEnabled = false
        scene.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        pic.alpha = 0
        wash.alpha = 0.6
        for v in [small, pic] { sharp.addSubview(v) }
        for v in [wash, soft, sharp, low, high] { scene.addSubview(v) }
        view.insertSubview(scene, belowSubview: list)
        shade.alpha = 0
        mark.isUserInteractionEnabled = false
        mark.isAccessibilityElement = true
        mark.accessibilityLabel = artist
        mark.accessibilityTraits = .header
        mark.layer.shadowOpacity = 0.4
        mark.layer.shadowRadius = 9
        mark.layer.shadowOffset = CGSize(width: 0, height: 2)
        logo.layer.minificationFilter = .trilinear
        lettering.text = artist
        lettering.textAlignment = .center
        lettering.isHidden = true
        for v in [logo, lettering] { mark.addSubview(v) }
        back.configuration = .glass()
        back.configuration?.image = UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        back.configuration?.cornerStyle = .capsule
        back.accessibilityLabel = "Back"
        back.addAction(UIAction { [weak self] _ in self?.navigationController?.popViewController(animated: true) }, for: .touchUpInside)
        for v in [shade, mark, back] { view.addSubview(v) }
        // Read from the top, though they're drawn over the list.
        view.accessibilityElements = [back, mark, list!]
    }

    // MARK: What it shows

    func show(_ e: [Entry]) {
        loadViewIfNeeded()
        albums = e
        // Until there's a picture, the newest cover's colours hold its place.
        wash.image = e.first?.covers.first.map { UIImage(cgImage: WashPicture.of($0, model.colours($0))) }
        let now: Artist? = try? model.engine.now("artist", ["name": artist, "ask": false])
        facts = now
        if aspect == nil, let p = now?.photo, let i = model.art.ready(photo: p) { hold(UIImage(cgImage: i)) }
        fill()
        if let now, now.known { return settle(now) }
        for v in [mark, words] { v?.alpha = 0 }
        asking = Task { [weak self, artist] in
            // A first visit waits a moment for the logo, and then goes without it.
            let late = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled, let self, !settled, let now { settle(now) }
            }
            let a: Artist? = try? await model.engine.call("artist", ["name": artist, "ask": true])
            late.cancel()
            guard let self, !settled, let a = a ?? now else { return }
            settle(a)
        }
    }

    override func fill() {
        let now = sift!.entries()
        var l = [Shelf(name: "Your most played", shape: .songs, tracks: (facts?.top ?? []).filter { model.lists.byID[$0.album] != nil && (!model.offline || model.downloads.has($0)) })]
        l.append(Shelf(name: "Albums", shape: .grid, entries: now, count: now.count, stays: sift!.isNarrow))
        l.append(Shelf(name: "Similar artists you have", shape: .faces, near: (facts?.similar ?? []).filter { model.can(.artist($0.name)) }))
        show(l)
    }

    override var bareWords: String? { nil }
    override func regather() { refill { self.fill(); self.dress() } }

    private func settle(_ a: Artist) {
        settled = true
        facts = a
        if let f = a.logo, let i = ArtStore.clear(f) { logo.image = UIImage(cgImage: i) }
        lettering.isHidden = logo.image != nil
        fill()
        bare = aspect == nil && !a.hasPicture
        let shrinks = bare && laid != .zero && !model.calm
        laid = .zero
        if shrinks { spring(0.42) { self.arrange() } } else { arrange() }
        // How tall the top is depends on the picture, so the words wait a moment for one that isn't here.
        if aspect != nil { reveal() } else { for v in [mark, words] { v?.alpha = 0 } }
        Task { [weak self] in
            let late = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { self?.reveal() }
            }
            let i = await Self.picture(a)
            late.cancel()
            guard let self else { return }
            guard let i else {
                if aspect == nil, !bare {
                    bare = true
                    if model.calm { arrange() } else { spring(0.42) { self.arrange() } }
                }
                return reveal()
            }
            pic.image = UIImage(cgImage: i)
            if aspect == nil {
                hold(pic.image!)
                sharp.alpha = 0
                soft.alpha = 0
                if revealed, !model.calm { spring(0.42) { self.arrange() } } else { arrange() }
                pic.alpha = 1
                UIView.animate(withDuration: 0.3) { self.sharp.alpha = 1; self.soft.alpha = 1 }
            } else { UIView.animate(withDuration: 0.3) { self.pic.alpha = 1 } }
            reveal()
        }
    }

    private var revealed = false
    private func reveal() {
        guard !revealed else { return }
        revealed = true
        guard mark.alpha == 0 else { return }
        UIView.animate(withDuration: 0.22) { for v in [self.mark, self.words] { v?.alpha = 1 } }
    }

    /// Something to show at once, in the shape the whole picture has.
    private func hold(_ i: UIImage) {
        small.image = i
        aspect = i.size.width / max(1, i.size.height)
    }

    /// Their photo, or a wide picture when there is none.
    private static func picture(_ a: Artist) async -> CGImage? {
        if let p = a.photo, let i = await model.art.picture(p, 1200, 1200) { return i }
        if let p = a.art, let i = await model.art.picture(p, 1200, 675) { return i }
        guard let f = a.back else { return nil }
        return await ArtStore.decode(f)
    }

    /// Comes and goes in a fade.
    var fades = false

    /// The picture fades in, soft at first, and then the words.
    func arrive() {
        let up = !model.calm
        for v in [wash, soft] { v.layer.glide("opacity", to: v.alpha, 0.3, after: 0.03, from: 0) }
        if aspect != nil { sharp.layer.glide("opacity", to: 1, 0.34, after: 0.1, from: 0) }
        // Words that are still being looked up come in by themselves.
        for (v, at, y) in [(mark, 0.12, 14), (list, 0.17, 18)] as [(UIView, Double, CGFloat)] where v.alpha > 0 {
            v.layer.glide("opacity", to: 1, 0.34, after: at, from: 0, (0.2, 0.7, 0.2, 1))
            if up { v.layer.glide("transform.translation.y", to: 0, 0.34, after: at, from: y, (0.2, 0.7, 0.2, 1)) }
        }
        back.layer.glide("opacity", to: 1, 0.2, after: 0.12, from: 0)
    }

    private func toggle() {
        guard bio.all > bio.short else { return }
        open.toggle()
        // Taller while it moves, or what ends up below the screen would vanish at once.
        list.frame.size.height = view.bounds.height + bio.all - bio.short
        steady = true
        spring(0.42) { [self] in
            words?.open = open
            relay()
        } done: { [weak self] in if let self { list.frame = view.bounds } }
        steady = false
        moved()
    }

    // MARK: Layout

    override var lead: (kind: String, height: CGFloat) {
        let b = open ? bio.all : bio.short
        return ("lead", max(1, from + markSize.height + 14 - laidTop) + LeadView.line + (b > 0 ? b + 8 : 0) + 18 + LeadView.button + 8)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if laid != view.bounds.size || laidTop != view.safeAreaInsets.top { arrange() } else { moved() }
    }

    private func arrange() {
        let s = view.bounds.size, room = s.width - 40
        guard room > 0 else { return }
        laid = s
        laidTop = view.safeAreaInsets.top
        // All of the picture shows, across the whole screen. A tall one loses its bottom, and a wide one starts under the clock.
        if let a = aspect {
            let h = s.width / a, y = h < s.width ? min(max(0, laidTop - 6), s.width - h).rounded() : 0
            span = CGRect(x: 0, y: h > s.width ? (s.width - h) * 0.22 : y, width: s.width, height: h)
            hero = (min(s.width, y + h) + (y > 4 ? 34 : 0)).rounded()
        } else { hero = bare ? laidTop + 208 : min(s.width, s.height * 0.46).rounded() }
        if let i = logo.image {
            // Every logo gets the same area, so a wide one and a tall one look the same size.
            let a = i.size.width / i.size.height, w = min((22_000 * a).squareRoot(), room * 0.9, 116 * a)
            markSize = CGSize(width: w, height: w / a)
        } else {
            // A long name goes on two lines before it gets small.
            let one = lettering.intrinsicContentSize.width
            var n = lettering.sizeThatFits(CGSize(width: one * 0.62 > room ? one * 0.62 : 9_999, height: 9_999))
            n = CGSize(width: ceil(n.width) + 1, height: ceil(n.height))
            let k = min(1, room / n.width)
            markSize = CGSize(width: n.width * k, height: n.height * k)
            lettering.transform = .identity
            lettering.frame = CGRect(origin: .zero, size: n)
            lettering.transform = CGAffineTransform(scaleX: k, y: k)
            lettering.center = CGPoint(x: markSize.width / 2, y: markSize.height / 2)
        }
        mark.bounds = CGRect(origin: .zero, size: markSize)
        logo.frame = mark.bounds
        // The logo sits across the picture's bottom edge, and everything under it is on black.
        from = bare ? laidTop + 56 : max(laidTop + 56, hero - markSize.height * 0.6).rounded()
        bio = LeadView.heights(facts?.bio ?? "", room)
        scene.bounds = CGRect(x: 0, y: 0, width: s.width, height: hero)
        low.frame = scene.bounds
        high.frame = CGRect(x: 0, y: 0, width: s.width, height: laidTop + 50)
        shade.frame = CGRect(x: 0, y: 0, width: s.width, height: laidTop + 84)
        back.frame = CGRect(x: 20, y: laidTop + 4, width: 44, height: 44)
        scenery()
        relay()
        moved()
        dress()
    }

    private func scenery() {
        wash.frame = scene.bounds
        guard aspect != nil else { return }
        // A photo that comes late fades in where it belongs, while the rest of the page makes room.
        UIView.performWithoutAnimation {
            sharp.frame = span
            for v in [small, pic] { v.frame = sharp.bounds }
            melt.frame = sharp.bounds
            sharp.mask = span.minY > 4 ? melt : nil
            soft.frame = scene.bounds
        }
        guard melted != span, let i = small.image?.cgImage else { return }
        melted = span
        soft.image = Melt.of(i, span, scene.bounds.size).map { UIImage(cgImage: $0) }
    }

    /// Scrolling carries the logo up to the back button's height, getting smaller as it goes. The picture follows at half the speed.
    private func moved() {
        guard markSize.height > 0, !steady else { return }
        let y = list.contentOffset.y + list.adjustedContentInset.top, h = markSize.height, mid = laidTop + 26
        let small = min(1, (logo.image == nil ? h > 70 ? 44 : 32 : 28) / h, (view.bounds.width - 148) / markSize.width), end = max(1, from + h / 2 - mid)
        let t = min(1, max(0, y / end)), s = t * t * (3 - 2 * t), z = 1 + (small - 1) * s
        mark.transform = CGAffineTransform(scaleX: z, y: z)
        mark.center = CGPoint(x: view.bounds.midX, y: max(mid, from + h / 2 - y))
        // Pulled down past the top, the picture grows to fill the gap.
        let grow = 1 + max(0, -y) / max(1, hero)
        scene.transform = CGAffineTransform(scaleX: grow, y: grow)
        scene.center = CGPoint(x: view.bounds.midX, y: y > 0 ? -y * (model.calm ? 1 : 0.55) : 0)
        scene.alpha = max(0, 1 - y / (end * 1.7))
        shade.alpha = min(1, max(0, (t - 0.7) * 3.4))
    }

    func scrollViewDidScroll(_ s: UIScrollView) { moved() }
    func scrollViewDidChangeAdjustedContentInset(_ s: UIScrollView) { moved() }

    // MARK: Words

    override func collectionView(_ c: UICollectionView, viewForSupplementaryElementOfKind k: String, at p: IndexPath) -> UICollectionReusableView {
        guard k == "lead" else { return super.collectionView(c, viewForSupplementaryElementOfKind: k, at: p) }
        let v = c.dequeueReusableSupplementaryView(ofKind: k, withReuseIdentifier: k, for: p) as! LeadView
        words = v
        v.alpha = revealed ? 1 : 0
        v.onBio = { [weak self] in self?.toggle() }
        v.onPlay = { [weak self] in Touch.tap(); model.start(self?.shown.compactMap(\.covers.first).map { Lists.record($0) } ?? []) }
        v.onRadio = { [weak self] in if let self { model.startRadio(artist) } }
        v.keep.show(artist)
        dress()
        return v
    }

    private func dress() {
        words?.show(facts?.facts(records: albums.count) ?? "", facts?.bio ?? "", bio, top: from + markSize.height + 14 - laidTop)
        words?.open = open
        words?.canPlay = !shown.isEmpty
    }
}

/// The page you're on fades out where it is. An artist's page fades in under it by itself, and goes in a plain fade.
final class ArtistFade: NSObject, UIViewControllerAnimatedTransitioning {
    private let push: Bool
    init(push: Bool) { self.push = push }
    func transitionDuration(using c: (any UIViewControllerContextTransitioning)?) -> TimeInterval { (push ? 0.09 : 0.18) * slow }

    func animateTransition(using c: any UIViewControllerContextTransitioning) {
        guard let was = c.view(forKey: .from), let now = c.view(forKey: .to), let page = c.viewController(forKey: .to) else { return c.completeTransition(false) }
        now.frame = c.finalFrame(for: page)
        c.containerView.insertSubview(now, belowSubview: was)
        now.layoutIfNeeded()
        if push { (page as? ArtistPage)?.arrive() }
        UIView.animate(withDuration: transitionDuration(using: c), delay: 0, options: .curveEaseOut) { was.alpha = 0 } completion: { _ in
            was.alpha = 1
            c.completeTransition(!c.transitionWasCancelled)
        }
    }
}

/// A picture's mirrored copies above and below it, very soft. It's drawn small, because blur hides the rest.
private enum Melt {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func of(_ i: CGImage, _ at: CGRect, _ size: CGSize) -> CGImage? {
        let k = 80 / size.width, w = 80, h = Int((size.height * k).rounded(.up))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        // Core Graphics counts from the bottom.
        let r = CGRect(x: 0, y: CGFloat(h) - at.maxY * k, width: CGFloat(w), height: at.height * k)
        for by in [-1.0, 0, 1] {
            c.saveGState()
            c.translateBy(x: 0, y: r.midY + by * r.height)
            c.scaleBy(x: 1, y: by == 0 ? 1 : -1)
            c.draw(i, in: CGRect(x: 0, y: -r.height / 2, width: r.width, height: r.height))
            c.restoreGState()
        }
        guard let drawn = c.makeImage() else { return nil }
        let all = CIImage(cgImage: drawn), blur = CIFilter.gaussianBlur()
        blur.inputImage = all.clampedToExtent()
        blur.radius = 4
        return blur.outputImage.flatMap { context.createCGImage($0, from: all.extent) }
    }
}

/// What's under the logo: where they're from, their bio and Play.
private final class LeadView: UICollectionReusableView {
    private let facts = label(.round(16, .medium), UIColor(white: 1, alpha: 0.9)), box = UIControl(), short = UILabel(), all = UILabel(), play = UIButton(type: .system), radio = UIButton(type: .system), split = UIView()
    let keep = RadioKeepButton()
    static var line: CGFloat { Type.tall(22, 16) }
    static var button: CGFloat { 22 + Type.tall(22, 17) }
    private var heights = (short: CGFloat(0), all: CGFloat(0)), top: CGFloat = 0
    var canPlay: Bool { get { play.isEnabled } set { play.isEnabled = newValue; radio.isEnabled = newValue } }
    var onBio: () -> Void = {}, onPlay: () -> Void = {}, onRadio: () -> Void = {}
    var open = false {
        didSet {
            short.alpha = open ? 0 : 1
            all.alpha = open ? 1 : 0
            box.accessibilityHint = heights.all > heights.short ? open ? "Shows less" : "Shows all of it" : nil
            place()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // The same words twice: two lines that end in dots, and all of them. Only the dots change as it opens.
        facts.textAlignment = .center
        facts.adjustsFontSizeToFitWidth = true
        facts.minimumScaleFactor = 0.8
        short.numberOfLines = 2
        all.numberOfLines = 0
        box.clipsToBounds = true
        box.isAccessibilityElement = true
        box.accessibilityTraits = .button
        box.addAction(UIAction { [weak self] _ in self?.onBio() }, for: .touchUpInside)
        for v in [short, all] { box.addSubview(v) }
        for (b, name, icon, back, front) in [(play, "Play", "play.fill", UIColor.white, UIColor.black), (radio, "Radio", Model.waves, .clear, .white)] {
            var c = UIButton.Configuration.filled()
            c.baseBackgroundColor = back
            c.baseForegroundColor = front
            c.cornerStyle = .capsule
            c.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            c.imagePadding = 7
            c.attributedTitle = AttributedString(name, attributes: AttributeContainer([.font: UIFont.round(17, .semibold)]))
            b.configuration = c
        }
        radio.addAction(UIAction { [weak self] _ in self?.onRadio() }, for: .touchUpInside)
        split.backgroundColor = UIColor(white: 1, alpha: 0.17)
        split.clipsToBounds = true
        for v in [radio, keep] { split.addSubview(v) }
        keep.changed = { [weak self] in if self?.window == nil { self?.place() } else { spring(0.42, 0.16) { self?.place() } } }
        play.addAction(UIAction { [weak self] _ in self?.onPlay() }, for: .touchUpInside)
        for v in [facts, box, play, split] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func style(_ t: String, _ cut: Bool = false) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4
        p.alignment = .center
        if cut { p.lineBreakMode = .byTruncatingTail }
        return NSAttributedString(string: t, attributes: [.font: UIFont.round(16), .foregroundColor: UIColor(white: 1, alpha: 0.78), .paragraphStyle: p])
    }

    static func heights(_ t: String, _ w: CGFloat) -> (short: CGFloat, all: CGFloat) {
        guard !t.isEmpty else { return (0, 0) }
        let l = UILabel()
        func high(_ n: Int) -> CGFloat {
            l.numberOfLines = n
            l.attributedText = style(t, n > 0)
            return ceil(l.sizeThatFits(CGSize(width: w, height: 99_999)).height)
        }
        return (high(2), high(0))
    }

    func show(_ f: String, _ b: String, _ h: (short: CGFloat, all: CGFloat), top t: CGFloat) {
        facts.text = f
        short.attributedText = Self.style(b, true)
        all.attributedText = Self.style(b)
        box.accessibilityLabel = b
        box.isHidden = b.isEmpty
        heights = h
        top = t
        place()
    }

    override func layoutSubviews() { super.layoutSubviews(); place() }

    private func place() {
        let w = bounds.width, h = open ? heights.all : heights.short
        facts.frame = CGRect(x: 0, y: top, width: w, height: Self.line)
        box.frame = CGRect(x: 0, y: top + Self.line + 8, width: w, height: h)
        short.frame = CGRect(x: 0, y: 0, width: w, height: heights.short)
        all.frame = CGRect(x: 0, y: 0, width: w, height: heights.all)
        // With the largest text both buttons are a little tighter, so they fit.
        let one = 50 + Type.tall(54, 17), two = 58 + Type.tall(64, 17), over = max(0, one + 10 + two + RadioKeepButton.wide - w) / 2
        let more = keep.idle ? 0 : RadioKeepButton.wide, left = (w - (one + 10 + two - 2 * over + more)) / 2
        play.frame = CGRect(x: left, y: top + Self.line + (h > 0 ? h + 8 : 0) + 18, width: one - over, height: Self.button)
        radio.frame = CGRect(x: 0, y: 0, width: two - over, height: Self.button)
        keep.frame = CGRect(x: radio.frame.maxX, y: 0, width: RadioKeepButton.wide, height: Self.button)
        keep.alpha = keep.idle ? 0 : 1
        split.frame = CGRect(x: play.frame.maxX + 10, y: play.frame.minY, width: radio.frame.width + more, height: Self.button)
        split.layer.cornerRadius = Self.button / 2
    }
}

/// One of the songs you've played most.
final class SongTile: UICollectionViewCell {
    static var high: CGFloat { 18 + Type.tall(21, 16) + Type.tall(19, 14) }
    let cover = CoverView()
    private let title = label(.round(16, .medium)), album = label(.round(14), grey), time = label(.digits(15), grey), mark = SongMark(), heart = LikeMark()

    override init(frame: CGRect) {
        super.init(frame: frame)
        mark.colour = grey
        heart.colour = grey
        mark.changed = { [weak self] in self?.setNeedsLayout() }
        heart.changed = { [weak self] in self?.setNeedsLayout() }
        for v in [cover, title, album, time, mark, heart] { contentView.addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = "Plays it"
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { spring(0.2) { self.contentView.alpha = self.isHighlighted ? 0.6 : 1 } } } }

    /// `alone` is among songs from anywhere, all of them downloads.
    func show(_ t: Track, alone: Bool = false) {
        let a = model.lists.byID[t.album]
        cover.show(a)
        title.text = t.title
        album.text = alone ? t.artist ?? a?.artist : a?.title
        time.text = alone ? clock(Double(t.ms) / 1000) : nil
        mark.saysHere = !alone
        mark.track = t
        heart.track = t
        accessibilityLabel = [t.title, album.text ?? ""].joined(separator: ", ")
        setNeedsLayout()
    }
    override var accessibilityValue: String? { get { [heart.isHidden ? nil : "Liked", mark.words].compactMap(\.self).joined(separator: ", ") } set {} }

    override func layoutSubviews() {
        super.layoutSubviews()
        let end = contentView.bounds.width, tw = time.text == nil ? 0 : time.intrinsicContentSize.width, most = end - (tw > 0 ? tw + 10 : 0), all = most - (heart.isHidden ? 0 : LikeMark.side + 8), w = all - (mark.isHidden ? 0 : SongMark.side + 12), one = Type.tall(21, 16)
        heart.center = CGPoint(x: most - LikeMark.side / 2, y: contentView.bounds.midY)
        mark.center = CGPoint(x: all - SongMark.side / 2, y: contentView.bounds.midY)
        time.frame = CGRect(x: end - tw, y: 0, width: tw, height: contentView.bounds.height)
        cover.frame = CGRect(x: 0, y: (contentView.bounds.height - 44) / 2, width: 44, height: 44)
        title.frame = CGRect(x: 58, y: 9, width: w - 58, height: one)
        album.frame = CGRect(x: 58, y: 9 + one, width: w - 58, height: Type.tall(19, 14))
    }
}

/// A similar artist.
final class FaceCell: UICollectionViewCell {
    static var side: CGFloat { Type.isLarge ? 140 : 104 }
    static var high: CGFloat { side + 12 + Type.tall(18, 14) * (Type.isLarge ? 2 : 1) }
    let face = UIImageView()
    private let letter = label(.round(38, .bold), grey), name = label(.round(14, .medium))
    private var loading: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        face.contentMode = .scaleAspectFill
        face.clipsToBounds = true
        face.layer.cornerRadius = Self.side / 2
        name.numberOfLines = Type.isLarge ? 2 : 1
        for l in [letter, name] { l.textAlignment = .center }
        face.addSubview(letter)
        for v in [face, name] { contentView.addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }


    func show(_ a: Artist.Near) {
        loading?.cancel()
        face.image = nil
        face.backgroundColor = UIColor(white: 0.17, alpha: 1)
        name.text = a.name
        accessibilityLabel = a.name
        letter.text = a.photo == nil ? String(a.name.prefix(1)) : ""
        guard let p = a.photo else { return }
        loading = Task { [weak self] in
            guard let i = await model.art.load(photo: p), !Task.isCancelled, let self else { return }
            UIView.transition(with: face, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.face.image = UIImage(cgImage: i); self.face.backgroundColor = nil }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        face.frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        letter.frame = face.bounds
        name.frame = CGRect(x: 0, y: Self.side + 8, width: Self.side, height: min(Self.high - Self.side - 12, name.sizeThatFits(CGSize(width: Self.side, height: 400)).height.rounded(.up)))
    }
}
