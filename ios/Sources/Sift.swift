import UIKit

final class Sift {
    let filter: Filter
    var changed: () -> Void = {}
    private let of: PageList, sorts: [Sort], kept: String?, least: Int
    private(set) var sort: Sort
    private var whole = 0
    private let filterButton = MenuButton.round("line.3.horizontal.decrease", Say.filter), sortButton = MenuButton.round("arrow.up.arrow.down", Say.sort)

    /// `kept` is the name the order is remembered under for next time. Filters always start off.
    init(_ sorts: [Sort] = [], first: Sort = .artist, kept: String? = nil, least: Int = 12, of: PageList) {
        (self.sorts, self.kept, self.least, self.of) = (sorts, kept, least, of)
        filter = Filter(least: least)
        sort = kept.flatMap(settings.string).flatMap(Sort.init) ?? first
        filter.changed = { [weak self] in self?.changed() }
        for b in [filterButton, sortButton] { b.showsMenuAsPrimaryAction = true }
    }

    static func of(_ t: Tab) -> Sift? {
        let three = [Sort.artist, .added, .played]
        return switch t {
        case .home: nil
        case .albums: Sift(Sort.allCases, kept: "sort", of: .albums)
        case .artists: Sift(three, kept: "artistsSort", least: .max, of: .artists)
        case .playlists: Sift(three, first: .played, kept: "playlistsSort", least: .max, of: .playlists)
        case .collections: Sift(three, kept: "collectionsSort", least: .max, of: .collections)
        }
    }

    func entries() -> [Entry] {
        var l = model.here(model.entries(of, sort, filter))
        if case .playlists = of, !l.isEmpty, !model.offline { l.append(.new) }
        whole = l.isEmpty && !filter.isOn ? 0 : max(whole, filter.total)
        refresh()
        return l
    }

    var buttons: [UIButton] { (filter.isWorthIt ? [filterButton] : []) + (!sorts.isEmpty && whole >= min(least, 4) ? [sortButton] : []) }

    var isNarrow: Bool { filter.isOn }

    func clear() { filter.clear() }

    private func pick(_ s: Sort) {
        sort = s
        if let kept { settings.set(s.rawValue, forKey: kept) }
        changed()
    }

    private func refresh() {
        filterButton.lit = filter.isOn
        filterButton.accessibilityValue = filter.isOn ? filter.chosen.map(\.name).joined(separator: ", ") : nil
        sortButton.accessibilityValue = name(sort)
        filterButton.put(filterMenu())
        sortButton.put(sortMenu())
    }

    private func name(_ s: Sort) -> String { s == .artist && !sorts.contains(.title) ? Say.name : s.name }

    private func sortMenu() -> UIMenu {
        UIMenu(identifier: .init("sort"), children: sorts.map { s in UIAction(title: name(s), state: s == sort ? .on : .off) { [weak self] _ in self?.pick(s) } })
    }

    private func filterMenu() -> UIMenu {
        let f = filter
        func item(_ t: String, _ n: Int, _ on: Bool, _ act: @escaping () -> Void) -> UIAction {
            UIAction(title: t, subtitle: Say.albums(n), attributes: n == 0 && !on ? [.keepsMenuPresented, .disabled] : .keepsMenuPresented, state: on ? .on : .off) { _ in act() }
        }
        func part(_ t: String, _ chosen: [String], _ l: [UIAction]) -> [UIMenu] {
            l.isEmpty ? [] : [UIMenu(title: t, subtitle: chosen.isEmpty ? nil : chosen.joined(separator: ", "), identifier: .init(t), children: l)]
        }
        let genres = part(Say.genre, f.genreList.map(\.id).filter(f.genres.contains), f.genreList.map { g in item(g.id, g.count, f.genres.contains(g.id)) { f.toggle(genre: g.id) } })
        let decades = part(Say.decade, f.decadeList.filter { f.decades.contains($0.decade) }.map(\.id), f.decadeList.map { d in item(d.id, d.count, f.decades.contains(d.decade)) { f.toggle(decade: d.decade) } })
        let only = UIMenu(title: Say.onlyShow, identifier: .init("only"), options: .displayInline, children: [
            item(Say.downloaded, f.downloadedCount, f.downloaded) { f.toggleDownloaded() },
            item(Say.notPlayed, f.unplayedCount, f.unplayed) { f.toggleUnplayed() }, item(Say.lossless, f.losslessCount, f.lossless) { f.toggleLossless() }])
        let clear = UIAction(title: Say.clearFilters, image: UIImage(systemName: "xmark"), attributes: f.isOn ? [] : .disabled) { _ in f.clear() }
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

final class NoneCell: UICollectionViewCell {
    private let words = label(.round(20, .semibold)), clear = UIButton(type: .system)
    var onClear: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        words.text = Say.nothingMatches
        words.textAlignment = .center
        clear.configuration = .glass()
        clear.configuration?.cornerStyle = .capsule
        clear.configuration?.attributedTitle = AttributedString(Say.clearFilters, attributes: AttributeContainer([.font: UIFont.round(16, .semibold)]))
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
