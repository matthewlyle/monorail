import SwiftUI

/// Above every screen: a question to answer, the playlists to add to, a new one coming together, and the pill that says what happened.
final class Above: UIView {
    let moment = UIView()
    var gather: Gather? { didSet { moment.isUserInteractionEnabled = gather != nil } }
    /// An open album is modal, so it lists these as its own for VoiceOver.
    var words: UIView { host.view }
    private let host = UIHostingController(rootView: AboveView()), state = AboveState.shared
    private var had = (asks: false, said: 0)

    init(in w: UIWindow) {
        super.init(frame: w.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        moment.isUserInteractionEnabled = false
        moment.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(skip)))
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        for v in [host.view!, moment] {
            v.frame = bounds
            v.autoresizingMask = autoresizingMask
            addSubview(v)
        }
        w.addSubview(self)
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] n in
            let to = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            MainActor.assumeIsolated {
                guard let self, let to else { return }
                self.state.keyboard = max(0, self.bounds.height - to.minY)
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func skip() { gather?.go() }

    override func layoutSubviews() {
        super.layoutSubviews()
        state.size = bounds.size
        state.safe = safeAreaInsets
    }
    override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); state.safe = safeAreaInsets }

    override func updateProperties() {
        super.updateProperties()
        let asks = model.question != nil || model.adding != nil, said = model.said?.id ?? 0
        guard asks != had.asks || said != had.said else { return }
        if asks || said != 0 { superview?.bringSubviewToFront(self) }
        if said != 0, said != had.said, let s = model.said { announce(s.text) }
        if asks != had.asks {
            accessibilityViewIsModal = asks
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        had = (asks, said)
    }

    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool {
        gather != nil || model.question != nil || model.adding != nil || model.said.map { AboveView.pill($0, state).insetBy(dx: -6, dy: -6).contains(p) } == true
    }

    override func accessibilityPerformEscape() -> Bool {
        guard !model.making, model.question != nil || model.adding != nil else { return false }
        (model.question, model.adding) = (nil, nil)
        return true
    }
}

@Observable final class AboveState {
    static let shared = AboveState()
    var keyboard: CGFloat = 0
    var size = CGSize.zero
    var safe = UIEdgeInsets.zero
    /// Where the pill goes while Done is at the top.
    var low: CGFloat?
}

struct AboveView: View {
    private let state = AboveState.shared

    static func pill(_ n: Notice, _ s: AboveState) -> CGRect {
        let w = Pill.wide(n, most: s.size.width - 32)
        return CGRect(x: ((s.size.width - w) / 2).rounded(), y: s.low ?? max(20, s.safe.top) + 2, width: w, height: Pill.high)
    }
    static func cover(_ n: Notice, _ s: AboveState) -> CGRect {
        let p = pill(n, s)
        return CGRect(x: p.minX + 8, y: p.minY + 8, width: Pill.cover, height: Pill.cover)
    }

    var body: some View {
        let asks = model.question != nil || model.adding != nil, up = state.keyboard
        ZStack(alignment: .topLeading) {
            Color.black.opacity(asks ? 0.55 : 0).contentShape(.rect).onTapGesture(perform: close).allowsHitTesting(asks).accessibilityHidden(true).animation(.easeOut(duration: 0.25 * slow), value: asks)
            ZStack(alignment: .bottom) {
                if let q = model.question {
                    QuestionPanel(question: q, music: model, phone: true, busy: model.making, close: close) { model.answer(q, $0, from: $1) }.modifier(Card()).id(q.id)
                } else if let l = model.adding {
                    AddList(tracks: l, most: state.size.height * 0.62).modifier(Card())
                }
            }
            .frame(width: state.size.width, height: max(0, state.size.height - (up > 0 ? up + 8 : 12)), alignment: .bottom)
            .animation(.spring(duration: 0.38 * slow, bounce: 0.1), value: up)
            .animation(model.view?.gather == nil ? .spring(duration: 0.38 * slow, bounce: 0.12) : nil, value: model.question?.id ?? (model.adding == nil ? "" : "add"))
            ZStack(alignment: .topLeading) {
                if let s = model.said {
                    let p = Self.pill(s, state)
                    Pill(said: s, music: model, wide: p.width).offset(x: p.minX, y: p.minY).id(s.id).transition(model.calm ? .opacity : .opacity.combined(with: .offset(y: state.low == nil ? -30 : 30)))
                }
            }
            .animation(.spring(duration: 0.4 * slow, bounce: 0.2), value: model.said?.id)
        }
        .frame(width: state.size.width, height: state.size.height, alignment: .topLeading)
        .ignoresSafeArea().environment(\.colorScheme, .dark).tint(.white)
    }

    private func close() { if !model.making { (model.question, model.adding) = (nil, nil) } }

    private struct Card: ViewModifier {
        func body(content: Content) -> some View {
            content.background(Color(white: 0.12), in: .rect(cornerRadius: 30)).clipShape(.rect(cornerRadius: 30)).padding(.horizontal, 12)
                .transition(model.calm ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Your playlists, to put songs in one of them or in a new one.
private struct AddList: View {
    let tracks: [Track], most: CGFloat
    @State private var all: [Target] = []
    @State private var high: CGFloat = 200
    private static var row: CGFloat { max(64, 24 + Type.tall(22, 17) + Type.tall(20, 15)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Say.addToPlaylist).font(.system(size: Type.points(22), weight: .bold, design: .rounded)).padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 0) {
                    row(Say.newPlaylist, nil, false) {
                        Rectangle().fill(Color(white: 0.2)).overlay { Image(systemName: "plus").font(.system(size: 20, weight: .medium)) }
                    } act: { model.question = .name(tracks); model.adding = nil }
                    ForEach(all) { t in
                        row(t.playlist.title, Say.songs(t.playlist.count), t.has) { Four(covers: t.covers, music: model) } act: { model.adding = nil; model.add(tracks, to: t.playlist) }
                    }
                }
                .padding(.bottom, 12).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { high = $0 }
            }
            .frame(height: min(high, most)).scrollDisabled(high <= most)
        }
        .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { all = model.targets(tracks) }
    }

    private func row(_ name: String, _ sub: String?, _ has: Bool, @ViewBuilder _ cover: () -> some View, act: @escaping () -> Void) -> some View {
        Button { Touch.tap(); act() } label: {
            HStack(spacing: 14) {
                cover().frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: Type.points(17), weight: .semibold, design: .rounded))
                    if let sub { Text(sub).font(.system(size: Type.points(15), design: .rounded)).foregroundStyle(Color(white: 0.67)) }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                if has { Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)) }
            }
            .padding(.horizontal, 22).frame(height: Self.row).contentShape(.rect)
        }
        .buttonStyle(Pressed()).accessibilityElement(children: .combine).accessibilityAddTraits(has ? .isSelected : [])
    }
}

/// Picking the songs for another playlist.
final class StarterPage: Page {
    init() { super.init(Say.newPlaylist, deep: true) }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() { super.viewDidLoad(); start(Say.noSongsYet) }
    override var bareWords: String? { nil }
    override func regather() {}
}

extension Model {
    func answer(_ q: Question, _ name: String, from: CGRect) {
        switch q {
        case .name(let l): return make(name, l, from: from)
        case .rename(let p): rename(p, to: name)
        case .delete(let p): delete(p)
        }
        question = nil
    }

    /// `from` is where its picture is now, in the window.
    func make(_ title: String, _ l: [Track], from: CGRect?) {
        guard !making, let view else { return }
        making = true
        let start = picking
        let art = Task { await pieces(l) }
        Task {
            let p = await make(title, l), (top, rest) = await art.value
            question = nil
            guard let p else {
                making = false
                start?.making = false
                Touch.no()
                return playlistsChanged(nil, settled: true)
            }
            guard !calm else {
                unveil()
                Touch.done()
                made(p)
                return
            }
            let r = lists.record(p)
            var landing: UIView?
            view.superview?.bringSubviewToFront(view)
            view.gather = Gather(on: view.moment.layer, view.bounds.size, top: top, rest: rest, title: p.title, songs: p.count, colours: top.first.map { colours($0.album) } ?? .plain, from: from, scale: view.traitCollection.displayScale) { f in
                switch f { case .land: Touch.tap(); case .name: Touch.done() }
            } leave: { [weak self, weak view] in
                guard let self, let view else { return nil }
                unveil()
                guard let to = place(of: r) else { return (AboveView.cover(made(p), .shared), 5) }
                landing = to
                to.alpha = 0
                return (to.convert(to.bounds, to: view), coverCorner)
            } finish: { [weak view] in
                landing?.alpha = 1
                view?.gather = nil
            }
            // By then it's dark enough not to see the page change.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * slow) { [weak self] in self?.unveil() }
        }
    }

    @discardableResult private func made(_ p: Playlist) -> Notice {
        say(Notice(text: Say.made(p.title), covers: p.covers.compactMap { lists.byID[$0] }, button: Say.open) { [weak self] in
            Task { await self?.open(found: "playlist/\(p.id)") }
        })
        return said!
    }

    /// Adding needs the server.
    func adding(_ l: @escaping () -> [Track]) -> [UIAction] {
        offline ? [] : [UIAction(title: Say.addToPlaylistMenu, image: UIImage(systemName: "text.badge.plus")) { [weak self] _ in self?.adding = l() }]
    }

    func editing(_ r: Record) -> [UIAction] {
        guard !offline, let p = playlist(r), p.yours else { return [] }
        return [UIAction(title: Say.renameMenu, image: UIImage(systemName: "pencil")) { [weak self] _ in self?.question = .rename(p) },
                UIAction(title: Say.deletePlaylistMenu, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.question = .delete(p) }]
    }
}
