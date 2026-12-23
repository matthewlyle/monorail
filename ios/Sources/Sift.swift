import UIKit

/// How a page's albums are ordered and what's left out, with the round buttons that change it.
final class Sift {
    let filter: Filter
    var changed: () -> Void = {}
    private let source: (Sort, Bool) -> [Entry], sorts: [Sort], kept: String?, least: Int
    private(set) var sort: Sort
    private(set) var hides = false
    private var whole = 0
    private let filterButton = MenuButton.round("line.3.horizontal.decrease", "Filter"), sortButton = MenuButton.round("arrow.up.arrow.down", "Sort")

    /// `kept` is the name the order is remembered under for next time. Filters always start off.
    init(_ sorts: [Sort] = [], first: Sort = .artist, kept: String? = nil, least: Int = 12, _ source: @escaping (Sort, Bool) -> [Entry]) {
        (self.sorts, self.kept, self.least, self.source) = (sorts, kept, least, source)
        filter = Filter(least: least)
        sort = kept.flatMap(settings.string).flatMap(Sort.init) ?? first
        hides = kept == Self.albums && settings.bool(forKey: "hidesSingles")
        filter.isPlayed = { model.isPlayed($0) }
        filter.isDownloaded = { model.downloads.whole.contains($0.id) }
        filter.changed = { [weak self] in self?.changed() }
        for b in [filterButton, sortButton] { b.showsMenuAsPrimaryAction = true }
    }

    /// The albums' own, the only list that can leave out singles.
    private static let albums = "sort"
    private var hasSingles: Bool { sorts.contains(.title) }

    static func of(_ t: Tab) -> Sift? {
        let three = [Sort.artist, .added, .played]
        return switch t {
        case .home: nil
        case .albums: Sift(Sort.allCases, kept: albums) { model.lists.albums($0, hidesSingles: $1) }
        case .artists: Sift(three, kept: "artistsSort", least: .max) { s, _ in model.lists.artists(s) }
        case .playlists: Sift(three, first: .played, kept: "playlistsSort", least: .max) { s, _ in model.lists.playlists(s, heard: model.heardPlaylists) }
        case .collections: Sift(three, kept: "collectionsSort", least: .max) { s, _ in model.lists.collections(s) }
        }
    }

    /// What the page shows now.
    func entries() -> [Entry] {
        let all = model.here(source(sort, hides))
        whole = max(whole, all.count)
        filter.all = all.compactMap(\.covers.first)
        filter.count()
        refresh()
        return filter.isOn ? all.filter { $0.covers.first.map(filter.passes) ?? false } : all
    }

    /// A page you can see at a glance doesn't need them.
    var buttons: [UIButton] { (filter.isWorthIt || hides && whole >= least ? [filterButton] : []) + (!sorts.isEmpty && whole >= min(least, 4) ? [sortButton] : []) }

    /// Something may be left out.
    var isNarrow: Bool { filter.isOn || hides }

    func clear() {
        let hid = hides
        if hid { hides = false; keep() }
        if filter.isOn { filter.clear() } else if hid { changed() }
    }

    private func pick(_ s: Sort) { sort = s; keep(); changed() }
    private func hide() { hides.toggle(); keep(); changed() }
    private func keep() {
        guard let kept else { return }
        settings.set(sort.rawValue, forKey: kept)
        if hasSingles { settings.set(hides, forKey: "hidesSingles") }
    }

    // MARK: Menus

    private func refresh() {
        filterButton.lit = filter.isOn
        filterButton.accessibilityValue = filter.isOn ? filter.chosen.map(\.name).joined(separator: ", ") : nil
        sortButton.accessibilityValue = name(sort)
        filterButton.put(filterMenu())
        sortButton.put(sortMenu())
    }

    private func name(_ s: Sort) -> String { s == .artist && !hasSingles ? "Name" : s.rawValue }

    private func sortMenu() -> UIMenu {
        let l = sorts.map { s in UIAction(title: name(s), state: s == sort ? .on : .off) { [weak self] _ in self?.pick(s) } }
        let h = UIAction(title: "Hide singles and EPs", state: hides ? .on : .off) { [weak self] _ in self?.hide() }
        return UIMenu(identifier: .init("sort"), children: [UIMenu(identifier: .init("orders"), options: .displayInline, children: l)] + (hasSingles ? [h] : []))
    }

    private func filterMenu() -> UIMenu {
        let f = filter
        func item(_ t: String, _ n: Int, _ on: Bool, _ act: @escaping () -> Void) -> UIAction {
            UIAction(title: t, subtitle: Lists.count(n, "album"), attributes: n == 0 && !on ? [.keepsMenuPresented, .disabled] : .keepsMenuPresented, state: on ? .on : .off) { _ in act() }
        }
        func part(_ t: String, _ chosen: [String], _ l: [UIAction]) -> [UIMenu] {
            l.isEmpty ? [] : [UIMenu(title: t, subtitle: chosen.isEmpty ? nil : chosen.joined(separator: ", "), identifier: .init(t), children: l)]
        }
        let genres = part("Genre", f.genreList.map(\.id).filter(f.genres.contains), f.genreList.map { g in item(g.id, g.count, f.genres.contains(g.id)) { f.toggle(genre: g.id) } })
        let decades = part("Decade", f.decadeList.filter { f.decades.contains($0.decade) }.map(\.id), f.decadeList.map { d in item(d.id, d.count, f.decades.contains(d.decade)) { f.toggle(decade: d.decade) } })
        let only = UIMenu(title: "Only show", identifier: .init("only"), options: .displayInline, children: [
            item("Downloaded", f.downloadedCount, f.downloaded) { f.toggleDownloaded() },
            item("Not played", f.unplayedCount, f.unplayed) { f.toggleUnplayed() }, item("Lossless", f.losslessCount, f.lossless) { f.toggleLossless() }])
        let clear = UIAction(title: "Clear filters", image: UIImage(systemName: "xmark"), attributes: f.isOn ? [] : .disabled) { _ in f.clear() }
        return UIMenu(identifier: .init("filter"), children: genres + decades + [only, clear])
    }
}

/// Its menu can stay open while you choose, so what's in it changes too. A new menu would close the part you're in.
final class MenuButton: UIButton {
    private var isOpen = false, later: UIMenu?

    func put(_ m: UIMenu) {
        guard isOpen else { menu = m; return }
        later = m
        func find(_ id: UIMenu.Identifier, _ m: UIMenu) -> UIMenu? { m.identifier == id ? m : m.children.lazy.compactMap { ($0 as? UIMenu).flatMap { find(id, $0) } }.first }
        contextMenuInteraction?.updateVisibleMenu { find($0.identifier, m) ?? $0 }
    }

    override func contextMenuInteraction(_ i: UIContextMenuInteraction, willDisplayMenuFor c: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(i, willDisplayMenuFor: c, animator: animator)
        isOpen = true
    }
    override func contextMenuInteraction(_ i: UIContextMenuInteraction, willEndFor c: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(i, willEndFor: c, animator: animator)
        isOpen = false
        if let later { menu = later }
        later = nil
    }
}

extension UIButton {
    /// A round glass button with a symbol in it.
    static func round(_ icon: String, _ name: String) -> Self {
        let b = Self(type: .system)
        b.configuration = .glass()
        b.configuration?.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        b.configuration?.cornerStyle = .capsule
        b.accessibilityLabel = name
        // The symbol keeps its size, so holding it with large text shows it larger.
        b.showsLargeContentViewer = true
        b.largeContentTitle = name
        b.addInteraction(UILargeContentViewerInteraction())
        return b
    }

    /// White while something is chosen.
    var lit: Bool {
        get { configuration?.baseBackgroundColor == .white }
        set {
            guard newValue != lit, let was = configuration else { return }
            var c: UIButton.Configuration = newValue ? .prominentGlass() : .glass()
            c.image = was.image
            c.cornerStyle = was.cornerStyle
            if newValue { c.baseBackgroundColor = .white; c.baseForegroundColor = .black }
            configuration = c
        }
    }
}

/// What's there when nothing passes.
final class NoneCell: UICollectionViewCell {
    private let words = label(.round(20, .semibold)), clear = UIButton(type: .system)
    var onClear: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        words.text = "Nothing matches."
        words.textAlignment = .center
        clear.configuration = .glass()
        clear.configuration?.cornerStyle = .capsule
        clear.configuration?.attributedTitle = AttributedString("Clear filters", attributes: AttributeContainer([.font: UIFont.round(16, .semibold)]))
        clear.addAction(UIAction { [weak self] _ in self?.onClear() }, for: .touchUpInside)
        for v in [words, clear] { contentView.addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width, b = clear.intrinsicContentSize.width
        let h = Type.tall(26, 20)
        words.frame = CGRect(x: 0, y: 70, width: w, height: h)
        clear.frame = CGRect(x: (w - b) / 2, y: 86 + h, width: b, height: max(44, clear.intrinsicContentSize.height))
    }
}

/// Counts to its new number, as it does when you change tab.
final class Count: UILabel {
    private var running: Task<Void, Never>?, shown: Int?

    func show(_ n: Int?, moving: Bool = false) {
        running?.cancel()
        guard moving, !model.calm, let from = shown, let n, n != from else { shown = n; text = n?.formatted(); superview?.setNeedsLayout(); return }
        running = Task { [weak self] in
            for k in 1...18 {
                try? await Task.sleep(for: .milliseconds(18 * slow))
                guard !Task.isCancelled, let self else { return }
                shown = from + Int((Double(n - from) * (1 - pow(1 - Double(k) / 18, 3))).rounded())
                text = shown?.formatted()
                superview?.setNeedsLayout()
            }
        }
    }
}
