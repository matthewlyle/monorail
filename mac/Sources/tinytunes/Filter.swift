import SwiftUI

/// What one page is narrowed down to. Within genres or decades, any match counts. Between them, all must match.
@Observable final class Filter {
    private(set) var genres: Set<String> = []
    private(set) var decades: Set<Int> = []
    private(set) var unplayed = false
    private(set) var lossless = false
    /// Every choice this page's records offer, most records first, and how many each would leave.
    private(set) var genreList: [Choice] = []
    private(set) var decadeList: [Choice] = []
    private(set) var unplayedCount = 0
    private(set) var losslessCount = 0
    private(set) var left = 0

    struct Choice: Identifiable { let id: String, decade: Int, total: Int; var count: Int }

    @ObservationIgnored var all: [Album] = []
    @ObservationIgnored var isPlayed: (Album) -> Bool = { $0.played != nil }
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private static var made = 0
    @ObservationIgnored let id: Int

    init() {
        Self.made += 1
        id = Self.made
    }

    var isOn: Bool { !genres.isEmpty || !decades.isEmpty || unplayed || lossless }
    /// A page you can see at a glance doesn't need filters.
    var isWorthIt: Bool { isOn || total >= 12 }
    private(set) var total = 0

    func isOpen(_ m: Model) -> Bool { m.menu == .filter(id) }

    private enum Part { case genre, decade, unplayed, lossless }
    private func fits(_ a: Album, but p: Part? = nil) -> Bool {
        (p == .genre || genres.isEmpty || a.genres.contains(where: genres.contains))
            && (p == .decade || decades.isEmpty || decades.contains(Self.decade(a)))
            && (p == .unplayed || !unplayed || !isPlayed(a))
            && (p == .lossless || !lossless || a.lossless)
    }
    func passes(_ a: Album) -> Bool { fits(a) }

    static func decade(_ a: Album) -> Int { (a.year ?? 0) / 10 * 10 }
    static func name(_ d: Int) -> String { d >= 2000 ? "\(d)s" : "\(d % 100)s" }

    func count() {
        var g: [String: (Int, Int)] = [:], d: [Int: (Int, Int)] = [:], u = 0, l = 0, n = 0
        for a in all {
            let byGenre = fits(a, but: .genre), year = Self.decade(a)
            for x in a.genres { let o = g[x] ?? (0, 0); g[x] = (o.0 + 1, o.1 + (byGenre ? 1 : 0)) }
            if year > 0 { let o = d[year] ?? (0, 0); d[year] = (o.0 + 1, o.1 + (fits(a, but: .decade) ? 1 : 0)) }
            if !isPlayed(a), fits(a, but: .unplayed) { u += 1 }
            if a.lossless, fits(a, but: .lossless) { l += 1 }
            if fits(a) { n += 1 }
        }
        genreList = g.map { Choice(id: $0.key, decade: 0, total: $0.value.0, count: $0.value.1) }.sorted { ($1.total, $0.id) < ($0.total, $1.id) }
        decadeList = d.map { Choice(id: Self.name($0.key), decade: $0.key, total: $0.value.0, count: $0.value.1) }.sorted { $0.decade > $1.decade }
        (unplayedCount, losslessCount, left, total) = (u, l, n, all.count)
    }

    private func change(_ f: () -> Void) {
        withAnimation(.snappy46) { f(); count() }
        changed()
    }
    func toggle(genre: String) { change { genres.formSymmetricDifference([genre]) } }
    func toggle(decade: Int) { change { decades.formSymmetricDifference([decade]) } }
    func toggleUnplayed() { change { unplayed.toggle() } }
    func toggleLossless() { change { lossless.toggle() } }
    func clear() { change { genres = []; decades = []; unplayed = false; lossless = false } }

    /// What's chosen, in the menu's order, and how to take each one off.
    var chosen: [(name: String, off: () -> Void)] {
        genreList.filter { genres.contains($0.id) }.map { g in (g.id, { self.toggle(genre: g.id) }) }
            + decadeList.filter { decades.contains($0.decade) }.map { d in (d.id, { self.toggle(decade: d.decade) }) }
            + (unplayed ? [("Not played", { self.toggleUnplayed() })] : [])
            + (lossless ? [("Lossless", { self.toggleLossless() })] : [])
    }
}

/// The choices sit beside the page's title. A click takes one off.
struct Chosen: View {
    let filter: Filter
    var body: some View {
        ScrollView(.horizontal) { row }
        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(maxWidth: .infinity, alignment: .leading)
        // Pills that don't fit fade out rather than being cut off.
        .mask { HStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28) } }
    }

    var row: some View {
        HStack(spacing: 8) {
            ForEach(filter.chosen, id: \.name) { c in
                Button(action: c.off) {
                    HStack(spacing: 7) {
                        Text(c.name)
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).opacity(0.6)
                    }
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.black).padding(.leading, 15).padding(.trailing, 12).frame(height: 36).background(.white, in: .capsule)
                }
                .buttonStyle(Dip(.black)).fixedSize().accessibilityLabel("Remove \(c.name)")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
    }
}

/// The button grows into the menu.
struct FilterButton: View {
    @Environment(Model.self) private var model
    let filter: Filter

    var body: some View {
        let open = filter.isOpen(model), on = filter.isOn && !open
        ZStack(alignment: .topTrailing) {
            if open {
                menu.transition(.opacity.animation(.easeOut(duration: 0.16).delay(0.08)))
            } else {
                Button { model.menu = .filter(filter.id) } label: { icon.contentShape(.circle) }
                    .buttonStyle(Dip(on ? .black : .white)).foregroundStyle(on ? .black : .white).accessibilityLabel("Filter").accessibilityValue(filter.chosen.map(\.name).joined(separator: ", "))
                    .transition(.opacity.animation(.easeOut(duration: 0.1)))
            }
        }
        .background { RoundedRectangle(cornerRadius: open ? 22 : 18).fill(on ? .white : Color(white: 0.11)) }
        .clipShape(.rect(cornerRadius: open ? 22 : 18))
        .animation(.snappy46, value: open)
        .place(icon)
    }

    private var icon: some View { Image(systemName: "line.3.horizontal.decrease").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36) }

    private var menu: some View {
        // In a small window the menu scrolls, and stays clear of the bar.
        ViewThatFits(in: .vertical) {
            choices
            ScrollView { choices }.scrollIndicators(.never)
        }
        .frame(width: 430).frame(maxHeight: model.size.height - 74 - 86, alignment: .top).fixedSize(horizontal: false, vertical: true)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !filter.genreList.isEmpty {
                part("Genre") { ForEach(filter.genreList) { g in Pick(name: g.id, count: g.count, total: g.total, on: filter.genres.contains(g.id)) { filter.toggle(genre: g.id) } } }
            }
            if !filter.decadeList.isEmpty {
                part("Decade") { ForEach(filter.decadeList) { d in Pick(name: d.id, count: d.count, total: d.total, on: filter.decades.contains(d.decade)) { filter.toggle(decade: d.decade) } } }
            }
            part("Only show") {
                Pick(name: "Not played", count: filter.unplayedCount, total: filter.total, on: filter.unplayed) { filter.toggleUnplayed() }
                Pick(name: "Lossless", count: filter.losslessCount, total: filter.total, on: filter.lossless) { filter.toggleLossless() }
            }
            HStack {
                Text("Pick as many as you like.").font(.system(size: 15, design: .rounded)).foregroundStyle(Color(white: 0.67))
                Spacer()
                Button { filter.clear() } label: { Text("Clear").font(.system(size: 15, weight: .semibold, design: .rounded)).padding(.horizontal, 15).frame(height: 36).background(.white.opacity(0.08), in: .capsule) }
                    .buttonStyle(Dip()).opacity(filter.isOn ? 1 : 0).disabled(!filter.isOn).accessibilityHidden(!filter.isOn)
            }
        }
        .padding(18)
    }

    private func part(_ name: String, @ViewBuilder _ l: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(Color(white: 0.67))
            Wrap { l() }
        }
    }
}

private struct Pick: View {
    let name: String, count: Int, total: Int, on: Bool, act: () -> Void
    @State private var over = false
    var body: some View {
        let none = count == 0 && !on
        Button(action: act) {
            HStack(spacing: 7) {
                Text(name).font(.system(size: 15, weight: .semibold, design: .rounded))
                // As wide as its largest number, so nothing shifts while you choose.
                Text(total, format: .number).hidden().overlay(alignment: .leading) { Text(count, format: .number).fixedSize().contentTransition(.numericText(value: Double(count))) }
                    .font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit().opacity(0.6)
            }
            .foregroundStyle(on ? .black : .white).padding(.horizontal, 15).frame(height: 36)
            .background(.white.opacity(on ? 1 : over ? 0.15 : 0.08), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Dip(lights: false)).opacity(none ? 0.32 : 1).disabled(none).onHover { over = $0 }
        .accessibilityLabel("\(name), \(Lists.count(count, "record"))").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Lays its views out in lines, like words.
private struct Wrap: Layout {
    private func places(_ width: CGFloat, _ views: Subviews) -> ([CGPoint], CGSize) {
        var p: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += tall + 8; tall = 0 }
            p.append(CGPoint(x: x, y: y))
            x += s.width + 8
            tall = max(tall, s.height)
        }
        return (p, CGSize(width: width, height: y + tall))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width ?? 394, subviews).1 }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, places(r.width, subviews).0) { v.place(at: CGPoint(x: r.minX + p.x, y: r.minY + p.y), proposal: .unspecified) }
    }
}

extension View {
    /// A button that becomes a menu only takes up the button's room, so nothing beside it moves.
    func place(_ button: some View) -> some View { button.hidden().overlay(alignment: .topTrailing) { self.fixedSize() } }
}
