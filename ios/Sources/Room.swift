import SwiftUI

/// What Room is showing.
@Observable final class RoomState {
    var record: Record
    var tracks: [Track] = []
    /// The album whose cover and colours fill Room. In a playlist it changes with the song.
    var face: Album?
    /// The song Play starts with.
    var pick = 0
    var here: Bool { model.player.song?.record == record }
    init(_ r: Record) { record = r }
}

/// One record in its cover's colours. The cover fills the top of the screen, under the clock, and shrinks into the corner as the songs come up.
final class RoomController: UIViewController, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate {
    private let state: RoomState
    private weak var page: Page?
    private var fromBar: Bool
    private let washes = UIView(), songs = UIView(), list = UITableView(frame: .zero, style: .plain), box = UIView(), grab = UIButton(type: .custom)
    private let name = label(.round(28, .bold), lines: 2), who = UIButton(type: .custom), whoLabel = label(.round(18))
    private let veil = Fade([.clear, .black, .black, .clear], [0, 0.1, 0.8, 1])
    private var controls: UIHostingController<Controls>!
    private let swipe = UIPanGestureRecognizer()
    private var front: Front?, coming: Front?, comingTo: Record?, way = 0
    private var titleHeight: CGFloat = 34, travel: CGFloat = 1, laid = CGSize.zero, laidTop: CGFloat = 0

    /// A cover and the colours behind it.
    private struct Front { let album: Album, art: Slab, wash: Wash }

    init(model: Model, record r: Record, page: Page?, fromBar: Bool) {
        state = RoomState(r)
        self.page = page
        self.fromBar = fromBar
        super.init(nibName: nil, bundle: nil)
        // Before the transition, which loads the view.
        read()
        modalPresentationStyle = .fullScreen
        modalPresentationCapturesStatusBarAppearance = true
        let o = UIViewController.Transition.ZoomOptions()
        o.alignmentRectProvider = { [weak self] _ in self.map { $0.place($0.now).cover } }
        o.interactiveDismissShouldBegin = { [weak self] c in
            guard let self, c.willBegin else { return false }
            return swipe.state != .changed && (list.contentOffset.y <= 0 || c.location.y < 130) && !inTime(c.location)
        }
        preferredTransition = .zoom(options: o) { [weak self] _ in self?.source }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The cover in the page or the small player that this one goes back to.
    private var source: UIView? {
        if fromBar, state.here { return model.barCover }
        return page?.cover(state.record) ?? (state.here ? model.barCover : nil)
    }

    private func read() {
        let r = state.record
        state.tracks = model.songs(r)
        let s = model.player.song
        state.pick = state.here ? s!.index : min(r.start, max(0, state.tracks.count - 1))
        state.face = state.here ? s!.album : state.tracks[safe: state.pick].flatMap { model.lists.byID[$0.album] } ?? r.albums.first.flatMap { model.lists.byID[$0] }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        list.backgroundColor = .clear
        list.separatorStyle = .none
        list.showsVerticalScrollIndicator = false
        list.rowHeight = 46
        list.contentInsetAdjustmentBehavior = .never
        list.dataSource = self
        list.delegate = self
        list.register(SongCell.self, forCellReuseIdentifier: "song")
        songs.addSubview(list)
        songs.mask = veil
        for v in [name, whoLabel, box] { v.layer.anchorPoint = .zero }
        who.addSubview(whoLabel)
        who.addAction(UIAction { [weak self] _ in if let a = self?.state.record.artist { model.openArtist(a) } }, for: .touchUpInside)
        grab.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        grab.accessibilityLabel = "Close"
        let pill = UIView(frame: CGRect(x: 32, y: 20, width: 36, height: 5))
        pill.layer.cornerRadius = 2.5
        pill.isUserInteractionEnabled = false
        pill.tag = 1
        grab.addSubview(pill)
        name.accessibilityTraits = .header
        controls = UIHostingController(rootView: Controls(state: state, leave: { [weak self] in self?.showPlaying() }))
        controls.view.backgroundColor = .clear
        controls.safeAreaRegions = []
        for v in [washes, songs, name, who, box, grab] { view.addSubview(v) }
        addChild(controls)
        view.addSubview(controls.view)
        controls.didMove(toParent: self)
        // Dragging anywhere scrolls the songs, the cover included.
        view.addGestureRecognizer(list.panGestureRecognizer)
        swipe.addTarget(self, action: #selector(swiped))
        swipe.delegate = self
        view.addGestureRecognizer(swipe)
        if let a = state.face { front = make(a) }
        fill()
    }

    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); Frames.watch("room opens") }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); Frames.watch("room closes") }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if isBeingDismissed || presentingViewController == nil { model.closed() } }
    override func accessibilityPerformEscape() -> Bool { dismiss(animated: true); return true }

    private var tone: Colours { state.face.map { model.colours($0) } ?? .plain }
    /// Whether what's behind the clock is light: the cover, or the colours once it has shrunk.
    private var bright: Bool { now < 0.35 ? front?.art.bright ?? false : tone.tone == "light" }
    private var wasBright: Bool?
    override var preferredStatusBarStyle: UIStatusBarStyle { bright ? .darkContent : .lightContent }

    private func topInk() {
        guard bright != wasBright else { return }
        wasBright = bright
        grab.viewWithTag(1)?.backgroundColor = (bright ? UIColor.black : .white).withAlphaComponent(0.8)
        UIView.animate(withDuration: 0.2, delay: 0, options: .allowUserInteraction) { self.setNeedsStatusBarAppearanceUpdate() }
    }

    /// The player's state reaches the songs from here.
    override func updateProperties() {
        super.updateProperties()
        _ = (state.pick, state.here, model.player.playing)
        for c in list.visibleCells { if let p = list.indexPath(for: c) { dress(c as! SongCell, p.row) } }
    }

    // MARK: Places

    private var big: CGFloat { view.bounds.width }
    private var wide: CGFloat { view.bounds.width - 40 }
    /// How far the cover has shrunk.
    private var now: CGFloat { min(1, max(0, list.contentOffset.y / travel)) }
    private var top: CGFloat { max(view.safeAreaInsets.top, 20) + 10 }
    private var head: CGFloat { big + 16 + titleHeight + 36 }

    /// Where the cover and words are once the songs have been scrolled this far, from 0 to 1.
    private func place(_ t: CGFloat) -> (cover: CGRect, name: CGPoint, nameScale: CGFloat, who: CGPoint, whoScale: CGFloat) {
        func cl(_ x: CGFloat) -> CGFloat { min(1, max(0, x)) }
        func ease(_ x: CGFloat) -> CGFloat { x * x * (3 - 2 * x) }
        func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
        let u = cl(t / 0.7), side = lerp(big, 60, u), k = lerp(1, 0.62, u), w = lerp(1, 0.83, u)
        // The words stay under the cover while it shrinks, then step round its corner.
        let x = lerp(20, 94, ease(cl((t - 0.66) / 0.2))), h = titleHeight * 0.62 + 18
        let up = top * u, y = lerp(up + side + 16 - 6 * u, top + (60 - h) / 2, ease(cl((t - 0.8) / 0.2)))
        return (CGRect(x: 20 * u, y: up, width: side, height: side), CGPoint(x: x, y: y), k, CGPoint(x: x, y: y + titleHeight * k + 3 * (1 - u)), w)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let s = view.bounds.size
        guard s != laid || top != laidTop else { return }
        laid = s
        laidTop = top
        measure()
        washes.frame = view.bounds
        songs.frame = view.bounds
        list.frame = songs.bounds
        veil.frame = songs.bounds
        box.bounds = CGRect(x: 0, y: 0, width: big, height: big)
        for v in box.subviews { v.bounds = box.bounds; v.center = CGPoint(x: big / 2, y: big / 2) }
        for v in washes.subviews { v.frame = washes.bounds }
        grab.frame = CGRect(x: s.width / 2 - 50, y: top - 38, width: 100, height: 36)
        controls.view.frame = CGRect(x: 0, y: s.height - 188, width: s.width, height: 188)
        lay()
    }

    private func measure() {
        guard view.bounds.width > 0 else { return }
        titleHeight = ceil(name.sizeThatFits(CGSize(width: wide, height: 80)).height)
        name.bounds = CGRect(x: 0, y: 0, width: wide, height: titleHeight)
        whoLabel.bounds = CGRect(x: 0, y: 0, width: min(wide, whoLabel.intrinsicContentSize.width + 2), height: 24)
        // The first song ends up 18 under the small cover.
        travel = head - top - 78
        // The spacer is a header view, so the top of the scroll is always 0.
        let h = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: head))
        if list.tableHeaderView?.frame.height != head { list.tableHeaderView = h }
        let rows = CGFloat(state.tracks.count) * 46, space = view.bounds.height - head - 215
        list.contentInset.bottom = rows <= space ? 0 : max(215, view.bounds.height + travel - head - rows)
        list.isScrollEnabled = rows > space
    }

    private func lay() {
        let p = place(now), k = p.cover.width / max(1, big)
        box.layer.position = p.cover.origin
        box.transform = CGAffineTransform(scaleX: k, y: k)
        for v in box.subviews { (v as? Slab)?.shrink(min(1, now / 0.7), k) }
        topInk()
        name.layer.position = p.name
        name.transform = CGAffineTransform(scaleX: p.nameScale, y: p.nameScale)
        who.frame = CGRect(x: p.who.x, y: p.who.y - 8, width: whoLabel.bounds.width * p.whoScale, height: 40)
        whoLabel.layer.position = CGPoint(x: 0, y: 8)
        whoLabel.transform = CGAffineTransform(scaleX: p.whoScale, y: p.whoScale)
        // Songs fade away just under the cover and words, and above the controls.
        let a = max(p.cover.maxY, p.who.y + 24 * p.whoScale) + 8, h = max(1, view.bounds.height)
        quietly { veil.gradient.locations = [a / h, (a + 22) / h, (h - 240) / h, (h - 205) / h].map { NSNumber(value: $0) } }
    }

    func scrollViewDidScroll(_ s: UIScrollView) { lay() }

    /// It stops with the cover big or small, never in between.
    func scrollViewWillEndDragging(_ s: UIScrollView, withVelocity v: CGPoint, targetContentOffset t: UnsafeMutablePointer<CGPoint>) {
        if t.pointee.y > 0, t.pointee.y < travel { t.pointee.y = v.y == 0 ? (t.pointee.y > travel / 2 ? travel : 0) : v.y > 0 ? travel : 0 }
    }

    /// The time bar has its own dragging.
    private func inTime(_ p: CGPoint) -> Bool { let y = view.bounds.height - p.y; return y > 95 && y < 150 }

    // MARK: Words

    private func fill() {
        let r = state.record, c = tone, ink = UIColor(c.ink)
        name.text = r.title
        let year = r.kind == .album ? state.face?.year : nil
        whoLabel.text = (r.artist ?? r.line) + (year.map { ", \($0)" } ?? "")
        who.isEnabled = r.artist != nil
        who.accessibilityLabel = whoLabel.text
        name.textColor = ink
        whoLabel.textColor = UIColor(c.dim)
        list.reloadData()
        topInk()
    }

    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { state.tracks.count }

    func tableView(_ t: UITableView, cellForRowAt p: IndexPath) -> UITableViewCell {
        let c = t.dequeueReusableCell(withIdentifier: "song", for: p) as! SongCell
        dress(c, p.row)
        return c
    }

    private func dress(_ c: SongCell, _ i: Int) {
        guard let t = state.tracks[safe: i] else { return }
        c.show(t, i + 1, on: i == state.pick, here: state.here, playing: model.player.playing, tone)
    }

    func tableView(_ t: UITableView, didSelectRowAt p: IndexPath) {
        t.deselectRow(at: p, animated: false)
        if state.here, state.pick == p.row { return model.toggle() }
        model.begin([state.record], at: p.row)
    }

    // MARK: Changing records

    private func make(_ a: Album) -> Front {
        let s = Slab(), w = Wash(a)
        s.cover.show(a, sharp: true)
        w.frame = washes.bounds
        washes.addSubview(w)
        s.bounds = box.bounds
        s.center = CGPoint(x: big / 2, y: big / 2)
        s.shrink(min(1, now / 0.7), max(0.01, box.transform.a))
        s.cover.arrived = { [weak self] in self?.topInk() }
        box.addSubview(s)
        return Front(album: a, art: s, wash: w)
    }

    /// How far apart two covers are, in the cover's own scale.
    private var step: CGFloat { view.bounds.width / max(0.01, box.transform.a) }

    private func bring(_ a: Album, _ d: Int) {
        let n = make(a)
        coming = n
        way = d
        shift(0)
    }

    /// From 0, this cover, to 1, the next one.
    private func shift(_ p: CGFloat) {
        let x = big / 2, d = CGFloat(way)
        front?.art.center.x = x - d * p * step
        coming?.art.center.x = x + d * (1 - p) * step
        coming?.wash.sweep(p, way)
    }

    private func finish(_ on: Bool, speed: CGFloat = 0) {
        guard let c = coming else { return }
        let old = on ? front : c
        if on { front = c; topInk() }
        coming = nil
        let x = big / 2, d = CGFloat(way), way = way, gap = step
        let done = { (_: Void) in old?.art.removeFromSuperview(); old?.wash.removeFromSuperview() }
        if model.calm {
            c.art.center.x = x
            c.wash.sweep(1, way)
            if on { c.art.alpha = 0; c.wash.alpha = 0 }
            UIView.animate(withDuration: 0.16) { c.art.alpha = on ? 1 : 0; c.wash.alpha = on ? 1 : 0 } completion: { _ in done(()) }
            return
        }
        spring(0.34) {
            old?.art.center.x = x + (on ? -d : d) * gap
            (on ? c : self.front)?.art.center.x = x
        }
        // The colours take a little longer than the cover to arrive.
        UIView.animate(withDuration: (on ? 0.55 : 0.3) * slow, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { c.wash.sweep(on ? 1 : 0, way) } completion: { _ in
            if on { c.wash.mask = nil }
            done(())
        }
    }

    /// Another album's cover and colours, for a song elsewhere in a playlist or the next record.
    private func change(to a: Album, _ d: Int) {
        guard a != front?.album else { return }
        if coming != nil { finish(false) }
        bring(a, d)
        finish(true)
    }

    private func go(to r: Record, _ d: Int, brought: Bool = false) {
        state.record = r
        read()
        if !brought, let a = state.face { change(to: a, d) }
        fromBar = fromBar && state.here
        view.layoutIfNeeded()
        // The scroll goes back up unless only the small cover was showing.
        let y = min(list.contentOffset.y, travel)
        UIView.transition(with: songs, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction], animations: nil)
        for v in [name, who] { UIView.transition(with: v, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction], animations: nil) }
        fill()
        measure()
        list.layoutIfNeeded()
        list.contentOffset.y = list.isScrollEnabled ? y : 0
        lay()
    }

    /// The player moved to another song.
    func follow(from was: Record?) {
        guard let s = model.player.song else { return }
        let d = model.player.forward ? 1 : -1
        if s.record == state.record {
            state.pick = s.index
            if s.album != state.face { state.face = s.album; change(to: s.album, d); fill() }
        } else if was == state.record {
            // Room was on the last record, so it goes along to the next one.
            go(to: s.record, d)
        }
    }

    private func showPlaying() {
        guard let r = model.player.song?.record else { return }
        fromBar = true
        go(to: r, 1)
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === swipe else { return true }
        let v = swipe.velocity(in: view), p = swipe.location(in: view)
        // The very edge is for going back.
        return abs(v.x) > abs(v.y) * 1.2 && p.x > 24 && box.frame.insetBy(dx: -20, dy: -10).contains(p)
    }

    @objc private func swiped() {
        let x = swipe.translation(in: view).x, d = x < 0 ? 1 : -1
        switch swipe.state {
        case .began, .changed:
            if d != way || (coming == nil && comingTo == nil) {
                coming?.art.removeFromSuperview()
                coming?.wash.removeFromSuperview()
                coming = nil
                way = d
                comingTo = page?.beside(state.record, d)
                if let r = comingTo, let a = (model.player.song?.record == r ? model.player.song?.album : nil) ?? model.songs(r)[safe: r.start].flatMap({ model.lists.byID[$0.album] }) ?? r.albums.first.flatMap({ model.lists.byID[$0] }) { bring(a, d) } else { comingTo = nil }
            }
            if coming == nil { front?.art.center.x = big / 2 + x * 0.25 / box.transform.a } else { shift(min(1, abs(x) / view.bounds.width)) }
        default:
            let v = swipe.velocity(in: view).x, far = abs(x + v * 0.15) > view.bounds.width * 0.4 && (v == 0 || (v < 0) == (d == 1) || abs(v) < 80)
            if let r = comingTo, coming != nil, far, swipe.state == .ended {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Frames.watch("next record")
                finish(true)
                go(to: r, d, brought: true)
            } else if coming != nil { finish(false) } else { spring(0.4, 0.1) { self.front?.art.center.x = self.big / 2 } }
            comingTo = nil
            way = 0
        }
    }
}

/// Room's cover, with its shadow. A little shade at the top keeps the clock readable.
private final class Slab: UIView {
    let cover = CoverView()
    private let shade = CAGradientLayer()
    private var corner: CGFloat = 0
    private var seen: (CGImage, Bool)?

    init() {
        super.init(frame: .zero)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.34
        layer.shadowRadius = 22
        layer.shadowOffset = CGSize(width: 0, height: 18)
        addSubview(cover)
        cover.layer.addSublayer(shade)
        isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Whether the strip behind the clock is light.
    var bright: Bool {
        guard let i = cover.image?.cgImage else { return false }
        if let seen, seen.0 === i { return seen.1 }
        var p = [UInt8](repeating: 0, count: 4)
        let strip = i.cropping(to: CGRect(x: 0, y: i.height / 16, width: i.width, height: max(1, i.height / 18)))
        if let strip, let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            c.interpolationQuality = .medium
            c.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let light = 0.3 * Double(p[0]) + 0.59 * Double(p[1]) + 0.11 * Double(p[2]) > 150
        seen = (i, light)
        let c: UIColor = light ? .white : .black
        quietly { shade.colors = [c.withAlphaComponent(0.55).cgColor, c.withAlphaComponent(0.35).cgColor, c.withAlphaComponent(0).cgColor] }
        return light
    }

    /// `u` goes from 0, filling the top of the screen, to 1, small in the corner. `k` is how much smaller it's drawn.
    func shrink(_ u: CGFloat, _ k: CGFloat) {
        corner = coverCorner * u / k
        cover.layer.cornerRadius = corner
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: corner).cgPath
        _ = bright
        quietly { shade.opacity = Float(1 - min(1, u * 2)) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        cover.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: corner).cgPath
        quietly { shade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 110) }
    }
}

/// A record's colours, filling the screen. They sweep in from the side.
private final class Wash: UIImageView {
    private var veil: Fade?

    init(_ a: Album) { super.init(image: UIImage(cgImage: WashPicture.of(a, model.colours(a)))) }
    required init?(coder: NSCoder) { fatalError() }

    /// `p` is how much of it shows. `way` is 1 when it comes from the right.
    func sweep(_ p: CGFloat, _ way: Int) {
        if veil == nil {
            veil = way > 0 ? Fade([.clear, .black], [0, 0.33], across: true) : Fade([.black, .clear], [0.67, 1], across: true)
            mask = veil
        }
        let w = bounds.width
        veil?.frame = CGRect(x: way > 0 ? w * (1 - 1.5 * p) : w * (1.5 * p - 1.5), y: 0, width: w * 1.5, height: bounds.height)
    }
}

/// A song in Room.
final class SongCell: UITableViewCell {
    private let number = label(.digits(17), .white), title = label(.round(17)), time = label(.digits(15)), bars = Bars()

    override init(style: CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        number.textAlignment = .right
        time.textAlignment = .right
        for v in [number, title, time, bars] { contentView.addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ t: Track, _ n: Int, on: Bool, here: Bool, playing: Bool, _ c: Colours) {
        let ink = UIColor(on ? c.ink : c.dim)
        number.text = String(n)
        title.text = t.artist.map { "\(t.title), \($0)" } ?? t.title
        time.text = clock(Double(t.ms) / 1000)
        title.font = .round(17, on ? .semibold : .regular)
        for l in [number, title, time] { l.textColor = ink }
        bars.colour = ink
        bars.isHidden = !(on && here)
        number.isHidden = on && here
        bars.moving = on && here && playing
        accessibilityLabel = "\(n), \(title.text!), \(time.text!)"
        accessibilityTraits = on ? [.button, .selected] : .button
    }

    override func setHighlighted(_ h: Bool, animated: Bool) { contentView.alpha = h ? 0.6 : 1 }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width, h = contentView.bounds.height
        number.frame = CGRect(x: 20, y: 0, width: 24, height: h)
        bars.frame.origin = CGPoint(x: 27, y: (h - 16) / 2)
        time.frame = CGRect(x: w - 80, y: 0, width: 60, height: h)
        title.frame = CGRect(x: 56, y: 0, width: w - 56 - 84, height: h)
    }
}
