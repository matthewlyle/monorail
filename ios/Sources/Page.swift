import SwiftUI

class Page: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching, Covers {
    struct Shelf {
        enum Shape { case hero, row, grid, songs, faces }
        var name = ""
        let shape: Shape
        var entries: [Entry] = [], tracks: [Track] = [], near: [Artist.Near] = [], count: Int?
        /// Stays when nothing in it passes the filters, and says so.
        var stays = false
        /// It holds downloads, so its tiles show what's still arriving.
        var keeps = false
        var list: Tab?
        var isNone: Bool { stays && shape == .grid && entries.isEmpty }
        var size: Int { shape == .songs ? tracks.count : shape == .faces ? near.count : isNone ? 1 : entries.count }
        func same(_ o: Shelf) -> Bool {
            name == o.name && shape == o.shape && list == o.list && tracks == o.tracks && near.map(\.name) == o.near.map(\.name) && entries.count == o.entries.count && zip(entries, o.entries).allSatisfy { $0.go == $1.go && $0.title == $1.title && $0.sub == $1.sub && $0.paused == $1.paused && $0.from == $1.from && $0.covers == $1.covers && $0.photo == $1.photo }
        }
    }
    let deep: Bool
    let name: String
    var heading: String { didSet { if heading != oldValue, isViewLoaded { (list.visibleSupplementaryViews(ofKind: "head").first as? HeadCell)?.retitle(heading) } } }
    private var shelves: [Shelf] = []
    private(set) var count: Int?
    let sift: Sift?
    var buttons: [UIButton] = []
    private(set) var list: UICollectionView!
    let edge = Fade([.black, UIColor(white: 0, alpha: 0)], [0.55, 1]), wait = label(.round(16), grey, lines: 0)
    private static var across = settings.object(forKey: "across") as? Int ?? 3
    private(set) var across = Page.fitting
    private var laid: CGFloat = 0, pinch: Pinch?
    private(set) var picking: Start?
    private var starter: UIHostingController<Starter>?
    private static var fitting: Int { Type.isLarge ? 2 : across }

    init(_ name: String, deep: Bool = false, sift: Sift? = nil) {
        self.name = name
        heading = name
        self.deep = deep
        self.sift = sift
        super.init(nibName: nil, bundle: nil)
        sift?.changed = { [weak self] in self?.resift() }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        list = UICollectionView(frame: view.bounds, collectionViewLayout: layout())
        list.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        list.backgroundColor = .black
        list.indicatorStyle = .white
        list.alwaysBounceVertical = true
        list.dataSource = self
        list.delegate = self
        list.prefetchDataSource = self
        list.register(TileCell.self, forCellWithReuseIdentifier: "tile")
        list.register(SongTile.self, forCellWithReuseIdentifier: "song")
        list.register(FaceCell.self, forCellWithReuseIdentifier: "face")
        list.register(NoneCell.self, forCellWithReuseIdentifier: "none")
        list.register(HeadCell.self, forSupplementaryViewOfKind: "head", withReuseIdentifier: "head")
        list.register(NameCell.self, forSupplementaryViewOfKind: "name", withReuseIdentifier: "name")
        pinch = Pinch(self)
        wait.textAlignment = .center
        for v in [list!, wait, edge] { view.addSubview(v) }
        setContentScrollView(list)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Search has Apple's bar, and what's opened from it doesn't.
        navigationController?.setNavigationBarHidden(true, animated: false)
        if across != Self.fitting { across = Self.fitting; list.setCollectionViewLayout(layout(), animated: false) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        edge.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: view.safeAreaInsets.top + 10)
        let under = view.safeAreaInsets.top + HeadCell.high
        starter?.view.frame = CGRect(x: 0, y: under, width: view.bounds.width, height: max(0, view.bounds.height - under))
        wait.frame = CGRect(x: 40, y: view.bounds.midY - 100, width: view.bounds.width - 80, height: 160)
    }

    override func updateProperties() {
        super.updateProperties()
        let none = model.lists.library.albums.isEmpty
        wait.text = none ? model.trouble ?? "Reading your library" : bareWords
        wait.isHidden = !none && (!model.offline || !shelves.isEmpty) || starter != nil
    }

    var bareWords: String? {
        switch name {
        case Tab.artists.name: "Artists with a downloaded album show here when you're offline."
        case Tab.playlists.name: "Playlists you download show here when you're offline."
        case Tab.collections.name: "Collections with a downloaded album show here when you're offline."
        default: "Albums you download show here when you're offline."
        }
    }

    func show(_ s: [Shelf], count n: Int? = nil) {
        loadViewIfNeeded()
        let s = s.filter { $0.size > 0 }
        guard s.count != shelves.count || !zip(s, shelves).allSatisfy({ $0.same($1) }) else { return }
        shelves = s
        count = n
        list.reloadData()
        setNeedsUpdateProperties()
    }

    func put(_ new: Shelf, before: String) {
        guard isViewLoaded, !shelves.isEmpty else { return }
        var s = shelves.filter { $0.name != new.name }
        s.insert(new, at: s.firstIndex { $0.name == before } ?? s.count)
        revise(s)
    }

    /// What's new grows in, what's gone fades away, and the rest closes up.
    func revise(_ s: [Shelf]) {
        guard isViewLoaded, view.window != nil, !shelves.isEmpty, !model.calm else { return show(s, count: count) }
        let s = s.filter { $0.size > 0 }, was = shelves
        guard s.count != was.count || !zip(s, was).allSatisfy({ $0.same($1) }) else { return }
        func keys(_ s: Shelf) -> [AnyHashable] { s.shape == .songs ? s.tracks.map(\.id) : s.shape == .faces ? s.near.map(\.name) : s.entries.map(\.go) }
        list.performBatchUpdates {
            shelves = s
            for (i, o) in was.enumerated() where !s.contains(where: { $0.name == o.name }) { list.deleteSections([i]) }
            for (i, n) in s.enumerated() {
                guard let o = was.firstIndex(where: { $0.name == n.name }) else { list.insertSections([i]); continue }
                for d in keys(n).difference(from: keys(was[o])) {
                    switch d {
                    case .insert(let k, _, _): list.insertItems(at: [IndexPath(item: k, section: i)])
                    case .remove(let k, _, _): list.deleteItems(at: [IndexPath(item: k, section: o)])
                    }
                }
            }
        }
        list.reconfigureItems(at: list.indexPathsForVisibleItems)
        setNeedsUpdateProperties()
    }

    func fill() {
        guard let e = sift?.entries() else { return }
        show([Shelf(shape: .grid, entries: e, stays: sift!.isNarrow)], count: e.isEmpty && makes ? nil : Self.count(e))
        if e.isEmpty, makes { start("Make your first playlist") } else { stop() }
    }
    private static func count(_ l: [Entry]) -> Int { l.count { $0.go != .new } }
    private var makes: Bool { name == Tab.playlists.name && !model.offline && !model.lists.library.albums.isEmpty }

    /// Here you pick the songs for a new playlist.
    func start(_ title: String) {
        guard starter == nil, isViewLoaded else { return }
        let s = Start(model), c = UIHostingController(rootView: Starter(start: s, top: 14, margin: 20, phone: true, calm: model.calm, title: title, points: { Type.points($0) }, touch: Touch.tap) { [weak self] name, l, r in
            guard let v = self?.starter?.view else { return }
            model.make(name, l, from: v.convert(r, to: nil))
        })
        (picking, starter) = (s, c)
        c.view.backgroundColor = .black
        c.safeAreaRegions = []
        addChild(c)
        view.insertSubview(c.view, belowSubview: edge)
        c.didMove(toParent: self)
        view.setNeedsLayout()
        setNeedsUpdateProperties()
    }
    private func stop() {
        guard let c = starter else { return }
        (picking, starter) = (nil, nil)
        c.willMove(toParent: nil)
        c.view.removeFromSuperview()
        c.removeFromParent()
    }

    func regather() {
        guard let sift, !shelves.isEmpty, view.window != nil, !(sift.entries().isEmpty && !sift.isNarrow) else { return refill { self.fill() } }
        resift()
    }

    func refill(_ f: @escaping () -> Void) {
        guard isViewLoaded, view.window != nil else { return f() }
        UIView.transition(with: view, duration: 0.3 * slow, options: [.transitionCrossDissolve, .allowUserInteraction], animations: f)
    }

    /// After sorting, each cover blends into the one that takes its place. After filtering, covers move to their new places, new ones grow in, and the rest fade away.
    /// The buttons stay as they are, because one of them has its menu open.
    private func resift() {
        guard isViewLoaded, let sift, let s = shelves.firstIndex(where: { $0.shape == .grid }) else { return }
        let l = sift.entries(), was = shelves[s].size, wasNone = shelves[s].isNone, y = list.contentOffset.y
        func below() -> CGFloat? { shelves.indices.contains(s + 1) ? list.layoutAttributesForSupplementaryElement(ofKind: "name", at: IndexPath(item: 0, section: s + 1))?.frame.minY : nil }
        func tiles() -> [TileCell] { list.indexPathsForVisibleItems.filter { $0.section == s }.sorted().compactMap { list.cellForItem(at: $0) as? TileCell } }
        if l.count == was, !wasNone { return blend(into: l, s, tiles()) }
        var old: [Go: (at: CGRect, ghost: UIView?)] = [:]
        let low = below()
        for c in tiles() {
            guard let e = c.entry else { continue }
            let f = c.contentView.layer.presentation()?.frame ?? c.contentView.frame
            old[e.go] = (f.offsetBy(dx: c.frame.minX, dy: c.frame.minY), c.contentView.snapshotView(afterScreenUpdates: false))
        }
        shelves[s].entries = l
        shelves[s].stays = sift.isNarrow
        if shelves[s].count != nil { shelves[s].count = Self.count(l) }
        if count != nil { count = Self.count(l) }
        let now = shelves[s].size, other = wasNone != shelves[s].isNone
        func items(_ r: Range<Int>) -> [IndexPath] { r.map { IndexPath(item: $0, section: s) } }
        UIView.performWithoutAnimation {
            list.performBatchUpdates {
                if other { list.deleteItems(at: items(0..<was)); list.insertItems(at: items(0..<now)) }
                else if now < was { list.deleteItems(at: items(now..<was)) }
                else if now > was { list.insertItems(at: items(was..<now)) }
            }
            if !other { list.reconfigureItems(at: items(0..<min(was, now))) }
            list.contentOffset.y = y
            list.layoutIfNeeded()
        }
        (list.visibleSupplementaryViews(ofKind: "head").first as? HeadCell)?.tell(count, sift.buttons)
        (list.supplementaryView(forElementKind: "name", at: IndexPath(item: 0, section: s)) as? NameCell)?.tell(shelves[s].count, sift.buttons)
        resifted()

        let seen = tiles(), stay = Set(seen.compactMap { $0.entry?.go }), end = min(y, max(-list.adjustedContentInset.top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom))
        for (go, o) in old where !stay.contains(go) {
            guard let g = o.ghost else { continue }
            g.frame = o.at
            g.isUserInteractionEnabled = false
            list.insertSubview(g, at: 0)
            UIView.animate(withDuration: 0.16 * slow) { g.alpha = 0; if !model.calm { g.transform = CGAffineTransform(scaleX: 0.86, y: 0.86) } } completion: { _ in g.removeFromSuperview() }
        }
        for (i, c) in seen.enumerated() {
            guard let go = c.entry?.go else { continue }
            let v = c.contentView, o = old[go], wait = Double(min(i, 16))
            if model.calm { v.layer.fade(from: 0, to: 1, 0.16) } else if let o {
                UIView.performWithoutAnimation { v.transform = CGAffineTransform(translationX: o.at.midX - c.frame.midX, y: o.at.midY - c.frame.midY) }
                spring(0.44, 0.16, after: 0.007 * wait * slow) { v.transform = .identity }
            } else {
                v.layer.fade(from: 0, to: 1, 0.2, after: 0.08 + 0.012 * wait)
                v.layer.spring("transform.scale", 0.7, 1, time: 0.34, after: 0.08 + 0.012 * wait)
            }
        }
        if !model.calm, let low, let next = below(), low != next {
            let under = list.indexPathsForVisibleItems.filter { $0.section > s }.compactMap { list.cellForItem(at: $0) } as [UIView]
                + list.indexPathsForVisibleSupplementaryElements(ofKind: "name").filter { $0.section > s }.compactMap { list.supplementaryView(forElementKind: "name", at: $0) }
            UIView.performWithoutAnimation { for v in under { v.transform = CGAffineTransform(translationX: 0, y: low - next) } }
            spring(0.44) { for v in under { v.transform = .identity } }
        }
        if end != y { spring(0.44) { self.list.contentOffset.y = end } }
    }

    /// The old cover stays solid until the new one hides it, so the page never darkens.
    private func blend(into l: [Entry], _ s: Int, _ cells: [TileCell]) {
        let changed = cells.filter { c in list.indexPath(for: c).map { l[$0.item].go != c.entry?.go } ?? false }
        for c in changed {
            let (cover, words) = c.ghosts()
            for g in [cover, words].compactMap(\.self) {
                g.frame.origin.x += c.frame.minX
                g.frame.origin.y += c.frame.minY
                g.isUserInteractionEnabled = false
                list.insertSubview(g, at: 0)
                UIView.animate(withDuration: (g === cover ? 0.12 : 0.14) * slow, delay: g === cover ? 0.24 * slow : 0) { g.alpha = 0 } completion: { _ in g.removeFromSuperview() }
            }
        }
        shelves[s].entries = l
        UIView.performWithoutAnimation {
            list.reconfigureItems(at: l.indices.map { IndexPath(item: $0, section: s) })
            list.layoutIfNeeded()
        }
        for c in changed { c.blendIn() }
        resifted()
    }

    func resifted() {}
    var shown: [Entry] { shelves.first { $0.shape == .grid }?.entries ?? [] }

    func recolour() { if isViewLoaded { list.reloadData() } }

    func title(in v: UIView) -> TitleFlight.Shown? {
        guard !deep, isViewLoaded, let h = list.visibleSupplementaryViews(ofKind: "head").first as? HeadCell, view.convert(h.bounds, from: h).minY > view.safeAreaInsets.top - 14 else { return nil }
        return h.shown(count, in: v)
    }
    var titleAway = false { didSet { if isViewLoaded { (list.visibleSupplementaryViews(ofKind: "head").first as? HeadCell)?.away = titleAway } } }

    /// Scrolling lets the page's own title take over at once.
    func scrollViewWillBeginDragging(_ s: UIScrollView) {
        (tabBarController as? Tabs)?.flight.end()
        pinch?.rest()
    }

    func seats(in v: UIView) -> [(cell: TileCell, rect: CGRect)] {
        view.layoutIfNeeded()
        var l: [(order: Int, cell: TileCell, rect: CGRect)] = []
        for case let c as TileCell in list.visibleCells {
            guard let p = list.indexPath(for: c) else { continue }
            let r = c.front.convert(c.front.bounds, to: v)
            if r.intersects(v.bounds) { l.append((p.item * 2 + p.section, c, r)) }
        }
        return l.sorted { $0.order < $1.order }.map { ($0.cell, $0.rect) }
    }

    func hold(_ after: Double) {
        for n in list.visibleSupplementaryViews(ofKind: "name") {
            n.layer.fade(from: 0, to: 1, 0.3, after: after)
            n.layer.spring("transform.translation.y", 8, 0, time: 0.36, after: after)
        }
    }

    func toTop() { list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: true) }

    /// The row you last opened something from. The same album can be in more than one.
    private var touched: String?

    private func find(_ r: Record) -> IndexPath? {
        for (s, shelf) in shelves.enumerated().sorted(by: { a, _ in a.element.name == touched }) { if let i = shelf.entries.firstIndex(where: { $0.go == .record(r) }) { return IndexPath(item: i, section: s) } }
        return nil
    }

    func beside(_ r: Record, _ by: Int) -> Record? {
        guard let p = find(r) else { return nil }
        let l = shelves[p.section].entries
        // The first row carries on from the large tile above it.
        let all = shelves[p.section].shape == .hero ? l + (shelves.dropFirst(p.section + 1).first?.entries ?? []) : p.section > 0 && shelves[p.section - 1].shape == .hero ? shelves[p.section - 1].entries + l : l
        guard let i = all.firstIndex(where: { $0.go == .record(r) }), all.indices.contains(i + by), case .record(let to) = all[i + by].go else { return nil }
        return to
    }

    /// The cover a record grows out of and goes back to. It's brought into view first.
    func cover(_ r: Record) -> UIView? {
        guard isViewLoaded, view.window != nil, let p = find(r) else { return nil }
        let safe = list.bounds.inset(by: UIEdgeInsets(top: view.safeAreaInsets.top, left: 0, bottom: view.safeAreaInsets.bottom + 40, right: 0))
        let seen = list.cellForItem(at: p).map { safe.contains(list.convert($0.bounds, from: $0).insetBy(dx: 2, dy: 2)) } ?? false
        if !seen {
            list.scrollToItem(at: p, at: [.centeredVertically, .centeredHorizontally], animated: false)
            list.layoutIfNeeded()
        }
        return (list.cellForItem(at: p) as? TileCell)?.source
    }

    func collectionView(_ c: UICollectionView, didSelectItemAt p: IndexPath) {
        c.deselectItem(at: p, animated: false)
        let s = shelves[p.section]
        if s.isNone { return }
        touched = s.name
        if s.shape == .songs { Touch.tap(); return play(s.tracks[p.item]) }
        if s.shape == .faces { (tabBarController as? Tabs)?.push(artist: s.near[p.item].name, photo: (c.cellForItem(at: p) as? FaceCell)?.face.image); return }
        switch s.entries[p.item].go {
        case .record(let r): model.open(r, from: self)
        case .collection(.picked): (tabBarController as? Tabs)?.pushSongs(from: (c.cellForItem(at: p) as? TileCell)?.source)
        case .collection(let g): (tabBarController as? Tabs)?.push(g, from: (c.cellForItem(at: p) as? TileCell)?.source)
        case .new: (tabBarController as? Tabs)?.pushNew()
        case .artist(let a) where s.keeps: model.play(radio: a)
        case .artist(let a):
            let cell = c.cellForItem(at: p) as? TileCell
            (tabBarController as? Tabs)?.push(artist: a, from: s.entries[p.item].look == .face ? nil : cell?.source, photo: cell?.photo)
        }
    }

    func collectionView(_ c: UICollectionView, contextMenuConfigurationForItemsAt l: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let p = l.first else { return nil }
        let s = shelves[p.section]
        if s.isNone { return nil }
        if s.shape == .songs {
            let t = s.tracks[p.item]
            return UIContextMenuConfiguration(identifier: p as NSIndexPath, previewProvider: nil) { [weak self] _ in
                Model.menu(song: t) { self?.play(t) } add: { next in model.add(model.pick(t).map { [$0] } ?? [], next: next, from: (self?.list.cellForItem(at: p) as? SongTile)?.cover) }
            }
        }
        let go = s.shape == .faces ? Go.artist(s.near[p.item].name) : s.entries[p.item].go
        if go == .new { return nil }
        if go == .collection(.picked) {
            return UIContextMenuConfiguration(identifier: p as NSIndexPath, previewProvider: nil) { [weak self] _ in
                let l = model.picked
                return Model.menu { if let t = l.first { model.play(t, among: l) } } add: { next in model.add(l.compactMap(model.pick), next: next, from: self?.source(p)) }
            }
        }
        if s.keeps, case .artist(let a) = go {
            return UIContextMenuConfiguration(identifier: p as NSIndexPath, previewProvider: nil) { _ in
                UIMenu(children: [UIAction(title: "Play", image: UIImage(systemName: "play.fill")) { _ in model.play(radio: a) }] + Model.keeping(radio: a, tile: true))
            }
        }
        var record: Record?, artist: String?
        if case .record(let r) = go { record = r }
        if case .artist(let a) = go { artist = a }
        return UIContextMenuConfiguration(identifier: p as NSIndexPath, previewProvider: nil) { [weak self] _ in
            Model.menu(keep: record, artist: artist) { model.start(go) } add: { next in model.add(model.records(go).map { Portion(record: $0) }, next: next, from: self?.source(p)) }
        }
    }

    func collectionView(_ c: UICollectionView, contextMenuConfiguration m: UIContextMenuConfiguration, highlightPreviewForItemAt p: IndexPath) -> UITargetedPreview? { lifted(p) }
    /// Without this, the cover fades out and leaves a hole for a moment.
    func collectionView(_ c: UICollectionView, contextMenuConfiguration m: UIContextMenuConfiguration, dismissalPreviewForItemAt p: IndexPath) -> UITargetedPreview? { lifted(p) }

    private func lifted(_ p: IndexPath) -> UITargetedPreview? {
        let q = UIPreviewParameters()
        if let t = list.cellForItem(at: p) as? SongTile {
            q.backgroundColor = UIColor(white: 0.15, alpha: 1)
            q.visiblePath = UIBezierPath(roundedRect: t.contentView.bounds.insetBy(dx: -8, dy: 0), cornerRadius: 14)
            return UITargetedPreview(view: t.contentView, parameters: q)
        }
        guard let v = source(p), v.window != nil else { return nil }
        q.backgroundColor = .clear
        q.visiblePath = UIBezierPath(roundedRect: v.bounds, cornerRadius: v.layer.cornerRadius > coverCorner ? v.layer.cornerRadius : coverCorner)
        return UITargetedPreview(view: v, parameters: q)
    }

    private func source(_ p: IndexPath) -> UIView? {
        let c = list.cellForItem(at: p)
        return (c as? TileCell)?.source ?? (c as? FaceCell)?.face
    }

    func numberOfSections(in c: UICollectionView) -> Int { shelves.count }
    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { shelves[s].size }

    func collectionView(_ c: UICollectionView, cellForItemAt p: IndexPath) -> UICollectionViewCell {
        let s = shelves[p.section]
        if s.shape == .songs {
            let t = c.dequeueReusableCell(withReuseIdentifier: "song", for: p) as! SongTile
            t.show(s.tracks[p.item], alone: listsSongs)
            return t
        }
        if s.shape == .faces {
            let t = c.dequeueReusableCell(withReuseIdentifier: "face", for: p) as! FaceCell
            t.show(s.near[p.item])
            return t
        }
        if s.isNone {
            let n = c.dequeueReusableCell(withReuseIdentifier: "none", for: p) as! NoneCell
            n.onClear = { [weak self] in self?.sift?.clear() }
            return n
        }
        let t = c.dequeueReusableCell(withReuseIdentifier: "tile", for: p) as! TileCell
        t.show(s.entries[p.item], keeps: s.keeps)
        return t
    }

    func collectionView(_ c: UICollectionView, viewForSupplementaryElementOfKind k: String, at p: IndexPath) -> UICollectionReusableView {
        let v = c.dequeueReusableSupplementaryView(ofKind: k, withReuseIdentifier: k, for: p)
        if let n = v as? NameCell { n.show(shelves[p.section].name, shelves[p.section].count, shelves[p.section].shape == .grid ? sift?.buttons ?? [] : [], here: shelves[p.section].keeps, open: shelves[p.section].list.map { t in { [weak self] in (self?.tabBarController as? Tabs)?.push(list: t) } }) }
        if let h = v as? HeadCell {
            h.show(heading, count, sift?.buttons ?? buttons, deep: deep)
            h.line.attributedText = line
            h.line.accessibilityLabel = line?.string.replacing("\u{FFFC}", with: "").trimmingCharacters(in: .whitespaces)
            h.away = titleAway
            h.onBack = { [weak self] in self?.navigationController?.popViewController(animated: true) }
        }
        return v
    }

    func collectionView(_ c: UICollectionView, prefetchItemsAt l: [IndexPath]) {
        for p in l where shelves.indices.contains(p.section) && shelves[p.section].entries.indices.contains(p.item) {
            if let f = shelves[p.section].entries[p.item].photo { if model.art.ready(photo: f) == nil { Task { _ = await model.art.load(photo: f) } }; continue }
            for a in shelves[p.section].entries[p.item].covers.prefix(4) where model.art.ready(a, ArtStore.small) == nil { Task { _ = await model.art.load(a, ArtStore.small) } }
        }
    }

    func play(_ t: Track) { model.play(t) }
    var listsSongs: Bool { false }
    var line: NSAttributedString? { nil }

    var lead: (kind: String, height: CGFloat) { ("head", HeadCell.high) }

    /// What's above has another height now. The page doesn't scroll to make up for it.
    func relay() {
        let y = list.contentOffset.y
        list.setCollectionViewLayout(layout(), animated: false)
        list.layoutIfNeeded()
        let low = -list.adjustedContentInset.top
        list.contentOffset.y = min(max(y, low), max(low, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom))
    }

    private func layout() -> UICollectionViewLayout {
        let n = across, lead = lead, config = UICollectionViewCompositionalLayoutConfiguration()
        config.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(lead.height)), elementKind: lead.kind, alignment: .top)]
        config.boundarySupplementaryItems[0].contentInsets = .init(top: 0, leading: 20, bottom: 0, trailing: 20)
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] i, _ in
            guard let self, shelves.indices.contains(i) else { return nil }
            let shelf = shelves[i]
            let size = { (w: NSCollectionLayoutDimension, h: CGFloat) in NSCollectionLayoutSize(widthDimension: w, heightDimension: .absolute(h)) }
            let s: NSCollectionLayoutSection
            switch shelf.shape {
            case .hero:
                s = NSCollectionLayoutSection(group: .vertical(layoutSize: size(.fractionalWidth(1), TileCell.hero), subitems: [.init(layoutSize: size(.fractionalWidth(1), TileCell.hero))]))
            case .row:
                s = NSCollectionLayoutSection(group: .horizontal(layoutSize: size(.absolute(TileCell.wide), TileCell.wide + 4 + TileCell.under), subitems: [.init(layoutSize: size(.absolute(TileCell.wide), TileCell.wide + 4 + TileCell.under))]))
                s.interGroupSpacing = 14
                s.orthogonalScrollingBehavior = .continuous
            case .songs:
                s = NSCollectionLayoutSection(group: .vertical(layoutSize: size(.fractionalWidth(1), SongTile.high), subitems: [.init(layoutSize: size(.fractionalWidth(1), SongTile.high))]))
            case .faces:
                s = NSCollectionLayoutSection(group: .horizontal(layoutSize: size(.absolute(FaceCell.side), FaceCell.high), subitems: [.init(layoutSize: size(.absolute(FaceCell.side), FaceCell.high))]))
                s.interGroupSpacing = 16
                s.orthogonalScrollingBehavior = .continuous
            case .grid where shelf.isNone:
                s = NSCollectionLayoutSection(group: .vertical(layoutSize: size(.fractionalWidth(1), 114 + Type.tall(106, 20)), subitems: [.init(layoutSize: size(.fractionalWidth(1), 114 + Type.tall(106, 20)))]))
            case .grid:
                let gap = Self.gap(n), side = side(n), h = side + (side < 90 ? 0 : TileCell.under)
                let g = NSCollectionLayoutGroup.horizontal(layoutSize: size(.fractionalWidth(1), h), repeatingSubitem: .init(layoutSize: size(.absolute(side), h)), count: n)
                g.interItemSpacing = .fixed(gap)
                s = NSCollectionLayoutSection(group: g)
                s.interGroupSpacing = n == 4 ? 10 : 20
            }
            s.contentInsets = .init(top: shelf.name.isEmpty ? 14 : 2, leading: 20, bottom: 0, trailing: 20)
            if !shelf.name.isEmpty {
                s.contentInsets.bottom = 0
                s.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(layoutSize: size(.fractionalWidth(1), 27 + Type.tall(27, 22)), elementKind: "name", alignment: .top)]
            }
            return s
        }, configuration: config)
    }

    func side(_ n: Int) -> CGFloat { ((list.bounds.width - 40 - Self.gap(n) * CGFloat(n - 1)) / CGFloat(n)).rounded(.down) }
    private static func gap(_ n: Int) -> CGFloat { n == 4 ? 10 : 14 }

    func isGrid(_ section: Int) -> Bool { shelves[safe: section].map { $0.shape == .grid && !$0.isNone } ?? false }

    func lay(_ n: Int) {
        across = n
        list.setCollectionViewLayout(layout(), animated: false)
        list.layoutIfNeeded()
    }

    static func keep(across n: Int) {
        across = n
        settings.set(n, forKey: "across")
    }
}

final class SongsPage: Page {
    init() { super.init(Collection.picked.title, deep: true) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() { super.viewDidLoad(); settle() }

    override var listsSongs: Bool { true }
    override var bareWords: String? { nil }
    override var lead: (kind: String, height: CGFloat) { ("head", HeadCell.high + HeadCell.under) }
    override func play(_ t: Track) { model.play(t, among: model.picked) }
    override func regather() { settle() }

    /// With the last song gone, there's nothing to stay for.
    func settle() {
        let l = model.picked
        revise([Shelf(shape: .songs, tracks: l)])
        if l.isEmpty, let n = navigationController, n.topViewController === self { n.popViewController(animated: true) }
    }

    override var line: NSAttributedString? {
        let l = model.picked, here = l.count { model.downloads.mark($0) == .here }, s = NSMutableAttributedString()
        if let i = UIImage(systemName: "arrow.down.circle.fill", withConfiguration: UIImage.SymbolConfiguration(font: .round(15, .semibold)))?.withRenderingMode(.alwaysTemplate) { s.append(NSAttributedString(attachment: NSTextAttachment(image: i))) }
        s.append(NSAttributedString(string: "\u{2009} " + (here == l.count ? "\(here) downloaded" : "\(here) of \(l.count) downloaded")))
        return s
    }

    override func updateProperties() {
        super.updateProperties()
        let t = line
        guard !model.picked.isEmpty, let l = (list.visibleSupplementaryViews(ofKind: "head").first as? HeadCell)?.line else { return }
        l.attributedText = t
        l.accessibilityLabel = t?.string.replacing("\u{FFFC}", with: "").trimmingCharacters(in: .whitespaces)
    }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
