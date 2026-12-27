import SwiftUI

@Observable final class RoomState {
    var record: Record
    var tracks: [Track] = []
    /// The album whose colours fill Room. In a playlist they change with the song, and the picture stays.
    var face: Album?
    var pick = 0
    /// Where the song starts, when it was left partway.
    var from: Double { pick == record.start ? record.from : 0 }
    var here: Bool { model.player.song?.record == record }
    /// The queue is open, so the controls belong to what's playing.
    var queue = false
    /// The queue is open as a card, with nothing in it. Room stays as it was.
    var card = false
    var added: Int?
    init(_ r: Record) { record = r }
}

/// One record in its cover's colours. The cover shrinks into the corner as the songs come up.
final class RoomController: UIViewController, UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate {
    private let state: RoomState
    var record: Record { state.record }
    private weak var page: (any Covers)?
    private var fromBar: Bool
    private let washes = UIView(), songs = Songs(), list = UITableView(frame: .zero, style: .plain), box = UIView(), grab = UIButton(type: .custom)
    private let name = label(.round(28, .bold), lines: 2), who = UIButton(type: .custom), whoLabel = label(.round(18)), keep = KeepButton(), dots = UIButton(type: .system), day = label(.round(15))
    private var arriving: Set<String> = []
    /// The record as a whole isn't downloaded, so each song says whether it is.
    private var apart = false
    private let veil = Fade([.clear, .black, .black, .clear], [0, 0.1, 0.8, 1])
    private var controls: UIHostingController<Controls>!
    private let shade = UIView()
    private var clear = false { didSet { if clear != oldValue { setNeedsStatusBarAppearanceUpdate() } } }
    private let swipe = UIPanGestureRecognizer(), pull = UIPanGestureRecognizer(), queue = QueueView(), foot = Foot()
    private var front: Front?, coming: Front?, comingTo: Record?, way = 0
    /// The space at the top when a drag began. It would shrink as the page moves down.
    private var held: CGFloat?
    private var titleHeight: CGFloat = 34, travel: CGFloat = 1, laid = CGSize.zero, laidTop: CGFloat = 0
    private var long = false

    private struct Front { let album: Album, art: Slab, wash: Wash }
    private func picture(_ a: Album) -> [Album] { model.picture(state.record, a) }

    init(model: Model, record r: Record, page: (any Covers)?, fromBar: Bool) {
        state = RoomState(r)
        self.page = page
        self.fromBar = fromBar
        super.init(nibName: nil, bundle: nil)
        read()
        // The page stays on screen underneath, to be seen as this is dragged away.
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
        let o = UIViewController.Transition.ZoomOptions()
        // Paused, the cover is a little smaller, and that's the one that lands on its tile.
        o.alignmentRectProvider = { [weak self] _ in
            guard let self else { return nil }
            let r = place(now).cover, k = state.here && !model.player.playing ? (1 - Slab.rested) / 2 : 0
            return r.insetBy(dx: r.width * k, dy: r.height * k)
        }
        o.interactiveDismissShouldBegin = { [weak self] c in
            guard let self, c.willBegin, !queue.open else { return false }
            // Dragging down is ours, further below.
            return abs(c.velocity.dx) > abs(c.velocity.dy) && canPull(c.location)
        }
        preferredTransition = model.calm ? .crossDissolve : .zoom(options: o) { [weak self] _ in self?.source }
    }
    required init?(coder: NSCoder) { fatalError() }

    private var source: UIView? {
        if fromBar, state.here { return model.barCover }
        return page?.cover(state.record) ?? (state.here ? model.barCover : nil)
    }

    private func read() {
        let r = state.record
        state.tracks = model.songs(r)
        let s = model.player.song
        state.pick = state.here ? model.row(s!, in: state.tracks) : min(r.start, max(0, state.tracks.count - 1))
        state.face = state.here ? s!.album : state.tracks[safe: state.pick].flatMap { model.lists.byID[$0.album] } ?? r.albums.first.flatMap { model.lists.byID[$0] }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        list.backgroundColor = .clear
        list.separatorStyle = .none
        list.showsVerticalScrollIndicator = false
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
        grab.accessibilityLabel = Say.close
        keep.showsLargeContentViewer = true
        keep.addInteraction(UILargeContentViewerInteraction())
        let pill = UIView(frame: CGRect(x: 82, y: 20, width: 36, height: 5))
        pill.layer.cornerRadius = 2.5
        pill.isUserInteractionEnabled = false
        pill.tag = 1
        grab.addSubview(pill)
        name.accessibilityTraits = .header
        name.accessibilityCustomActions = [(Say.nextAlbum, 1), (Say.previousAlbum, -1)].map { n, d in
            UIAccessibilityCustomAction(name: n) { [weak self] _ in
                guard let self, let r = page?.beside(state.record, d) else { return false }
                go(to: r, d)
                UIAccessibility.post(notification: .layoutChanged, argument: name)
                return true
            }
        }
        controls = UIHostingController(rootView: Controls(state: state, leave: { [weak self] in self?.showPlaying() }, toggle: { [weak self] in self?.toggleQueue() }, press: { [weak self] in self?.queue.pressed($0) }))
        controls.view.backgroundColor = .clear
        controls.safeAreaRegions = []
        keep.grew = { [weak self] in self?.lay() }
        dots.showsLargeContentViewer = true
        dots.addInteraction(UILargeContentViewerInteraction())
        dots.addAction(UIAction { [weak self] _ in self?.edit(false) }, for: .touchUpInside)
        box.addInteraction(UIContextMenuInteraction(delegate: self))
        keep.arrived = { [weak self] in
            guard let self else { return }
            view.ripple(from: keep.center, UIColor(tone.ink), under: box)
            front?.art.cover.shine()
            spring(0.14) { self.box.transform = self.box.transform.scaledBy(x: 1.03, y: 1.03) } done: { spring(0.5, 0.3) { self.lay() } }
        }
        for v in [washes, box, songs, name, who, keep, dots, grab, queue, foot] { view.addSubview(v) }
        view.accessibilityElements = (model.view.map { [$0.words] } ?? []) + [grab, name, who, keep, dots, songs, queue, foot]
        addChild(controls)
        foot.addSubview(controls.view)
        controls.didMove(toParent: self)
        view.addGestureRecognizer(list.panGestureRecognizer)
        swipe.addTarget(self, action: #selector(swiped))
        swipe.delegate = self
        view.addGestureRecognizer(swipe)
        pull.addTarget(self, action: #selector(pulled))
        pull.delegate = self
        view.addGestureRecognizer(pull)
        queue.spot = { [weak self] in
            guard let self, state.here, let s = front?.art, let a = model.player.song?.album, s.picture == [a] else { return nil }
            return s.convert(s.bounds, to: view)
        }
        queue.hideSpot = { [weak self] in self?.box.isHidden = $0 }
        queue.topChanged = { [weak self] in UIView.animate(withDuration: 0.2) { self?.setNeedsStatusBarAppearanceUpdate() } }
        queue.pulled = { [weak self] in self?.toggleQueue() }
        // Under the controls, whose icon it carries.
        queue.closed = { [weak self] in if let self { view.insertSubview(queue, belowSubview: foot) } }
        if let a = state.face { front = make(a, picture(a)) }
        fill()
    }

    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); Frames.watch("room opens") }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); if isBeingDismissed { Touch.soft() }; Frames.watch("room closes") }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if isBeingDismissed || presentingViewController == nil { model.closed() } }
    override func accessibilityPerformEscape() -> Bool { if queue.open { toggleQueue() } else { dismiss(animated: true) }; return true }

    private var tone: Colours { state.face.map { model.colours($0) } ?? .plain }
    override var preferredStatusBarStyle: UIStatusBarStyle { tone.tone == "light" && !queue.overTop && !clear ? .darkContent : .lightContent }

    override func updateProperties() {
        super.updateProperties()
        let resting = state.here && !model.player.playing
        spring(0.5, 0.1) { [self] in box.subviews.forEach { ($0 as? Slab)?.rest(resting) } }
        _ = (state.pick, state.here, model.offline)
        if state.record.isLiked, whoLabel.text != likedLine {
            UIView.transition(with: whoLabel, duration: 0.18, options: .transitionCrossDissolve) { self.whoLabel.text = self.likedLine }
            who.accessibilityLabel = likedLine
            measure()
            lay()
        }
        apart = model.downloads.state(state.record) == .none
        let coming = model.downloads.arriving, landed = arriving.subtracting(coming)
        arriving = coming
        for c in list.visibleCells {
            guard let p = list.indexPath(for: c), let c = c as? SongCell else { continue }
            dress(c, p.row)
            if let t = state.tracks[safe: p.row], landed.contains(t.id), model.downloads.has(t) { c.light() }
        }
    }

    private var big: CGFloat { (view.bounds.width * (Type.isLarge ? 0.5 : 0.68)).rounded() }
    private var wide: CGFloat { view.bounds.width - 40 }
    private var now: CGFloat { min(1, max(0, list.contentOffset.y / travel)) }
    private var top: CGFloat { max(held ?? view.safeAreaInsets.top, 20) + 10 }
    private var head: CGFloat { top + big + 16 + titleHeight + 12 + line }
    private var line: CGFloat { Type.tall(24, 18) }
    private var smallWords: CGFloat { titleHeight * 0.62 + line * 0.75 }

    /// Where the cover and words are once the songs have been scrolled this far, from 0 to 1.
    private func place(_ t: CGFloat) -> (cover: CGRect, name: CGPoint, nameScale: CGFloat, who: CGPoint, whoScale: CGFloat) {
        func cl(_ x: CGFloat) -> CGFloat { min(1, max(0, x)) }
        func ease(_ x: CGFloat) -> CGFloat { x * x * (3 - 2 * x) }
        func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
        let u = cl(t / 0.7), side = lerp(big, 60, u), k = lerp(1, 0.62, u), w = lerp(1, 0.83, u)
        // The words stay under the cover while it shrinks, then step round its corner.
        let x = lerp(20, 94, ease(cl((t - 0.66) / 0.2))), h = smallWords
        let y = lerp(top + side + 16 - 6 * u, top + (Type.isLarge ? max(0, (60 - h) / 2) : (60 - h) / 2), ease(cl((t - 0.8) / 0.2)))
        return (CGRect(x: lerp((view.bounds.width - big) / 2, 20, u), y: top, width: side, height: side), CGPoint(x: x, y: y), k, CGPoint(x: x, y: y + titleHeight * k + 3 * (1 - u)), w)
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
        grab.frame = CGRect(x: s.width / 2 - 100, y: top - 38, width: 200, height: 38)
        queue.frame = view.bounds
        foot.frame = CGRect(x: 0, y: s.height - Controls.high, width: s.width, height: Controls.high)
        controls.view.frame = foot.bounds
        lay()
    }

    private func measure() {
        guard view.bounds.width > 0 else { return }
        name.numberOfLines = 2
        titleHeight = ceil(name.sizeThatFits(CGSize(width: wide, height: 200)).height)
        name.numberOfLines = titleHeight > name.font.lineHeight * 1.5 ? 2 : 1
        name.bounds = CGRect(x: 0, y: 0, width: wide, height: titleHeight)
        whoLabel.bounds = CGRect(x: 0, y: 0, width: min(wide, whoLabel.intrinsicContentSize.width + 2), height: line)
        travel = head - top - (Type.isLarge ? max(78, smallWords + 18) : 78)
        // The spacer is a header view, so the top of the scroll is always 0.
        let h = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: head))
        if list.tableHeaderView?.frame.height != head { list.tableHeaderView = h }
        // The songs' fade starts above where they stop, so the date stops higher.
        let line = day.text == nil ? 0 : 14 + ceil(day.font.lineHeight) + 26
        if (list.tableFooterView?.frame.height ?? 0) != line {
            let f = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: line))
            day.frame = CGRect(x: 20, y: 14, width: f.bounds.width - 40, height: line - 40)
            day.autoresizingMask = .flexibleWidth
            f.addSubview(day)
            list.tableFooterView = line == 0 ? nil : f
        }
        let row = SongCell.high(state.record), rows = CGFloat(state.tracks.count) * row + line, foot = Controls.high + 27, space = view.bounds.height - head - foot
        list.rowHeight = row
        list.contentInset.bottom = rows <= space ? 0 : max(foot, view.bounds.height + travel - head - rows)
        long = rows > space
        list.isScrollEnabled = long && !state.queue
    }

    private func lay() {
        let p = place(now), k = p.cover.width / max(1, big)
        box.layer.position = p.cover.origin
        box.transform = CGAffineTransform(scaleX: k, y: k)
        for v in box.subviews { (v as? Slab)?.corner = coverCorner / k }
        name.layer.position = p.name
        name.transform = CGAffineTransform(scaleX: p.nameScale, y: p.nameScale)
        let u = min(1, max(0, (now - 0.55) / 0.45)), go = u * u * (3 - 2 * u), w = view.bounds.width
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * go }
        keep.small = go
        let kw = lerp(keep.wide, KeepButton.high), dw = dots.isHidden ? 0 : list.isEditing ? max(KeepButton.high, dots.intrinsicContentSize.width) : KeepButton.high, d = dw == 0 ? 0 : dw + 10, y = lerp(p.who.y + 5 + line / 2, top + 30)
        keep.bounds.size = CGSize(width: kw, height: 44)
        keep.center = CGPoint(x: w - 20 - d - kw / 2, y: y)
        dots.frame = CGRect(x: w - 20 - dw, y: y - KeepButton.high / 2, width: dw, height: KeepButton.high)
        let used = keep.isHidden || keep.alpha == 0 ? d : d + kw + 12
        name.bounds.size.width = go > 0 ? min(wide, (lerp(w - 20, w - 76 - d) - p.name.x) / p.nameScale) : wide
        whoLabel.bounds.size.width = max(0, min(whoLabel.intrinsicContentSize.width + 2, (w - 20 - used - p.who.x) / p.whoScale))
        who.frame = CGRect(x: p.who.x, y: p.who.y - 8, width: whoLabel.bounds.width * p.whoScale, height: 16 + line)
        whoLabel.layer.position = CGPoint(x: 0, y: 8)
        whoLabel.transform = CGAffineTransform(scaleX: p.whoScale, y: p.whoScale)
        let a = max(p.cover.maxY, p.who.y + line * p.whoScale) + 8, h = max(1, view.bounds.height)
        quietly { veil.gradient.locations = [a / h, (a + 22) / h, (h - Controls.high - 52) / h, (h - Controls.high - 17) / h].map { NSNumber(value: $0) } }
    }

    func scrollViewDidScroll(_ s: UIScrollView) { lay() }

    /// It stops with the cover big or small, never in between.
    func scrollViewWillEndDragging(_ s: UIScrollView, withVelocity v: CGPoint, targetContentOffset t: UnsafeMutablePointer<CGPoint>) {
        if t.pointee.y > 0, t.pointee.y < travel { t.pointee.y = v.y == 0 ? (t.pointee.y > travel / 2 ? travel : 0) : v.y > 0 ? travel : 0 }
    }

    /// Dragging down from here closes Room: anywhere while the cover is large, and from the cover and words once it's small.
    private func canPull(_ p: CGPoint) -> Bool {
        let c = place(now)
        return !queue.open && !list.isEditing && swipe.state != .changed && !inTime(p) && (list.contentOffset.y <= 4 || p.y < max(c.cover.maxY, c.who.y + line) + 10)
    }

    /// Apple's drag springs back unless you go far, misses a quick flick, and can't be told otherwise. This one closes on a short pull or a flick.
    @objc private func pulled() {
        let t = pull.translation(in: view.superview), v = pull.velocity(in: view.superview).y
        switch pull.state {
        case .began, .changed:
            if held == nil {
                held = view.safeAreaInsets.top
                list.panGestureRecognizer.isEnabled = false
                // A mask, because closing resets the page's own corners.
                let m = UIView(frame: view.bounds)
                m.backgroundColor = .black
                m.layer.cornerRadius = 55
                m.layer.cornerCurve = .continuous
                view.mask = m
                if !model.calm { recede(true) }
            }
            if model.calm { return }
            let y = max(0, t.y), k = 1 - 0.16 * min(1, y / 400)
            view.transform = CGAffineTransform(translationX: t.x * 0.35, y: y * 0.7).scaledBy(x: k, y: k)
            clear = y * 0.7 > 25
        default:
            list.panGestureRecognizer.isEnabled = true
            if pull.state == .ended, v > 300 || (t.y > 60 && v > -60) {
                recede(false)
                return dismiss(animated: true)
            }
            clear = false
            spring(0.4, 0.1) { self.view.transform = .identity } done: { [self] in
                guard pull.state != .began, pull.state != .changed else { return }
                held = nil
                view.mask = nil
                recede(false)
            }
        }
    }

    /// The page behind waits where Apple's closing starts it from, a little smaller and darker, so it doesn't jump when you let go.
    private func recede(_ on: Bool) {
        presentingViewController?.view.transform = on ? CGAffineTransform(scaleX: 0.91, y: 0.91) : .identity
        guard on, let s = view.superview else { return shade.removeFromSuperview() }
        shade.backgroundColor = UIColor(white: 0, alpha: 0.1)
        shade.frame = s.bounds
        s.insertSubview(shade, at: 0)
    }

    private func inTime(_ p: CGPoint) -> Bool { let y = view.bounds.height - p.y; return y > 95 + Controls.time && y < 150 + Controls.time }

    private func fill() {
        let r = model.now(state.record), c = tone, ink = UIColor(c.ink)
        if list.isEditing { list.isEditing = false }
        dress(dots, ink)
        list.overrideUserInterfaceStyle = c.tone == "light" ? .light : .dark
        name.text = r.title
        let year = r.kind == .album ? state.face?.year : nil
        whoLabel.text = r.isLiked ? likedLine : (r.artist ?? r.line) + (year.map { dot + String($0) } ?? "")
        who.isEnabled = r.artist != nil
        who.accessibilityLabel = whoLabel.text?.replacingOccurrences(of: dot, with: ", ")
        name.textColor = ink
        whoLabel.textColor = UIColor(c.dim)
        arriving = model.downloads.arriving
        apart = model.downloads.state(r) == .none
        keep.show(r, c)
        day.text = r.kind == .album ? state.face?.released : nil
        day.font = .round(15)
        day.textColor = UIColor(c.dim)
        list.reloadData()
        grab.viewWithTag(1)?.backgroundColor = ink.withAlphaComponent(0.35)
        setNeedsStatusBarAppearanceUpdate()
    }

    private var likedLine: String { Say.songs(model.lists.liked?.count ?? 0) }

    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { state.tracks.count }

    func tableView(_ t: UITableView, cellForRowAt p: IndexPath) -> UITableViewCell {
        let c = t.dequeueReusableCell(withIdentifier: "song", for: p) as! SongCell
        dress(c, p.row)
        return c
    }

    private func dress(_ c: SongCell, _ i: Int) {
        guard let t = state.tracks[safe: i] else { return }
        c.show(t, i + 1, of: state.tracks.count, on: i == state.pick, here: state.here, playing: model.player.playing, coming: arriving.contains(t.id), apart: apart, can: !model.offline || model.downloads.has(t), inLikes: state.record.isLiked, cover: state.record.kind == .playlist ? model.lists.byID[t.album] : nil, tone)
    }

    func tableView(_ t: UITableView, didSelectRowAt p: IndexPath) {
        t.deselectRow(at: p, animated: false)
        if state.here, state.pick == p.row { Touch.tap(); return model.toggle() }
        guard let song = state.tracks[safe: p.row], model.canPlay(song) else { return model.refuse(t.cellForRow(at: p)) }
        Touch.tap()
        play(song, p.row)
    }

    private func play(_ t: Track, _ i: Int) {
        // The server finds a song by its place, so changes to the places are saved first.
        if model.isEditing { return Task { await model.edited(); if let n = state.tracks.firstIndex(of: t) { play(t, n) } }.quiet() }
        let (r, at) = model.place(t, i, in: state.record)
        model.begin([r], at: at)
        if r != state.record { showPlaying() }
    }

    func tableView(_ t: UITableView, contextMenuConfigurationForRowAt p: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let r = state.record, i = p.row
        guard let song = state.tracks[safe: i], model.canPlay(song), !t.isEditing else { return nil }
        return UIContextMenuConfiguration(identifier: p as NSIndexPath, previewProvider: nil) { [weak self] _ in
            let m = Model.menu(song: song) { self?.play(song, i) } add: { next in
                let (from, at) = model.place(song, i, in: r)
                model.add([Portion(record: from, at: at)], next: next, from: self?.front?.art)
            }
            guard !model.offline, model.isYours(r) else { return m }
            return m.replacingChildren(m.children + [UIMenu(options: .displayInline, children: [UIAction(title: Say.removeFromPlaylist, image: UIImage(systemName: "minus.circle"), attributes: .destructive) { _ in if let n = self?.find(song, i) { self?.remove(n) } }])])
        }
    }

    func tableView(_ t: UITableView, previewForHighlightingContextMenuWithConfiguration c: UIContextMenuConfiguration) -> UITargetedPreview? { lifted(c) }
    func tableView(_ t: UITableView, previewForDismissingContextMenuWithConfiguration c: UIContextMenuConfiguration) -> UITargetedPreview? { lifted(c) }

    func tableView(_ t: UITableView, willEndContextMenuInteraction c: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        let clear: () -> Void = { [weak t] in t?.visibleCells.forEach { $0.contentView.backgroundColor = .clear } }
        if let animator { animator.addCompletion(clear) } else { clear() }
    }

    private func lifted(_ c: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let p = c.identifier as? IndexPath, let cell = list.cellForRow(at: p) else { return nil }
        let q = UIPreviewParameters()
        // The system leaves a clear row see-through, whatever colour it's given here.
        let wash = front.map { model.colours($0.album).wash } ?? []
        cell.contentView.backgroundColor = wash.isEmpty ? .darkGray : UIColor(wash[wash.count / 2])
        q.backgroundColor = .clear
        q.visiblePath = UIBezierPath(roundedRect: cell.contentView.bounds.insetBy(dx: 8, dy: 0), cornerRadius: 14)
        return UITargetedPreview(view: cell.contentView, parameters: q)
    }

    private func toggleQueue() {
        let on = !queue.open
        Touch.soft()
        queue.set(on)
        let small = queue.small
        state.queue = on && !small
        state.card = on && small
        foot.open = on && !small
        // The card covers the controls. The whole list goes behind them.
        if on { if small { view.bringSubviewToFront(queue) } else { view.insertSubview(queue, belowSubview: foot) } }
        foot.accessibilityElementsHidden = on && small
        list.isScrollEnabled = long && !on
        for v in [songs, name, who, keep, dots, grab] { v.accessibilityElementsHidden = on }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    func queueChanged(turning: Bool) { if state.card, !queue.bare { toggleQueue() } else { queue.sync(turning: turning) } }

    var landing: UIView { foot.target }

    func added(_ n: Int) {
        queue.landed()
        state.added = n
        counting?.cancel()
        counting = Task { try? await Task.sleep(for: .seconds(1.1)); if !Task.isCancelled { state.added = nil } }
    }
    private var counting: Task<Void, Never>?

    private func make(_ a: Album, _ p: [Album]) -> Front {
        let s = Slab()
        s.show(p)
        s.tint(a)
        s.bounds = box.bounds
        s.center = CGPoint(x: big / 2, y: big / 2)
        s.corner = coverCorner / max(0.01, box.transform.a)
        box.addSubview(s)
        return Front(album: a, art: s, wash: wash(a))
    }

    /// The colours of the album on show arrived after it opened.
    func recolour() {
        guard isViewLoaded, let f = front, f.album.id == state.face?.id, f.wash.colours != tone else { return }
        UIView.transition(with: f.wash, duration: model.calm ? 0 : 0.5, options: [.transitionCrossDissolve, .allowUserInteraction]) { f.wash.paint(f.album) }
        f.art.tint(f.album)
        fill()
        setNeedsStatusBarAppearanceUpdate()
    }

    private func wash(_ a: Album) -> Wash {
        let w = Wash(a)
        w.frame = washes.bounds
        washes.addSubview(w)
        return w
    }

    /// How far apart two covers are, in the cover's own scale.
    private var step: CGFloat { view.bounds.width / max(0.01, box.transform.a) }

    private func bring(_ n: Front, _ d: Int) {
        coming = n
        way = d
        shift(0)
    }

    /// The next song in a playlist brings only its colours.
    private var stays: Bool { coming != nil && coming?.art === front?.art }

    private func shift(_ p: CGFloat) {
        let x = big / 2, d = CGFloat(way)
        if !stays {
            front?.art.center.x = x - d * p * step
            coming?.art.center.x = x + d * (1 - p) * step
        }
        coming?.wash.sweep(p, way)
    }

    private func finish(_ on: Bool, speed: CGFloat = 0) {
        guard let c = coming else { return }
        let old = on ? front : c, stays = stays
        if on { front = c }
        coming = nil
        let x = big / 2, d = CGFloat(way), way = way, gap = step
        let done = { (_: Void) in if !stays { old?.art.removeFromSuperview() }; old?.wash.removeFromSuperview() }
        if model.calm {
            c.art.center.x = x
            c.wash.sweep(1, way)
            if on { if !stays { c.art.alpha = 0 }; c.wash.alpha = 0 }
            UIView.animate(withDuration: 0.16) { if !stays { c.art.alpha = on ? 1 : 0 }; c.wash.alpha = on ? 1 : 0 } completion: { _ in done(()) }
            return
        }
        if !stays { spring(0.34) {
            old?.art.center.x = x + (on ? -d : d) * gap
            (on ? c : self.front)?.art.center.x = x
        } }
        // The colours take a little longer than the cover to arrive.
        UIView.animate(withDuration: (on ? 0.55 : 0.3) * slow, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { c.wash.sweep(on ? 1 : 0, way) } completion: { _ in
            if on { c.wash.mask = nil }
            done(())
        }
    }

    /// Another album's cover and colours, for the next record, or only the colours for a song elsewhere in a playlist.
    private func change(to a: Album, _ d: Int) {
        let p = picture(a), same = p == front?.art.picture
        guard a != front?.album || !same else { return }
        if coming != nil { finish(false) }
        if same, let art = front?.art {
            art.tint(a)
            bring(Front(album: a, art: art, wash: wash(a)), d)
        } else { bring(make(a, p), d) }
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
        for v in [name, who, keep, dots] { UIView.transition(with: v, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction], animations: nil) }
        fill()
        measure()
        list.layoutIfNeeded()
        list.contentOffset.y = long ? y : 0
        lay()
    }

    func follow(from was: Record?) {
        guard let s = model.player.song else { return }
        let d = model.player.forward ? 1 : -1
        if s.record == state.record {
            state.pick = model.row(s, in: state.tracks)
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
        if g === pull {
            let v = pull.velocity(in: view), p = pull.location(in: view), t = pull.translation(in: view)
            return v.y > abs(v.x) && canPull(CGPoint(x: p.x - t.x, y: p.y - t.y))
        }
        guard g === swipe else { return true }
        guard !queue.open, !list.isEditing else { return false }
        let v = swipe.velocity(in: view), p = swipe.location(in: view)
        // The very edge is for going back.
        return abs(v.x) > abs(v.y) * 1.2 && p.x > 24 && box.frame.insetBy(dx: -20, dy: -10).contains(p)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { g === pull && o !== swipe }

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
                if let r = comingTo, let a = (model.player.song?.record == r ? model.player.song?.album : nil) ?? model.songs(r)[safe: r.start].flatMap({ model.lists.byID[$0.album] }) ?? r.albums.first.flatMap({ model.lists.byID[$0] }) { bring(make(a, model.picture(r, a)), d) } else { comingTo = nil }
            }
            if coming == nil { front?.art.center.x = big / 2 + x * 0.25 / box.transform.a } else { shift(min(1, abs(x) / view.bounds.width)) }
        default:
            let v = swipe.velocity(in: view).x, far = abs(x + v * 0.15) > view.bounds.width * 0.4 && (v == 0 || (v < 0) == (d == 1) || abs(v) < 80)
            if let r = comingTo, coming != nil, far, swipe.state == .ended {
                Touch.tap()
                Frames.watch("next record")
                finish(true)
                go(to: r, d, brought: true)
            } else if coming != nil { finish(false) } else { spring(0.4, 0.1) { self.front?.art.center.x = self.big / 2 } }
            comingTo = nil
            way = 0
        }
    }
}

/// Holds the controls. With the queue open, the space above the time bar belongs to the list.
private final class Foot: UIView {
    var open = false
    let target = UIView()
    init() {
        super.init(frame: .zero)
        target.isUserInteractionEnabled = false
        target.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]
        target.frame = CGRect(x: -64, y: -78, width: 44, height: 44)
        addSubview(target)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { p.y >= (open ? Controls.words + 4 : 0) && super.point(inside: p, with: e) }
}

/// The list covers the whole page, so what isn't a song belongs to the cover behind it.
private final class Songs: UIView {
    override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? { super.hitTest(p, with: e).flatMap { $0 === self || $0 is UITableView || $0.superview is UITableView && !($0 is UITableViewCell) ? nil : $0 } }
}

final class Slab: UIView {
    let cover = CoverView()
    private(set) var picture: [Album] = []
    private var parts: [CoverView] = []
    private let halo = UIImageView()
    private var lighting: Task<Void, Never>?, strength: CGFloat = 1, resting = false
    var corner = coverCorner { didSet { if corner != oldValue { cover.layer.cornerRadius = corner; outline() } } }

    init() {
        super.init(frame: .zero)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.34
        layer.shadowRadius = 22
        layer.shadowOffset = CGSize(width: 0, height: 18)
        addSubview(cover)
        isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError() }

    static let rested: CGFloat = 0.94
    func rest(_ on: Bool) {
        transform = on ? CGAffineTransform(scaleX: Self.rested, y: Self.rested) : .identity
        resting = on
        halo.alpha = strength * (on ? 0.45 : 1)
    }

    /// Light doesn't show on a pale background, where other colours would only look like a smudge.
    func tint(_ a: Album) {
        strength = model.colours(a).tone == "light" ? 0.4 : 1
        halo.alpha = strength * (resting ? 0.45 : 1)
    }

    /// One cover, or a playlist's four.
    func show(_ p: [Album]) {
        picture = p
        cover.show(p.count == 1 ? p[0] : nil, sharp: true)
        parts.forEach { $0.removeFromSuperview() }
        parts = p.count == 1 ? [] : p.map { a in
            let c = CoverView()
            c.layer.cornerRadius = 0
            c.show(a, sharp: true)
            cover.addSubview(c)
            return c
        }
        setNeedsLayout()
        glow(p)
    }

    private func glow(_ p: [Album]) {
        insertSubview(halo, belowSubview: cover)
        let key = UIColor(model.colours(p[0]).key).cgColor
        lighting?.cancel()
        lighting = Task { [weak self] in
            var l: [CGImage] = []
            for a in p { if a.thumb != nil, let i = await model.art.load(a, ArtStore.small) { l.append(i) } }
            guard l.count == p.count, let art = await Halo.join(l), let light = await Halo.of(art, key), !Task.isCancelled, let self else { return }
            UIView.transition(with: halo, duration: model.calm ? 0 : 0.5, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.halo.image = UIImage(cgImage: light) }
        }
    }

    private func outline() { layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: corner).cgPath }

    override func layoutSubviews() {
        super.layoutSubviews()
        cover.frame = bounds
        for (i, c) in parts.enumerated() { c.frame = CGRect(x: CGFloat(i % 2) * bounds.width / 2, y: CGFloat(i / 2) * bounds.height / 2, width: bounds.width / 2, height: bounds.height / 2) }
        halo.frame = bounds.insetBy(dx: -bounds.width * Halo.spill, dy: -bounds.height * Halo.spill)
        outline()
    }
}

/// A cover blurred past its own edges. Made once and small, so nothing blurs while it moves.
nonisolated enum Halo {
    static let spill: CGFloat = 0.35
    private static let side: CGFloat = 96

    @concurrent static func join(_ l: [CGImage]) async -> CGImage? {
        guard l.count > 1 else { return l.first }
        let n = Int(side), half = n / 2
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        for (i, art) in l.enumerated() { c.draw(art, in: CGRect(x: i % 2 * half, y: (1 - i / 2) * half, width: half, height: half)) }
        return c.makeImage()
    }

    @concurrent static func of(_ art: CGImage, _ key: CGColor) async -> CGImage? {
        let k = side / CGFloat(max(1, art.width)), pad = side * spill
        let small = CIImage(cgImage: art).transformed(by: CGAffineTransform(scaleX: k, y: side / CGFloat(max(1, art.height))))
        // Black gives no light, so it's left out and the colours beside it spread there. A cover that's nearly all black glows in the album's main colour.
        let flip = CIVector(x: 3.3, y: 0, z: 0, w: 0)
        let bright = small.applyingFilter("CIMaximumComponent")
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": flip, "inputGVector": flip, "inputBVector": flip])
            .applyingFilter("CIColorClamp")
        let context = CIContext()
        var mean = [UInt8](repeating: 0, count: 4)
        context.render(bright.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: small.extent)]), toBitmap: &mean, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let share = max(0, min(1, (0.62 - Double(mean[0]) / 255) / 0.2))
        let under = CIImage(color: CIColor(cgColor: key.copy(alpha: share) ?? key)).cropped(to: small.extent)
        let lit = small.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.3])
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: under, kCIInputMaskImageKey: bright])
        let soft = lit.applyingGaussianBlur(sigma: side * 0.13)
        return context.createCGImage(soft, from: CGRect(x: -pad, y: -pad, width: side + 2 * pad, height: side + 2 * pad))
    }
}

private final class Wash: UIImageView {
    private var veil: Fade?

    private(set) var colours = Colours.plain

    init(_ a: Album) {
        super.init(frame: .zero)
        paint(a)
    }
    required init?(coder: NSCoder) { fatalError() }

    func paint(_ a: Album) {
        colours = model.colours(a)
        image = UIImage(cgImage: WashPicture.of(a, colours))
    }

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

final class SongCell: UITableViewCell {
    private let number = label(.digits(17), .white), title = label(.round(17)), sub = label(.round(15)), cover = CoverView(), time = label(.digits(15)), bars = Bars(), spinner = Spinner(), lamp = UIView(), mark = SongMark(), heart = LikeMark()

    private var names: CGFloat = 54
    /// Large text gets two lines, and leaves out how long the song is.
    static func high(_ r: Record) -> CGFloat { r.kind == .playlist ? 18 + one + two : Type.isLarge ? 14 + 2 * Type.tall(21, 17) : Type.tall(46, 17) }
    private static var one: CGFloat { Type.tall(22, 17) }
    private static var two: CGFloat { Type.tall(20, 15) }
    private static let side: CGFloat = 44

    override init(style: CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        time.textAlignment = .right
        time.isHidden = Type.isLarge
        lamp.alpha = 0
        lamp.layer.cornerRadius = 12
        lamp.layer.cornerCurve = .continuous
        spinner.isHidden = true
        for v in [lamp, cover, number, title, sub, time, bars, spinner, mark, heart] { contentView.addSubview(v) }
        mark.spins = false
        mark.changed = { [weak self] in self?.setNeedsLayout() }
        heart.changed = { [weak self] in self?.setNeedsLayout() }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ t: Track, _ n: Int, of all: Int, on: Bool, here: Bool, playing: Bool, coming: Bool, apart: Bool, can: Bool, inLikes: Bool, cover a: Album?, _ c: Colours) {
        let ink = UIColor(on ? c.ink : c.dim)
        number.text = String(n)
        names = 20 + (a == nil ? CGFloat(max(2, String(all).count)) * 10.5 * Type.scale(17) : Self.side) + 13
        let who = a == nil ? t.artist : t.artist ?? a!.artist, name = who.map { "\(t.title), \($0)" } ?? t.title
        title.text = a == nil ? who.map { t.title + dot + $0 } ?? t.title : t.title
        title.numberOfLines = a == nil && Type.isLarge ? 2 : 1
        sub.text = a == nil ? nil : who
        (cover.isHidden, sub.isHidden) = (a == nil, a == nil)
        if let a { cover.show(a) }
        // In Liked Songs, when you liked it matters more than how long it is.
        time.text = inLikes ? Liked.day(model.liked(t) ?? 0) : clock(Double(t.ms) / 1000)
        title.font = .round(17, on ? .semibold : .regular)
        for l in [number, title, sub, time] { l.textColor = ink }
        if a != nil { title.textColor = UIColor(c.ink) }
        let over = a == nil ? ink : .white
        bars.colour = over
        bars.isHidden = !(on && here)
        let ring = coming && !(on && here)
        number.isHidden = on && here || ring || a != nil
        cover.shade = on && here || ring ? 0.5 : 0
        spinner.isHidden = !ring
        spinner.colour = over
        mark.track = apart ? t : nil
        mark.colour = ink
        heart.track = inLikes ? nil : t
        heart.colour = ink
        lamp.backgroundColor = UIColor(c.ink)
        // One you stop liking stays until you leave, so a wrong tap is easy to undo.
        let liked = model.isLiked(t)
        for v in [number, cover, title, sub, time] { v.alpha = !can ? 0.4 : inLikes && !liked ? 0.45 : 1 }
        bars.moving = on && here && playing
        accessibilityLabel = "\(n), \(name), \(time.text!)"
        accessibilityValue = [liked ? Say.liked : nil, coming ? Say.downloading : can ? mark.words : Say.notDownloaded].compactMap(\.self).joined(separator: ", ")
        setNeedsLayout()
        accessibilityTraits = on ? [.button, .selected] : .button
    }

    func light() { lamp.layer.fade(from: 0.2, to: 0, 0.7) }

    override func setHighlighted(_ h: Bool, animated: Bool) { contentView.alpha = h ? 0.6 : 1 }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width, h = contentView.bounds.height
        lamp.frame = CGRect(x: 12, y: 4, width: w - 24, height: h - 8)
        let side = Self.side, art = !cover.isHidden
        cover.frame = CGRect(x: 20, y: (h - side) / 2, width: side, height: side)
        spinner.center = CGPoint(x: art ? cover.center.x : 27, y: h / 2)
        number.frame = CGRect(x: 20, y: 0, width: names - 20, height: h)
        bars.frame.origin = CGPoint(x: art ? cover.center.x - bars.bounds.width / 2 : 20, y: (h - 16) / 2)
        let tw = time.isHidden ? 0 : max(Type.tall(60, 15), time.intrinsicContentSize.width + 6)
        time.frame = CGRect(x: w - 20 - tw, y: 0, width: tw, height: h)
        let end = w - 20 - (time.isHidden ? 0 : max(Type.tall(42, 15), time.intrinsicContentSize.width + 6))
        heart.center = CGPoint(x: end - 4 - LikeMark.side / 2, y: h / 2)
        let marks = heart.isHidden ? end : end - LikeMark.side - 10
        mark.center = CGPoint(x: marks - SongMark.side / 2, y: h / 2)
        title.frame = CGRect(x: names, y: 0, width: (!mark.isHidden ? marks - SongMark.side - 10 : !heart.isHidden ? marks : w - 24 - tw) - names, height: h)
        guard art else { return }
        title.frame = CGRect(x: names, y: 9, width: title.frame.width, height: Self.one)
        sub.frame = CGRect(x: names, y: 9 + Self.one, width: title.frame.width, height: Self.two)
    }
}

// MARK: Your own playlists

extension RoomController: UIContextMenuInteractionDelegate {
    private func dress(_ b: UIButton, _ ink: UIColor) {
        let on = list.isEditing
        AboveState.shared.low = on ? foot.frame.minY - Pill.high - 4 : nil
        b.isHidden = model.offline || !model.isYours(state.record)
        var c = UIButton.Configuration.filled()
        c.cornerStyle = .capsule
        c.baseBackgroundColor = on ? ink : ink.withAlphaComponent(0.16)
        c.baseForegroundColor = !on ? ink : tone.tone == "light" ? .white : .black
        c.contentInsets = .init(top: 0, leading: on ? 14 : 0, bottom: 0, trailing: on ? 14 : 0)
        if on { c.attributedTitle = AttributedString(Say.done, attributes: AttributeContainer([.font: UIFont.round(15, .semibold, upTo: 19)])) } else { c.image = UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)) }
        b.configuration = c
        b.accessibilityLabel = on ? Say.done : Say.more
        b.largeContentTitle = b.accessibilityLabel
        b.showsMenuAsPrimaryAction = !on
        b.menu = on ? nil : UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] f in
            guard let self else { return f([]) }
            f([UIAction(title: Say.editSongs, image: UIImage(systemName: "line.3.horizontal")) { _ in self.edit(true) }] + model.editing(state.record))
        }])
    }

    /// Apple's own minus buttons and handles.
    private func edit(_ on: Bool) {
        guard on != list.isEditing else { return }
        Touch.tap()
        list.setEditing(on, animated: !model.calm)
        dress(dots, UIColor(tone.ink))
        // More songs fit with the cover small.
        if on, long, list.contentOffset.y < travel { list.setContentOffset(CGPoint(x: 0, y: travel), animated: !model.calm) }
        spring(0.3) { self.keep.alpha = on ? 0 : 1; self.lay() }
    }

    func tableView(_ t: UITableView, canEditRowAt p: IndexPath) -> Bool { t.isEditing }
    func tableView(_ t: UITableView, canMoveRowAt p: IndexPath) -> Bool { t.isEditing }
    func tableView(_ t: UITableView, editingStyleForRowAt p: IndexPath) -> UITableViewCell.EditingStyle { t.isEditing ? .delete : .none }
    func tableView(_ t: UITableView, titleForDeleteConfirmationButtonForRowAt p: IndexPath) -> String? { Say.remove }
    func tableView(_ t: UITableView, commit s: UITableViewCell.EditingStyle, forRowAt p: IndexPath) { if s == .delete { remove(p.row) } }

    func tableView(_ t: UITableView, moveRowAt a: IndexPath, to b: IndexPath) {
        let i = a.row, to = b.row
        guard i != to, let song = state.tracks[safe: i] else { return }
        let picked = state.tracks.indices.contains(state.pick)
        state.tracks.insert(state.tracks.remove(at: i), at: to)
        if picked {
            if state.pick == i { state.pick = to } else {
                if i < state.pick { state.pick -= 1 }
                if to <= state.pick { state.pick += 1 }
            }
        }
        Touch.tap()
        model.move(song, from: i, to: to, in: state.record)
    }

    /// The menu was open while the list may have changed.
    private func find(_ t: Track, _ i: Int) -> Int? { state.tracks[safe: i] == t ? i : state.tracks.firstIndex(of: t) }

    /// It's done on screen first. If Plex says no, it goes back.
    private func remove(_ i: Int) {
        guard let t = state.tracks[safe: i] else { return }
        Touch.tap()
        // The last one takes the playlist with it, so the page closes once Plex has done it.
        if state.tracks.count > 1 {
            state.tracks.remove(at: i)
            if state.pick == i, state.here { state.pick = -1 } else if state.pick > i || state.pick == state.tracks.count { state.pick -= 1 }
            list.performBatchUpdates { list.deleteRows(at: [IndexPath(row: i, section: 0)], with: model.calm ? .none : .fade) } completion: { [weak self] _ in self?.fit() }
        }
        model.remove(t, at: i, from: state.record)
    }

    private func fit() {
        measure()
        lay()
        for c in list.visibleCells { if let p = list.indexPath(for: c), let c = c as? SongCell { dress(c, p.row) } }
    }

    func changed(_ id: String?, settled: Bool) {
        let r = state.record
        guard r.kind == .playlist, !r.isLiked, id == nil || id == r.id else { return }
        guard model.playlist(r) != nil else {
            fromBar = false
            return dismiss(animated: true)
        }
        let now = model.now(r)
        if name.text != now.title || whoLabel.text != now.line {
            for v in [name, who] { UIView.transition(with: v, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction], animations: nil) }
            name.text = now.title
            whoLabel.text = now.line
            who.accessibilityLabel = now.line
        }
        if settled, let s = front?.art, let a = state.face, case let p = picture(a), p != s.picture {
            UIView.transition(with: s.cover, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) { s.show(p); s.layoutIfNeeded() }
        }
        let new = model.songs(r)
        if settled, new.map(\.id) != state.tracks.map(\.id) {
            state.tracks = new
            let s = model.player.song
            state.pick = state.here ? model.row(s!, in: new) : min(max(0, state.pick), max(0, new.count - 1))
            UIView.transition(with: list, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.list.reloadData() }
        }
        fit()
    }

    /// Holding the cover of an album offers what holding it anywhere else does.
    func contextMenuInteraction(_ i: UIContextMenuInteraction, configurationForMenuAtLocation p: CGPoint) -> UIContextMenuConfiguration? {
        let r = state.record
        guard !queue.open, !list.isEditing, r.kind == .album else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            Model.menu(keep: r) { model.start([r]) } add: { next in model.add([Portion(record: r)], next: next, from: self?.front?.art) }
        }
    }
    func contextMenuInteraction(_ i: UIContextMenuInteraction, configuration c: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier id: any NSCopying) -> UITargetedPreview? {
        guard let v = front?.art.cover, v.window != nil else { return nil }
        let q = UIPreviewParameters()
        q.backgroundColor = .clear
        q.visiblePath = UIBezierPath(roundedRect: v.bounds, cornerRadius: v.layer.cornerRadius)
        return UITargetedPreview(view: v, parameters: q)
    }
}

private extension Task { func quiet() {} }
