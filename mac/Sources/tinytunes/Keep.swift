import SwiftUI

/// Downloads an album or a playlist, fills up as its songs arrive, and then says it's here. Pressed again, it offers to stop or remove it.
struct DownloadButton: View {
    @Environment(Model.self) private var model
    let record: Record, colours: Colours
    @State private var fresh = false
    @State private var spot = Spot()

    var body: some View {
        let s = model.downloads.state(record), p: CGFloat = switch s { case .none: 0; case .done: 1; default: model.downloads.progress(record) }
        let (icon, text, longest) = words(s), wide = max(92, Self.width(longest) + 24 + (icon == nil ? 0 : 20))
        if s != .none || model.canGetSongs {
            Button { s == .none ? begin() : spot.pop(model.keeping(record)) } label: {
                ZStack {
                    colours.ink.opacity(0.16)
                    label(icon, text).foregroundStyle(colours.ink)
                    label(icon, text).foregroundStyle(colours.tone == "light" ? .white : .black).background(colours.ink)
                        .mask(alignment: .leading) { Rectangle().frame(width: wide * p) }
                        .animation(model.calm ? nil : .linear(duration: 0.3 * slow), value: p)
                }
                .frame(width: wide, height: 32).clipShape(.capsule).contentShape(.capsule)
                .animation(model.calm ? nil : .spring(duration: 0.35 * slow, bounce: 0.18), value: wide)
            }
            .buttonStyle(Dip(colours.ink)).background(Anchor(spot: spot))
            .accessibilityLabel(spoken(s)).accessibilityValue(value(s, p))
            .onChange(of: s) { was, now in if now == .done, was != .none { arrived() } }
            .task(id: fresh) {
                guard fresh else { return }
                try? await Task.sleep(for: .seconds(1.6 * slow))
                if !Task.isCancelled { fresh = false }
            }
        }
    }

    private func begin() {
        model.downloads.keep(record)
        announce(Say.downloading)
    }

    private func arrived() {
        fresh = true
        announce(Say.downloadedThing(record.title))
        model.view?.shine()
    }

    private func label(_ icon: String?, _ text: String) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)).frame(width: 14).transition(.opacity) }
            // It changes at once. Blended, two counts are drawn over each other and neither can be read.
            Text(text).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().fixedSize().contentTransition(.identity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func words(_ s: Downloads.State) -> (icon: String?, text: String, longest: String) {
        switch s {
        case .none: return ("arrow.down", Say.download, Say.download)
        case .going(let n, let all):
            // Counting up never changes the width.
            let zeros = Say.of(all.formatted(), all.formatted()).map { $0.isNumber ? "0" : String($0) }.joined()
            return (nil, Say.of(min(n + 1, all).formatted(), all.formatted()), zeros)
        case .waiting: return (nil, Say.waiting, Say.waiting)
        case .stuck: return ("arrow.clockwise", Say.tryAgain, Say.tryAgain)
        case .full: return (nil, Say.noSpace, Say.noSpace)
        case .done: return (fresh ? "checkmark" : nil, Say.downloaded, Say.downloaded)
        }
    }

    private static func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: rounded(14, .semibold)]).width.rounded(.up) }

    private func spoken(_ s: Downloads.State) -> String {
        switch s { case .none: Say.download; case .going: Say.downloading; case .waiting: Say.waiting; case .stuck: Say.someCouldntDownload; case .full: Say.noSpace; case .done: Say.downloaded }
    }
    private func value(_ s: Downloads.State, _ p: CGFloat) -> String { if case .going = s { Say.percent(Int(p * 100)) } else { "" } }

    /// Where the menu opens. A `Menu` would be another view, and the button couldn't grow from one into the other.
    fileprivate final class Spot {
        weak var view: NSView?
        func pop(_ l: [Portable.Keeping]) {
            guard let view, !l.isEmpty else { return }
            let m = NSMenu()
            for k in l { m.addItem(Choice.item(k.name, k.act)) }
            // After the press has been let go, or the button stays small behind the menu.
            DispatchQueue.main.async { m.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 6 : -6), in: view) }
        }
    }
    private struct Anchor: NSViewRepresentable {
        let spot: Spot
        func makeNSView(context: Context) -> NSView { let v = NSView(); spot.view = v; return v }
        func updateNSView(_ v: NSView, context: Context) { spot.view = v }
    }
}

/// What a song's own menu offers to do about a download.
struct KeepItems: View {
    let l: [Portable.Keeping]
    var body: some View {
        if !l.isEmpty { Divider() }
        ForEach(l, id: \.name) { k in Button(k.name, action: k.act) }
    }
}

/// Beside a song you downloaded by itself. The songs of a downloaded album don't need one each.
struct KeptMark: View {
    @Environment(Model.self) private var model
    let track: Track

    static func shows(_ t: Track, _ model: Model) -> Bool {
        switch model.downloads.mark(t) { case .none, .coming: false; default: !model.downloads.isCovered(t) }
    }

    var body: some View {
        if Self.shows(track, model) {
            let m = model.downloads.mark(track)
            Image(systemName: m == .stuck || m == .full ? "exclamationmark" : "arrow.down").font(.system(size: 11, weight: .bold)).opacity(m == .waiting ? 0.45 : 0.8)
                .accessibilityLabel(m == .here ? Say.downloaded : m == .waiting ? Say.waiting : m == .full ? Say.noSpace : Say.couldntDownload).transition(.opacity)
        }
    }
}

/// A song on its way.
struct Turning: View {
    @Environment(Model.self) private var model
    @State private var on = false
    var body: some View {
        Circle().trim(from: 0, to: 0.68).stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round)).frame(width: 12, height: 12)
            .rotationEffect(.degrees(on ? 360 : 0)).animation(model.calm ? nil : .linear(duration: 0.9 * slow).repeatForever(autoreverses: false), value: on)
            .onAppear { on = true }.accessibilityLabel(Say.downloading)
    }
}

/// A row lights up when its song has arrived.
struct Landing: View {
    @Environment(Model.self) private var model
    let track: Track, ink: Color
    @State private var lit = false
    var body: some View {
        RoundedRectangle(cornerRadius: 9).fill(ink).opacity(lit ? 0.2 : 0).allowsHitTesting(false)
            .onChange(of: model.downloads.mark(track)) { was, now in
                guard was == .coming, now == .here, !model.calm else { return }
                lit = true
                DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.7 * slow)) { lit = false } }
            }
    }
}
