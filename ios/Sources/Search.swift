import UIKit

/// Somewhere a cover can grow out of and go back to.
protocol Covers: UIViewController {
    func cover(_ r: Record) -> UIView?
    /// The record beside this one, for swiping in Room.
    func beside(_ r: Record, _ by: Int) -> Record?
}

/// Solid black, with results as you type. The field and its button are Apple's.
final class SearchPage: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating, Covers {
    private let list = UITableView(frame: .zero, style: .plain), none = label(.round(17), grey, lines: 0), search = UISearchController()
    private var hits: [Hit] = [], text = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        definesPresentationContext = true
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        search.searchBar.placeholder = "Search"
        search.searchBar.autocorrectionType = .no
        search.searchBar.autocapitalizationType = .none
        search.searchBar.spellCheckingType = .no
        search.searchBar.returnKeyType = .search
        navigationItem.searchController = search
        list.frame = view.bounds
        list.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        list.backgroundColor = .black
        list.separatorStyle = .none
        list.rowHeight = HitCell.high
        // Apple keeps an empty title bar here.
        list.contentInset.top = -40
        list.showsVerticalScrollIndicator = false
        list.keyboardDismissMode = .onDrag
        list.dataSource = self
        list.delegate = self
        list.register(HitCell.self, forCellReuseIdentifier: "hit")
        none.isHidden = true
        for v in [list, none] { view.addSubview(v) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        none.frame = CGRect(x: 20, y: view.safeAreaInsets.top - 28, width: view.bounds.width - 40, height: none.sizeThatFits(CGSize(width: view.bounds.width - 40, height: 400)).height)
    }

    var words: String { search.searchBar.text ?? "" }
    func look(for words: String) {
        navigationController?.popToRootViewController(animated: false)
        loadViewIfNeeded()
        search.isActive = true
        search.searchBar.text = words
        updateSearchResults(for: search)
    }

    func updateSearchResults(for c: UISearchController) {
        let t = (c.searchBar.text ?? "").trimmingCharacters(in: .whitespaces)
        guard t != text else { return }
        text = t
        find()
    }

    /// Without a connection, only what's on this phone.
    private func find() {
        let t = text, l: [Hit] = t.isEmpty ? [] : (try? model.engine.now("search", ["text": t, "limit": 30])) ?? []
        hits = l.filter { model.lists.byID[$0.album] != nil && can($0) }
        none.text = model.offline ? "Nothing you've downloaded matches." : "Nothing in your library matches."
        view.setNeedsLayout()
        none.isHidden = t.isEmpty || !hits.isEmpty
        list.reloadData()
        list.contentOffset.y = -list.adjustedContentInset.top
    }

    private var wasOff = model.offline
    override func updateProperties() {
        super.updateProperties()
        guard model.offline != wasOff else { return }
        wasOff.toggle()
        UIView.transition(with: view, duration: 0.3 * slow, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.find() }
    }

    private func can(_ h: Hit) -> Bool {
        guard model.offline else { return true }
        return switch found(h) {
        case .go(let g): model.can(g)
        case .song(let r, let i): model.songs(r)[safe: i].map(model.downloads.has) ?? false
        case nil: false
        }
    }

    // MARK: Results

    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { hits.count }
    func tableView(_ t: UITableView, cellForRowAt p: IndexPath) -> UITableViewCell {
        let c = t.dequeueReusableCell(withIdentifier: "hit", for: p) as! HitCell
        var song: Track?
        if case .song(let r, let i) = found(hits[p.row]) { song = model.songs(r)[safe: i] }
        c.show(hits[p.row], song)
        return c
    }

    private enum Found { case go(Go), song(Record, Int) }
    private func found(_ h: Hit) -> Found? {
        guard let a = model.lists.byID[h.album] else { return nil }
        switch h.kind {
        case .artist: return .go(.artist(h.source))
        case .record: return .go(.record(Lists.record(a)))
        case .song: return .song(Lists.record(a), h.n)
        case .playlist: return model.lists.library.playlists.first { $0.id == h.source }.map { .go(.record(model.lists.record($0))) }
        case .collection: return model.lists.library.collections.first { $0.id == h.source }.map { .go(.collection($0)) }
        }
    }

    func tableView(_ t: UITableView, didSelectRowAt p: IndexPath) {
        guard let f = found(hits[p.row]) else { return }
        chosen = p
        search.searchBar.endEditing(true)
        t.deselectRow(at: p, animated: false)
        let cell = t.cellForRow(at: p) as? HitCell, cover = cell?.cover, tabs = tabBarController as? Tabs
        switch f {
        case .song(let r, let i): Touch.tap(); model.begin([r], at: i); model.open(r, from: self)
        case .go(.record(let r)): model.open(r, from: self)
        case .go(.artist(let a)): tabs?.push(artist: a, photo: cell?.photo)
        case .go(.collection(let c)): tabs?.push(c.title, model.lists.inside(c), from: cover)
        }
    }

    func tableView(_ t: UITableView, contextMenuConfigurationForRowAt p: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let f = found(hits[p.row]) else { return nil }
        var record: Record?, song: Track?, artist: String?
        if case .go(.artist(let a)) = f { artist = a }
        if case .go(.record(let r)) = f { record = r }
        if case .song(let r, let i) = f { song = model.songs(r)[safe: i] }
        return UIContextMenuConfiguration(identifier: p as NSIndexPath, previewProvider: nil) { [weak self] _ in
            Model.menu(keep: record, song: song, artist: artist) {
                switch f {
                case .go(let g): model.start(g)
                case .song(let r, let i): model.begin([r], at: i)
                }
            } add: { next in
                let l = switch f {
                case .go(let g): model.records(g).flatMap(model.waiting)
                case .song(let r, let i): model.waiting(r).filter { $0.index == i }
                }
                model.add(l, next: next, from: (self?.list.cellForRow(at: p) as? HitCell)?.cover)
            }
        }
    }

    func tableView(_ t: UITableView, previewForHighlightingContextMenuWithConfiguration m: UIContextMenuConfiguration) -> UITargetedPreview? { lifted(m) }
    func tableView(_ t: UITableView, previewForDismissingContextMenuWithConfiguration m: UIContextMenuConfiguration) -> UITargetedPreview? { lifted(m) }
    private func lifted(_ m: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let p = m.identifier as? IndexPath, let v = list.cellForRow(at: p)?.contentView, v.window != nil else { return nil }
        let q = UIPreviewParameters()
        q.backgroundColor = UIColor(white: 0.15, alpha: 1)
        q.visiblePath = UIBezierPath(roundedRect: v.bounds.insetBy(dx: 10, dy: 0), cornerRadius: 16)
        return UITargetedPreview(view: v, parameters: q)
    }

    // MARK: Room

    /// The row you tapped, because a song and its album share a cover.
    private var chosen: IndexPath?
    func cover(_ r: Record) -> UIView? {
        func fits(_ h: Hit) -> Bool {
            switch found(h) {
            case .go(.record(let x)), .song(let x, _): x == r
            default: false
            }
        }
        guard view.window != nil, let i = chosen.map(\.row).flatMap({ hits.indices.contains($0) && fits(hits[$0]) ? $0 : nil }) ?? hits.firstIndex(where: fits) else { return nil }
        return (list.cellForRow(at: IndexPath(row: i, section: 0)) as? HitCell)?.cover
    }
    func beside(_ r: Record, _ by: Int) -> Record? { nil }
}

/// One result: its cover, its name, what it's from, and what it is.
private final class HitCell: UITableViewCell {
    static var high: CGFloat { 22 + Type.tall(22, 17) + Type.tall(20, 15) }
    let cover = CoverView()
    /// The artist's photo, once it's here.
    var photo: UIImage? { hasPhoto ? cover.image : nil }
    private var hasPhoto = false
    private let title = label(.round(17, .semibold)), sub = label(.round(15), grey), kind = label(.round(15), grey), mark = SongMark()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        mark.colour = grey
        mark.changed = { [weak self] in self?.setNeedsLayout() }
        for v in [cover, title, sub, kind, mark] { contentView.addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setHighlighted(_ on: Bool, animated: Bool) {
        super.setHighlighted(on, animated: animated)
        if contentView.alpha != (on ? 0.6 : 1) { spring(0.2) { self.contentView.alpha = on ? 0.6 : 1 } }
    }

    override var accessibilityValue: String? { get { mark.words } set {} }

    func show(_ h: Hit, _ song: Track?) {
        mark.track = song
        guard let a = model.lists.byID[h.album] else { return }
        let face = h.kind == .artist ? model.lists.library.artists.first { $0.name == h.source }?.photo : nil
        hasPhoto = face != nil
        if let face { cover.show(photo: face) } else { cover.show(a) }
        cover.layer.cornerRadius = h.kind == .artist ? 24 : coverCorner
        title.text = h.title
        sub.text = switch h.kind {
        case .artist, .collection: Lists.count(h.n, "album")
        case .playlist: Lists.count(h.n, "song")
        case .record: a.artist
        case .song: "\(a.artist), \(a.title)"
        }
        kind.text = h.kind == .record ? "Album" : h.kind.rawValue.capitalized
        accessibilityLabel = [h.title, sub.text!, kind.text!].joined(separator: ", ")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Large text needs the width more than it needs to say what kind of thing it is.
        kind.isHidden = Type.isLarge
        let w = contentView.bounds.width, h = contentView.bounds.height, k = kind.isHidden ? -14 : kind.intrinsicContentSize.width, x: CGFloat = 82, m = mark.isHidden ? 0 : SongMark.side + 8, room = w - 20 - k - 14 - m - x, one = Type.tall(22, 17), two = Type.tall(20, 15)
        mark.center = CGPoint(x: w - 20 - max(0, k) - (k > 0 ? 8 : 0) - SongMark.side / 2, y: h / 2)
        cover.frame = CGRect(x: 20, y: (h - 48) / 2, width: 48, height: 48)
        kind.frame = CGRect(x: w - 20 - k, y: (h - two) / 2, width: k, height: two)
        title.frame = CGRect(x: x, y: 11, width: room, height: one)
        sub.frame = CGRect(x: x, y: 11 + one, width: room, height: two)
    }
}
