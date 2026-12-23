import UIKit

/// An artist: their picture and logo, a little about them, the songs you've played most, their albums, and similar artists.
final class ArtistPage: Page {
    let artist: String
    private var facts: Artist?, albums: [Entry] = [], open = false, settled = false, steady = false, asking: Task<Void, Never>?
    private let scene = UIView(), soft = UIImageView(), pic = UIImageView(), low = Fade([0, 0, 0.2, 0.6, 0.87, 1].map { UIColor(white: 0, alpha: $0) }, [0, 0.42, 0.62, 0.78, 0.9, 1])
    private let high = Fade([UIColor(white: 0, alpha: 0.45), UIColor(white: 0, alpha: 0)], [0, 1]), shade = Fade([.black, .black, UIColor(white: 0, alpha: 0)], [0, 0.8, 1])
    private let mark = UIView(), logo = UIImageView(), lettering = label(.round(48, .bold), lines: 2), back = UIButton(type: .system)
    private weak var words: LeadView?
    private var laid = CGSize.zero, laidTop: CGFloat = 0, hero: CGFloat = 0, markSize = CGSize.zero, from: CGFloat = 0, bio = (short: CGFloat(0), all: CGFloat(0)), focus: CGFloat = 0.22
    /// The round photo this page opened from, if there was one.
    private let photo: UIImage?

    init(_ name: String, photo: UIImage? = nil) {
        artist = name
        self.photo = photo
        super.init(name, deep: true, sift: Sift(Sort.allCases.filter { $0 != .artist }, first: .year, least: 4) { model.lists.albums($0, hidesSingles: $1, by: name) })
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
        pic.contentMode = .scaleToFill
        pic.alpha = 0
        soft.contentMode = .scaleToFill
        for v in [soft, pic, low, high] { scene.addSubview(v) }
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
        // Until the picture is here, that photo or the newest cover's colours hold its place.
        soft.image = photo ?? e.first?.covers.first.map { UIImage(cgImage: WashPicture.of($0, model.colours($0))) }
        soft.alpha = photo == nil ? 0.6 : 1
        let now: Artist? = try? model.engine.now("artist", ["name": artist, "ask": false])
        facts = now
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
        let waited = mark.alpha == 0
        settled = true
        facts = a
        if let f = a.logo, let i = ArtStore.clear(f) { logo.image = UIImage(cgImage: i) }
        lettering.isHidden = logo.image != nil
        fill()
        laid = .zero
        arrange()
        if waited { UIView.animate(withDuration: 0.22) { for v in [self.mark, self.words] { v?.alpha = 1 } } }
        Task { [weak self] in
            guard let (i, kind) = await Self.picture(a, newest: self?.albums.first?.covers.first), let self else { return }
            pic.image = UIImage(cgImage: i)
            focus = kind == .wash ? 0.5 : 0.22
            scenery()
            UIView.animate(withDuration: 0.3) { self.pic.alpha = kind == .wash ? 0.6 : 1; if kind == .wash { self.soft.alpha = 0 } } completion: { _ in self.soft.isHidden = true }
        }
    }

    /// The top of a phone is nearly square, so their photo comes before a wide picture, which would lose its sides.
    private static func picture(_ a: Artist, newest: Album?) async -> (CGImage, Backdrop.Kind)? {
        if let p = a.photo, let i = await model.art.picture(p, 1200, 1200) { return (i, .side) }
        return await model.art.backdrop(a, newest: newest, newest.map(model.colours) ?? .plain).map { ($0.image, $0.kind) }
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
        hero = min(s.width, s.height * 0.46).rounded()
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
        from = max(laidTop + 56, hero - markSize.height * 0.6).rounded()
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
        let box = scene.bounds.size
        for (v, up) in [(soft, photo == nil ? 0.5 : 0.22), (pic, focus)] {
            guard let i = v.image else { continue }
            let a = i.size.width / i.size.height, w = max(box.width, box.height * a), h = w / a
            // Faces are mostly near the top, so more is cut from the bottom.
            v.frame = CGRect(x: (box.width - w) / 2, y: (box.height - h) * up, width: w, height: h)
        }
    }

    /// Scrolling carries the logo up beside the back button, getting smaller as it goes. The picture follows at half the speed.
    private func moved() {
        guard markSize.height > 0, !steady else { return }
        let y = list.contentOffset.y + list.adjustedContentInset.top, h = markSize.height, mid = laidTop + 26
        let small = min(1, (logo.image == nil ? h > 70 ? 44 : 32 : 28) / h, (view.bounds.width - 100) / markSize.width), end = max(1, from + h / 2 - mid)
        let t = min(1, max(0, y / end)), s = t * t * (3 - 2 * t), z = 1 + (small - 1) * s
        mark.transform = CGAffineTransform(scaleX: z, y: z)
        mark.center = CGPoint(x: 20 + 56 * s + markSize.width * z / 2, y: max(mid, from + h / 2 - y))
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
        v.alpha = settled ? 1 : 0
        v.onBio = { [weak self] in self?.toggle() }
        v.onPlay = { [weak self] in Touch.tap(); model.start(self?.shown.compactMap(\.covers.first).map { Lists.record($0) } ?? []) }
        dress()
        return v
    }

    private func dress() {
        words?.show(facts?.facts(records: albums.count) ?? "", facts?.bio ?? "", bio, top: from + markSize.height + 14 - laidTop)
        words?.open = open
        words?.canPlay = !shown.isEmpty
    }
}

/// What's under the logo: where they're from, their bio and Play.
private final class LeadView: UICollectionReusableView {
    private let facts = label(.round(16, .medium), UIColor(white: 1, alpha: 0.9)), box = UIControl(), short = UILabel(), all = UILabel(), play = UIButton(type: .system)
    static var line: CGFloat { Type.tall(22, 16) }
    static var button: CGFloat { 22 + Type.tall(22, 17) }
    private var heights = (short: CGFloat(0), all: CGFloat(0)), top: CGFloat = 0
    var canPlay: Bool { get { play.isEnabled } set { play.isEnabled = newValue } }
    var onBio: () -> Void = {}, onPlay: () -> Void = {}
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
        facts.adjustsFontSizeToFitWidth = true
        facts.minimumScaleFactor = 0.8
        short.numberOfLines = 2
        all.numberOfLines = 0
        box.clipsToBounds = true
        box.isAccessibilityElement = true
        box.accessibilityTraits = .button
        box.addAction(UIAction { [weak self] _ in self?.onBio() }, for: .touchUpInside)
        for v in [short, all] { box.addSubview(v) }
        play.configuration = .filled()
        play.configuration?.baseBackgroundColor = .white
        play.configuration?.baseForegroundColor = .black
        play.configuration?.cornerStyle = .capsule
        play.configuration?.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        play.configuration?.imagePadding = 7
        play.configuration?.attributedTitle = AttributedString("Play", attributes: AttributeContainer([.font: UIFont.round(17, .semibold)]))
        play.addAction(UIAction { [weak self] _ in self?.onPlay() }, for: .touchUpInside)
        for v in [facts, box, play] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func style(_ t: String, _ cut: Bool = false) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4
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
        play.frame = CGRect(x: 0, y: top + Self.line + (h > 0 ? h + 8 : 0) + 18, width: 50 + Type.tall(54, 17), height: Self.button)
    }
}

/// One of the songs you've played most.
final class SongTile: UICollectionViewCell {
    static var high: CGFloat { 18 + Type.tall(21, 16) + Type.tall(19, 14) }
    let cover = CoverView()
    private let title = label(.round(16, .medium)), album = label(.round(14), grey), time = label(.digits(15), grey), mark = SongMark()

    override init(frame: CGRect) {
        super.init(frame: frame)
        mark.colour = grey
        mark.changed = { [weak self] in self?.setNeedsLayout() }
        for v in [cover, title, album, time, mark] { contentView.addSubview(v) }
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
        accessibilityLabel = [t.title, album.text ?? ""].joined(separator: ", ")
        setNeedsLayout()
    }
    override var accessibilityValue: String? { get { mark.words } set {} }

    override func layoutSubviews() {
        super.layoutSubviews()
        let end = contentView.bounds.width, tw = time.text == nil ? 0 : time.intrinsicContentSize.width, all = end - (tw > 0 ? tw + 10 : 0), w = all - (mark.isHidden ? 0 : SongMark.side + 12), one = Type.tall(21, 16)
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
            guard let i = await model.art.picture(p, 320, 320), !Task.isCancelled, let self else { return }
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
