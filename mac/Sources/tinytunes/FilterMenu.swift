import SwiftUI

extension Filter {
    func isOpen(_ m: Model) -> Bool { m.menu == .filter(id) }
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
    /// Where the open menu's top is in the window.
    var top: CGFloat = 74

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
        .frame(width: 430).frame(maxHeight: model.size.height - top - 86, alignment: .top).fixedSize(horizontal: false, vertical: true)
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
        .accessibilityLabel("\(name), \(Lists.count(count, "album"))").accessibilityAddTraits(on ? .isSelected : [])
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
