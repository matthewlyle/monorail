import UIKit

/// Apple's own tab bar, with the playing record in its own glass above it.
final class Tabs: UITabBarController, UITabBarControllerDelegate, UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    private let pages: [Page], items: [UITab], find: UISearchTab
    let bar = Bar(), flight = TitleFlight()
    private var titleWas: TitleFlight.Shown?
    private var pageWas: UIView?
    private let notice = label(.round(13, .semibold, upTo: 17), grey)
    private var said = false, wasOff = model.offline

    init(model: Model) {
        pages = Tab.allCases.map { Page($0.name, sift: .of($0)) }
        items = zip(Tab.allCases, pages).map { t, p in
            UITab(title: t.name, image: UIImage(systemName: t.icon), identifier: t.name) { _ in
                let n = UINavigationController(rootViewController: p)
                n.setNavigationBarHidden(true, animated: false)
                return n
            }
        }
        find = UISearchTab { _ in UINavigationController(rootViewController: SearchPage()) }
        super.init(nibName: nil, bundle: nil)
        let gear = UIButton.round("gearshape.fill", Say.settings)
        gear.addAction(UIAction { [weak self] _ in
            model.list()
            self?.present(SettingsSheet(), animated: true)
        }, for: .touchUpInside)
        pages[0].buttons = [gear]
        pages[0].heading = model.libraryName
        // The round button opens straight into typing, and closing it goes back to the tab you were on.
        find.automaticallyActivatesSearch = true
        tabs = model.bar.map { items[$0.rawValue] } + [find]
        delegate = self
        tabBarMinimizeBehavior = .onScrollDown
    }
    required init?(coder: NSCoder) { fatalError() }

    func retab() {
        let l = model.bar.map { items[$0.rawValue] } + [find]
        guard l.map(\.identifier) != tabs.map(\.identifier) else { return }
        if let t = selectedTab, !l.contains(where: { $0 === t }) { selectedTab = items[0] }
        setTabs(l, animated: view.window != nil && !model.calm)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        notice.textAlignment = .center
        notice.isUserInteractionEnabled = false
        notice.alpha = 0
        view.addSubview(notice)
        view.layer.addSublayer(flight.layer)
        flight.layer.zPosition = 10
        flight.hides = { [weak self] on in self?.pages.forEach { $0.titleAway = on } }
        fill()
        showBar(model.player.song != nil || !model.queue.isEmpty)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        notice.bounds.size = CGSize(width: view.bounds.width, height: 21)
        notice.center = CGPoint(x: view.bounds.midX, y: view.safeAreaInsets.top - 5.5)
    }

    func point() {
        UIView.transition(with: notice, duration: 0.1, options: .transitionCrossDissolve) { self.notice.textColor = .white } completion: { _ in
            UIView.transition(with: self.notice, duration: 0.6, options: .transitionCrossDissolve) { self.notice.textColor = grey }
        }
        if !model.calm { notice.layer.spring("transform.scale", 1.25, 1, time: 0.6, bounce: 0.3) }
    }

    private weak var saying: UIView?

    func say(_ t: String) {
        announce(t)
        saying?.removeFromSuperview()
        let l = label(.round(15, .semibold, upTo: 23), lines: 3), v = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        l.text = t
        let most = view.bounds.width - 140 - 36, size = l.sizeThatFits(CGSize(width: most, height: 200)), w = min(most, ceil(size.width)) + 36, h = ceil(size.height) + 20
        v.bounds.size = CGSize(width: w, height: h)
        v.center = CGPoint(x: view.bounds.midX, y: view.safeAreaInsets.top + max(26, 4 + h / 2))
        v.cornerConfiguration = .corners(radius: .fixed(min(h / 2, 24)))
        v.isUserInteractionEnabled = false
        v.isAccessibilityElement = false
        l.textAlignment = .center
        l.frame = v.bounds.insetBy(dx: 18, dy: 0)
        v.contentView.addSubview(l)
        view.addSubview(v)
        saying = v
        let away = model.calm ? CGAffineTransform.identity : CGAffineTransform(translationX: 0, y: -30).scaledBy(x: 0.8, y: 0.8)
        UIView.performWithoutAnimation { v.alpha = 0; v.transform = away }
        spring(0.45, 0.25) { v.alpha = 1; v.transform = .identity }
        Task { [weak v] in
            try? await Task.sleep(for: .seconds(2.4))
            guard let v else { return }
            UIView.animate(withDuration: 0.25) { v.alpha = 0; v.transform = away } completion: { _ in v.removeFromSuperview() }
        }
    }

    func kept() {
        for case let n as UINavigationController in tabs.compactMap(\.viewController) { for case let p as SongsPage in n.viewControllers { p.settle() } }
        if model.offline { return regather() }
        pages[1].fill()
        pages[0].put(saved, before: Self.fresh)
    }
    private static let fresh = Say.newlyAdded
    private var saved: Page.Shelf { .init(name: Say.downloaded, shape: .row, entries: model.saved, keeps: true) }

    func reshow() {
        for case let n as UINavigationController in tabs.compactMap(\.viewController) { for case let p as ArtistPage in n.viewControllers { p.regather() } }
    }

    private func regather() {
        pages[0].refill { self.fillHome() }
        for p in pages.dropFirst() { p.regather() }
        for case let n as UINavigationController in tabs.compactMap(\.viewController) { for case let p as Page in n.viewControllers.dropFirst() { p.regather() } }
    }

    override func updateProperties() {
        super.updateProperties()
        let off = model.offline
        if off != wasOff { wasOff = off; regather() }
        let t = off ? Say.offline : model.lists.library.albums.isEmpty ? nil : model.trouble
        if let t {
            let s = NSMutableAttributedString(string: off ? "\u{2009} \(t)" : t)
            if off, let i = UIImage(systemName: "wifi.slash", withConfiguration: UIImage.SymbolConfiguration(font: .round(11, .bold, upTo: 14)))?.withRenderingMode(.alwaysTemplate) { s.insert(NSAttributedString(attachment: NSTextAttachment(image: i)), at: 0) }
            notice.attributedText = s
            notice.accessibilityLabel = t
        }
        guard (t != nil) != said else { return }
        said = t != nil
        if said, let t { announce(t) }
        let away = model.calm ? CGAffineTransform.identity : CGAffineTransform(translationX: 0, y: -14).scaledBy(x: 0.7, y: 0.7)
        if said { UIView.performWithoutAnimation { notice.transform = away } }
        spring(0.5, said ? 0.25 : 0) { [notice, said] in notice.alpha = said ? 1 : 0; notice.transform = said ? .identity : away }
    }

    func renamed() { pages[0].heading = model.libraryName }
    var home: Page { pages[0] }

    func select(_ o: Tabs) { if let t = tabs.first(where: { $0.identifier == o.selectedTab?.identifier }) { selectedTab = t } }

    var page: Page? { covers as? Page }
    var covers: (any Covers)? { (selectedViewController as? UINavigationController)?.topViewController as? any Covers }

    func showBar(_ on: Bool) {
        guard isViewLoaded, on != (bottomAccessory != nil) else { return }
        setBottomAccessory(on ? UITabAccessory(contentView: bar) : nil, animated: view.window != nil)
    }

    func fill() {
        fillHome()
        for p in pages.dropFirst() { p.fill() }
        pages.forEach { $0.recolour() }
        TitleFlight.warm(pages.map { ($0.name, $0.count) })
    }

    private func fillHome() {
        let now: [String: Any] = model.player.song.map { ["playing": $0.album.id] } ?? [:]
        guard let h: HomeList = try? model.engine.now("home", now) else { return }
        var l = model.lists.home(h)
        l.again = model.here(l.again)
        // The first one stays large, even when it wasn't first before.
        if let f = l.again.first { l.again[0] = Entry(go: f.go, title: f.title, sub: f.sub, covers: f.covers, look: .hero, paused: f.paused) }
        pages[0].show([.init(shape: .hero, entries: Array(l.again.prefix(1))), .init(name: Say.pickUpAgain, shape: .row, entries: Array(l.again.dropFirst())), saved] + (model.offline ? [] : [.init(name: Self.fresh, shape: .row, entries: l.new)]) + rows)
    }

    private var rows: [Page.Shelf] {
        model.filledTabs.filter { !model.bar.contains($0) }.map { t in
            Page.Shelf(name: t.name, shape: .row, entries: Array(model.here(model.entries(t.listing!, .played)).prefix(20)) + (t == .playlists && !model.offline ? [.new] : []), list: t)
        }
    }

    func liked() {
        retab()
        pages[Tab.playlists.rawValue].regather()
    }

    /// A playlist was made, changed or deleted.
    func relist() {
        retab()
        fillHome()
        for case let n as UINavigationController in tabs.compactMap(\.viewController) { for case let p as Page in n.viewControllers where p.name == Tab.playlists.name { p.regather() } }
    }
    func pushNew() { push(StarterPage(), from: nil) }
    func dropNew() {
        guard let p = page as? StarterPage else { return }
        p.navigationController?.popViewController(animated: false)
        view.layoutIfNeeded()
    }

    /// Home changes when you go to it, never under your finger.
    func freshen() { fillHome(); kept() }

    func push(_ c: Collection, from: UIView?) {
        let p = Page(c.title, deep: true, sift: Sift(of: .inside(c)))
        p.fill()
        push(p, from: from)
    }

    func push(list t: Tab) {
        let p = Page(t.name, deep: true, sift: .of(t))
        p.fill()
        push(p, from: nil)
    }

    /// Opens out of a pile of covers. From anywhere else, it fades in.
    func push(artist name: String, from: UIView? = nil, photo: UIImage? = nil, moving: Bool = true) {
        let e = model.entries(.by(name), .year)
        guard !e.isEmpty else { return }
        let p = ArtistPage(name, photo: photo)
        p.fades = from == nil
        p.show(e)
        push(p, from: from, moving: moving)
    }

    private var finder: SearchPage? { (find.viewController as? UINavigationController)?.viewControllers.first as? SearchPage }
    var words: String? { selectedTab === find ? finder?.words : nil }
    func search(_ words: String) {
        selectedTab = find
        finder?.look(for: words)
    }

    func pushSongs(from: UIView?) { push(SongsPage(), from: from) }

    private func push(_ p: Page, from: UIView?, moving: Bool = true) {
        guard let n = selectedViewController as? UINavigationController else { return }
        p.preferredTransition = model.calm ? .crossDissolve : from.map { f in .zoom { [weak f] _ in f } }
        n.delegate = self
        n.interactivePopGestureRecognizer?.delegate = self
        n.pushViewController(p, animated: moving)
    }

    /// Swiping back keeps Apple's slide, which follows your finger.
    func navigationController(_ n: UINavigationController, animationControllerFor o: UINavigationController.Operation, from: UIViewController, to: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        let swiped = [n.interactivePopGestureRecognizer, n.interactiveContentPopGestureRecognizer].contains { [.began, .changed].contains($0?.state) }
        guard !swiped, let a = (o == .push ? to : from) as? ArtistPage, a.fades else { return nil }
        return ArtistFade(push: o == .push)
    }

    /// Swiping back works without Apple's title bar.
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { ((selectedViewController as? UINavigationController)?.viewControllers.count ?? 0) > 1 }

    func tabBarController(_ c: UITabBarController, shouldSelectTab t: UITab) -> Bool {
        if t === selectedTab, page?.deep == false { page?.toTop() }
        titleWas = page?.title(in: view)
        pageWas = nil
        if t !== selectedTab, let v = selectedViewController?.view {
            // Its title is left out, because the letters are on their way.
            let y = titleWas.map { v.convert($0.at, from: view).y + 16 } ?? 0, r = CGRect(x: 0, y: y, width: v.bounds.width, height: v.bounds.height - y)
            pageWas = v.resizableSnapshotView(from: r, afterScreenUpdates: false, withCapInsets: .zero)
            pageWas?.frame = r
        }
        return true
    }

    func tabBarController(_ c: UITabBarController, didSelectTab t: UITab, previousTab p: UITab?) {
        guard t !== p else { return }
        if t.identifier == Tab.home.name { fillHome() }
        // The new page fades in under its title, whose letters find their places above it.
        guard let v = selectedViewController?.view else { return }
        view.layoutIfNeeded()
        if !model.calm { flight.go(from: titleWas, to: page?.title(in: view)) }
        let was = pageWas
        pageWas = nil
        if let was { v.superview?.insertSubview(was, belowSubview: v) }
        v.alpha = 0
        UIView.animate(withDuration: 0.18, delay: 0, options: .allowUserInteraction) { v.alpha = 1 } completion: { _ in was?.removeFromSuperview() }
    }
}

final class Bar: UIView {
    let cover = CoverView()
    private let words = UIView(), title = label(.round(15, .semibold, upTo: 23)), artist = label(.round(14, upTo: 17), UIColor(white: 0.77, alpha: 1)), play = UIButton(type: .system), ahead = UIButton(type: .system)
    private let pull = UIPanGestureRecognizer()
    private var id: Int?

    init() {
        super.init(frame: .zero)
        words.addSubview(title)
        words.addSubview(artist)
        for (b, name) in [(play, Say.play), (ahead, Say.next)] {
            b.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 19), forImageIn: .normal)
            b.tintColor = .white
            b.accessibilityLabel = name
        }
        ahead.setImage(UIImage(systemName: "forward.fill"), for: .normal)
        play.addAction(UIAction { _ in Touch.tap(); model.toggle() }, for: .touchUpInside)
        ahead.addAction(UIAction { _ in Touch.tap(); model.skip(1) }, for: .touchUpInside)
        for v in [cover, words, play, ahead] { addSubview(v) }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(open)))
        addGestureRecognizer(pull)
        pull.addTarget(self, action: #selector(pulled))
        words.accessibilityCustomActions = [UIAccessibilityCustomAction(name: Say.stop) { [weak self] _ in self?.sink(); return true }]
        words.isAccessibilityElement = true
        words.accessibilityTraits = .button
        words.accessibilityHint = Say.opensAlbum
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func open() { model.openPlaying() }

    /// Apple's glass around it, which moves with it.
    private var glass: UIView {
        var v: UIView = self
        while let s = v.superview, s.bounds.height < 110 { v = s }
        return v
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === pull else { return super.gestureRecognizerShouldBegin(g) }
        let v = pull.velocity(in: nil)
        return v.y > abs(v.x)
    }

    @objc private func pulled() {
        let y = max(0, pull.translation(in: nil).y)
        switch pull.state {
        case .changed: lower(y)
        case .ended where y > 34 || y > 8 && pull.velocity(in: nil).y > 500: sink()
        case .ended, .cancelled, .failed: spring(0.4, 0.2) { self.lower(0) }
        default: break
        }
    }

    private func lower(_ y: CGFloat) {
        glass.transform = model.calm || y == 0 ? .identity : CGAffineTransform(translationX: 0, y: y)
        glass.alpha = 1 - min(1, y / 90)
    }

    private func sink() {
        Touch.tap()
        let g = glass
        UIView.animate(withDuration: 0.16 * slow, delay: 0, options: .curveEaseIn) { self.lower(96) } completion: { _ in
            model.putAway()
            // The same bar is used the next time something plays.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { g.transform = .identity; g.alpha = 1 }
        }
    }
    override func accessibilityActivate() -> Bool { model.openPlaying(); return true }

    override func updateProperties() {
        super.updateProperties()
        let p = model.player
        play.setImage(UIImage(systemName: p.playing ? "pause.fill" : "play.fill"), for: .normal)
        play.accessibilityLabel = p.playing ? Say.pause : Say.play
        ahead.isHidden = traitCollection.tabAccessoryEnvironment == .inline || p.song == nil
        setNeedsLayout()
        guard let s = p.song ?? model.queue.first, s.id != id else { return }
        let first = id == nil
        id = s.id
        cover.show(s.album)
        words.accessibilityLabel = "\(s.track.title), \(s.artist)"
        let f = { [self] in title.text = s.track.title; artist.text = s.artist }
        first ? f() : UIView.transition(with: words, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction], animations: f)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height, c = min(36, h - 12), right = bounds.width - 6
        cover.frame = CGRect(x: 9, y: (h - c) / 2, width: c, height: c)
        ahead.frame = CGRect(x: right - 44, y: (h - 44) / 2, width: 44, height: 44)
        play.frame = ahead.isHidden ? ahead.frame : ahead.frame.offsetBy(dx: -44, dy: 0)
        words.frame = CGRect(x: cover.frame.maxX + 11, y: (h - 36) / 2, width: max(0, play.frame.minX - cover.frame.maxX - 17), height: 36)
        // Apple's bar never gets taller, so large text keeps only the song's name.
        artist.isHidden = Type.isLarge
        title.frame = CGRect(x: 0, y: 0, width: words.bounds.width, height: artist.isHidden ? 36 : 18)
        artist.frame = CGRect(x: 0, y: 18, width: words.bounds.width, height: 18)
    }
}
