import AppKit
import SwiftUI

/// Something in the library that matches what you typed.
nonisolated struct Hit: Decodable, Sendable, Identifiable {
    enum Kind: String, Decodable, Sendable { case artist, record, song, playlist, collection }
    let kind: Kind, title: String, album: String, n: Int
    private let key: String
    var id: String { kind.rawValue + key + album }
    var source: String { key }
    private enum CodingKeys: String, CodingKey { case kind, title, album, n, key = "id" }
}

/// Where the words and results sit. A cover needs its exact place, because it flies from there into Room.
struct SearchPlace {
    static let top: CGFloat = 52, letters: CGFloat = 76, gap: CGFloat = 16, row: CGFloat = 66, cover: CGFloat = 50, inset: CGFloat = 12
    let size: CGSize
    var x: CGFloat { (size.width * 0.14).rounded() }
    var rows: Int { max(3, min(6, Int((size.height - 208) / Self.row))) }
    func cover(_ i: Int) -> CGRect {
        CGRect(x: x + Self.inset, y: Self.top + Self.letters + Self.gap + CGFloat(i) * Self.row + (Self.row - Self.cover) / 2, width: Self.cover, height: Self.cover)
    }
}

/// Covers the whole window while you search. What was there is still underneath, and comes back when you leave.
final class SearchView: NSView {
    private final class Host: NSHostingView<AnyView> {
        override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    }
    private let host: Host
    private let model: Model
    private var turn = 0

    init(model: Model) {
        self.model = model
        host = Host(rootView: AnyView(Results().environment(model)))
        super.init(frame: .zero)
        wantsLayer = true
        layer!.backgroundColor = .black
        layer!.opacity = 0
        isHidden = true
        host.sizingOptions = []
        addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func layout() { super.layout(); host.frame = bounds }
    override func hitTest(_ p: NSPoint) -> NSView? { model.searching ? super.hitTest(p) : nil }
    override func scrollWheel(with e: NSEvent) {}

    func show(_ on: Bool) {
        turn += 1
        let mine = turn, l = layer!, now = isHidden ? 0 : l.presentation()?.opacity ?? l.opacity
        isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in if let self, mine == self.turn, !on { self.isHidden = true } }
        l.fade(from: now, to: on ? 1 : 0, 0.12)
        CATransaction.commit()
    }
}

private struct Results: View {
    @Environment(Model.self) private var model

    var body: some View {
        let p = SearchPlace(size: model.size), hit = model.hits.indices.contains(model.chosen) ? model.hits[model.chosen] : nil
        ZStack(alignment: .topLeading) {
            Button { model.endSearch() } label: { Color.clear.contentShape(.rect) }.buttonStyle(Still()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(model.query).font(.system(size: 60, weight: .bold, design: .rounded)).tracking(-0.9).lineLimit(1).truncationMode(.head)
                    if model.searching {
                        TimelineView(.periodic(from: .now, by: 0.55)) { t in
                            RoundedRectangle(cornerRadius: 1.5).frame(width: 3, height: 52).opacity(Int(t.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0 ? 1 : 0)
                        }
                        .accessibilityHidden(true)
                    }
                }
                .frame(height: SearchPlace.letters).padding(.leading, SearchPlace.inset).padding(.bottom, SearchPlace.gap)
                ForEach(Array(model.hits.enumerated()), id: \.element.id) { i, h in
                    if let a = model.lists.byID[h.album] { Line(hit: h, album: a, on: i == model.chosen) { model.pick(i, NSEvent.modifierFlags) } }
                }
                Text(help(hit)).font(.system(size: 16, design: .rounded)).foregroundStyle(Color(white: 0.67)).padding(.leading, SearchPlace.inset).padding(.top, hit == nil ? 0 : 14)
            }
            .frame(width: model.size.width - 2 * p.x, alignment: .leading).padding(.leading, p.x).padding(.top, SearchPlace.top)
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .foregroundStyle(.white).environment(\.colorScheme, .dark).focusEffectDisabled().ignoresSafeArea()
    }

    private func help(_ h: Hit?) -> String {
        switch h?.kind {
        case nil: "Nothing in your library matches."
        case .artist, .collection: "Return opens."
        case .song: "Return plays. Shift-Return adds to the queue."
        case .record, .playlist: "Return opens. Command-Return plays. Shift-Return adds to the queue."
        }
    }
}

private struct Line: View {
    @Environment(Model.self) private var model
    let hit: Hit, album: Album, on: Bool, act: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 14) {
                Cover(album: album).frame(width: SearchPlace.cover, height: SearchPlace.cover).clipShape(.rect(cornerRadius: hit.kind == .artist ? SearchPlace.cover / 2 : coverCorner))
                VStack(alignment: .leading, spacing: 1) {
                    Text(hit.title).font(.system(size: 18, weight: .semibold, design: .rounded))
                    Text(sub).font(.system(size: 15, design: .rounded)).foregroundStyle(Color(white: 0.67))
                }
                .lineLimit(1)
                Spacer(minLength: 12)
                Text(hit.kind.rawValue.capitalized).font(.system(size: 15, design: .rounded)).foregroundStyle(Color(white: 0.67))
            }
            .padding(.horizontal, SearchPlace.inset).frame(height: SearchPlace.row)
            .background(.white.opacity(on ? 0.14 : over && model.pointing ? 0.07 : 0), in: .rect(cornerRadius: 14)).contentShape(.rect)
        }
        .buttonStyle(Still()).onContinuousHover { p in
            if case .active = p { over = true; model.pointed() } else { over = false }
        }
        .accessibilityLabel("\(hit.title), \(sub), \(hit.kind.rawValue)").accessibilityAddTraits(on ? .isSelected : [])
    }

    private var sub: String {
        switch hit.kind {
        case .artist, .collection: Lists.count(hit.n, "record")
        case .playlist: Lists.count(hit.n, "song")
        case .record: album.artist
        case .song: "\(album.artist), \(album.title)"
        }
    }
}
