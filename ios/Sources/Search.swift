import UIKit

/// Somewhere a cover can grow out of and go back to.
protocol Covers: UIViewController {
    func cover(_ r: Record) -> UIView?
    /// The record beside this one, for swiping in Room.
    func beside(_ r: Record, _ by: Int) -> Record?
}

/// Solid black, with results as you type. The field and its button are Apple's.
final class SearchPage: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating, Covers {
    private let list = UITableView(frame: .zero, style: .plain), none = label(.round(17), grey), search = UISearchController()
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
        list.rowHeight = 64
        // Apple keeps an empty title bar here.
        list.contentInset.top = -40
        list.showsVerticalScrollIndicator = false
        list.keyboardDismissMode = .onDrag
        list.dataSource = self
        list.delegate = self
        list.register(HitCell.self, forCellReuseIdentifier: "hit")
        none.text = "Nothing in your library matches."
        none.isHidden = true
        for v in [list, none] { view.addSubview(v) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        none.frame = CGRect(x: 20, y: view.safeAreaInsets.top - 28, width: view.bounds.width - 40, height: 24)
    }

    func updateSearchResults(for c: UISearchController) {
        let t = (c.searchBar.text ?? "").trimmingCharacters(in: .whitespaces)
        guard t != text else { return }
        text = t
        let l: [Hit] = t.isEmpty ? [] : (try? model.engine.now("search", ["text": t, "limit": 30])) ?? []
        hits = l.filter { model.lists.byID[$0.album] != nil }
        none.isHidden = t.isEmpty || !hits.isEmpty
        list.reloadData()
        list.contentOffset.y = -list.adjustedContentInset.top
    }

    // MARK: Results

    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { hits.count }
    func tableView(_ t: UITableView, cellForRowAt p: IndexPath) -> UITableViewCell {
        let c = t.dequeueReusableCell(withIdentifier: "hit", for: p) as! HitCell
        c.show(hits[p.row])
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
        let can = switch f { case .go(.record(let r)): model.can(r); case .song(let r, let i): model.songs(r)[safe: i].map(model.canPlay) ?? false; default: true }
        guard can else { return model.refuse(t.cellForRow(at: p)) }
        chosen = p
        search.searchBar.endEditing(true)
        let cover = (t.cellForRow(at: p) as? HitCell)?.cover, tabs = tabBarController as? Tabs
        switch f {
        case .song(let r, let i): model.begin([r], at: i); model.open(r, from: self)
        case .go(.record(let r)): model.open(r, from: self)
        case .go(.artist(let a)): tabs?.push(artist: a, from: cover)
        case .go(.collection(let c)): tabs?.push(c.title, model.lists.inside(c), from: cover)
        }
    }

    func tableView(_ t: UITableView, contextMenuConfigurationForRowAt p: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let f = found(hits[p.row]) else { return nil }
        var record: Record?
        switch f {
        case .go(let g): guard model.can(g) else { return nil }; if case .record(let r) = g { record = r }
        case .song(let r, let i): guard model.songs(r)[safe: i].map(model.canPlay) ?? false else { return nil }
        }
        return UIContextMenuConfiguration(identifier: p as NSIndexPath, previewProvider: nil) { [weak self] _ in
            Model.menu(keep: record) {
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
    let cover = CoverView()
    private let title = label(.round(17, .semibold)), sub = label(.round(15), grey), kind = label(.round(15), grey)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        for v in [cover, title, sub, kind] { contentView.addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setHighlighted(_ on: Bool, animated: Bool) {
        super.setHighlighted(on, animated: animated)
        if contentView.alpha != (on ? 0.6 : 1) { spring(0.2) { self.contentView.alpha = on ? 0.6 : 1 } }
    }

    func show(_ h: Hit) {
        guard let a = model.lists.byID[h.album] else { return }
        cover.show(a)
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
        (hit, dimmed) = (h, nil)
        setNeedsUpdateProperties()
        setNeedsLayout()
    }

    private var hit: Hit?, dimmed: Bool?
    override func updateProperties() {
        super.updateProperties()
        guard let h = hit else { return }
        let on = !can(h)
        guard on != dimmed else { return }
        contentView.dim(on, [cover, title, sub, kind], covers: [cover], moving: dimmed != nil)
        dimmed = on
    }

    private func can(_ h: Hit) -> Bool {
        guard model.offline, let a = model.lists.byID[h.album] else { return true }
        return switch h.kind {
        case .artist: model.can(.artist(h.source))
        case .record: model.can(Lists.record(a))
        case .song: model.songs(Lists.record(a))[safe: h.n].map(model.downloads.has) ?? false
        case .playlist: model.lists.library.playlists.first { $0.id == h.source }.map { model.can(model.lists.record($0)) } ?? false
        case .collection: model.lists.library.collections.first { $0.id == h.source }.map { model.can(.collection($0)) } ?? false
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width, k = kind.intrinsicContentSize.width, x: CGFloat = 82, room = w - 20 - k - 14 - x
        cover.frame = CGRect(x: 20, y: 8, width: 48, height: 48)
        kind.frame = CGRect(x: w - 20 - k, y: 22, width: k, height: 20)
        title.frame = CGRect(x: x, y: 11, width: room, height: 22)
        sub.frame = CGRect(x: x, y: 33, width: room, height: 20)
    }
}
