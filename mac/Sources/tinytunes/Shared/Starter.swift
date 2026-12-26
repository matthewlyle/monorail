import SwiftUI

/// The songs picked for a new playlist so far.
@Observable final class Start {
    @ObservationIgnored let music: Music
    private(set) var chosen: [Track] = []
    private(set) var offered: [Track] = []
    var name = ""
    var text = "" { didSet { if text != oldValue { offer() } } }
    var making = false
    /// Goes up when you start typing without having clicked on the field.
    var finding = 0
    private var page = 0

    init(_ m: Music) {
        music = m
        offer()
    }

    /// What you've picked leaves the list, and comes back to its place when you take it out.
    var left: [Track] { offered.filter { t in !chosen.contains { $0.id == t.id } } }
    var searching: Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }
    var ready: Bool { !chosen.isEmpty && !making && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    private func offer() { offered = searching ? (try? music.engine.now("find_songs", ["text": text])) ?? [] : music.picks(page) }

    func others() {
        for _ in 0..<8 {
            page += 1
            offer()
            if !left.isEmpty { return }
        }
    }

    func add(_ t: Track) {
        chosen.append(t)
        if left.isEmpty, !searching { others() }
    }
    func take(_ t: Track) { chosen.removeAll { $0.id == t.id } }

    /// The picture shows the first four albums. Every other song has a place under it.
    var seats: [(track: Track, at: Int, small: Bool)] {
        var albums: Set<String> = [], big = 0, small = 0
        return chosen.map { t in
            if big < 4, albums.insert(t.album).inserted { big += 1; return (t, big - 1, false) }
            small += 1
            return (t, small - 1, true)
        }
    }
}

struct StarterPlace {
    let size: CGSize, top: CGFloat, margin: CGFloat, phone: Bool, extra: Int
    static let gap: CGFloat = 2
    /// Where the page's title ends, with its back button. In a small window the songs start below it.
    static let title: CGFloat = 330

    var side: CGFloat { phone ? 132 : max(120, min(300, size.width * 0.27, size.height - top - 328)).rounded() }
    var box: CGRect { CGRect(x: margin, y: top, width: side, height: side) }
    private var strip: CGFloat { phone ? size.width - 2 * margin : side }
    private var per: Int {
        var n = phone ? 7 : 6
        while (extra + n - 1) / n > (phone ? 1 : 2) { n += 2 }
        return n
    }
    private var small: CGFloat { (strip - 6 * CGFloat(per - 1)) / CGFloat(per) }
    private var under: CGFloat { extra == 0 ? 0 : CGFloat((extra + per - 1) / per) * (small + 6) + 4 }

    func seat(_ i: Int, small s: Bool) -> CGRect {
        if s { return CGRect(x: margin + CGFloat(i % per) * (small + 6), y: top + lead + 10 + CGFloat(i / per) * (small + 6), width: small, height: small) }
        let k = (side - Self.gap) / 2
        return CGRect(x: margin + CGFloat(i % 2) * (k + Self.gap), y: top + CGFloat(i / 2) * (k + Self.gap), width: k, height: k)
    }
    private var lead: CGFloat { phone ? 154 : side }
    var words: CGRect { phone ? CGRect(x: margin + side + 16, y: top, width: size.width - 2 * margin - side - 16, height: lead) : CGRect(x: margin, y: top + side + under + 18, width: side, height: 240) }
    var list: CGRect {
        let x = phone ? margin : margin + side + max(36, min(85, size.width * 0.077)), y = phone ? top + lead + under + 14 : x < Self.title ? top : top - 44
        return CGRect(x: x, y: y, width: size.width - x - margin, height: max(0, size.height - y))
    }
}

/// Picking songs for a new playlist. Each one's cover flies into the playlist's picture, and back out of it.
struct Starter: View {
    let start: Start, top: CGFloat, margin: CGFloat, phone: Bool, calm: Bool
    var title: String
    /// A text size, which follows the phone's own setting.
    var points: (CGFloat) -> CGFloat = { $0 }
    var touch: () -> Void = {}
    let make: (String, [Track], CGRect) -> Void

    private struct Trip: Identifiable { let id: String, track: Track, from: CGRect, to: CGRect?, out: Bool }
    private final class Places { var at: [String: CGRect] = [:] }

    @State private var trips: [Trip] = []
    @State private var places = Places()
    @State private var turns = 0.0
    @State private var bump = 0
    @FocusState private var writing: Bool
    @FocusState private var finding: Bool

    var body: some View {
        GeometryReader { g in
            let seats = start.seats, p = StarterPlace(size: g.size, top: top, margin: margin, phone: phone, extra: seats.count { $0.small })
            ZStack(alignment: .topLeading) {
                list(p).frame(width: p.list.width, height: p.list.height).offset(x: p.list.minX, y: p.list.minY)
                slots(p, filled: seats.count { !$0.small })
                ForEach(seats, id: \.track.id) { s in seat(s.track, p.seat(s.at, small: s.small), s.small ? nil : s.at) }
                words(p).frame(width: p.words.width, height: p.words.height, alignment: .topLeading).offset(x: p.words.minX, y: p.words.minY)
                ForEach(trips) { t in Flown(track: t.track, music: start.music, from: t.from, to: t.to) { land(t) } }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .coordinateSpace(.named("starter"))
        .foregroundStyle(.white)
    }

    private func font(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: points(s), weight: w, design: .rounded) }
    private var grey: Color { Color(white: 0.67) }
    private var ease: Animation? { calm ? nil : .spring(duration: 0.38 * slow, bounce: 0.14) }

    private func slots(_ p: StarterPlace, filled: Int) -> some View {
        ForEach(0..<4, id: \.self) { i in
            let r = p.seat(i, small: false), next = i == filled
            corner(i).fill(Color(white: next ? 0.19 : 0.12))
                .overlay { if next { Image(systemName: "plus").font(.system(size: r.width * 0.19, weight: .medium)).foregroundStyle(Color(white: 0.89)).transition(.opacity) } }
                .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                .animation(.easeOut(duration: 0.2), value: next)
        }
        .accessibilityHidden(true)
    }

    private func corner(_ i: Int?) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: i == nil || i == 0 ? 6 : 0, bottomLeadingRadius: i == nil || i == 2 ? 6 : 0, bottomTrailingRadius: i == nil || i == 3 ? 6 : 0, topTrailingRadius: i == nil || i == 1 ? 6 : 0)
    }

    private func seat(_ t: Track, _ r: CGRect, _ i: Int?) -> some View {
        Seat(track: t, music: start.music, shape: corner(i), bump: trips.contains { $0.id == t.id } ? 0 : bump) { take(t, from: r) }
            .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            .opacity(trips.contains { $0.id == t.id } ? 0 : 1)
            .transition(.asymmetric(insertion: .identity, removal: .opacity))
    }

    private func words(_ p: StarterPlace) -> some View {
        let n = start.chosen.count
        return VStack(alignment: .leading, spacing: 0) {
            Text(n == 0 ? title : Say.songs(n)).font(font(phone ? 20 : 24, .bold)).contentTransition(.numericText(value: Double(n))).lineLimit(2).minimumScaleFactor(0.8).id(n == 0).transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.1)), removal: .opacity.animation(.easeOut(duration: 0.08))))
            Text(n == 0 ? Say.pickToStart : n < 4 ? Say.addMoreOrName : Say.giveName).font(font(16)).foregroundStyle(grey).padding(.top, 2).lineLimit(2).id(n == 0 ? 0 : min(n / 4, 1) + 1).transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.1)), removal: .opacity.animation(.easeOut(duration: 0.08))))
            if n > 0 {
                VStack(spacing: phone ? 8 : 12) {
                    TextField("", text: Bindable(start).name, prompt: Text(Say.name).foregroundStyle(Color(white: 0.6)))
                        .textFieldStyle(.plain).font(font(phone ? 17 : 19, .semibold)).focused($writing).onSubmit { go(p) }.submitLabel(.done)
                        .padding(.horizontal, 14).frame(height: phone ? 42 : 46).background(.white.opacity(0.1), in: .rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 2).opacity(writing ? 1 : 0) }
                        .accessibilityLabel(Say.playlistName)
                    Button { go(p) } label: { Text(Say.makePlaylist).font(font(16, .semibold)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: phone ? 42 : 46).background(.white, in: .capsule) }
                        .buttonStyle(Pressed()).disabled(!start.ready).opacity(start.ready || start.making ? 1 : 0.35)
                }
                .padding(.top, phone ? 8 : 18)
                .transition(.opacity.combined(with: .offset(y: 10)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(ease, value: n)
    }

    private func list(_ p: StarterPlace) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true).font(.system(size: 15, weight: .semibold)).foregroundStyle(grey)
                    TextField("", text: Bindable(start).text, prompt: Text(Say.findSong).foregroundStyle(grey)).textFieldStyle(.plain).font(font(16)).autocorrectionDisabled().submitLabel(.search).focused($finding).onSubmit { if !phone, start.searching, let t = start.left.first { add(t, p) } }.accessibilityLabel(Say.findSong).onChange(of: start.finding) { finding = true }
                    if !start.text.isEmpty {
                        Button { start.text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(grey).frame(width: 28, height: 36).contentShape(.rect) }.buttonStyle(Pressed()).accessibilityLabel(Say.clear)
                    }
                }
                .padding(.leading, 12).padding(.trailing, 8).frame(height: 36).background(.white.opacity(0.1), in: .capsule)
                if !start.searching {
                    Button(action: others) { Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold)).foregroundStyle(grey).rotationEffect(.degrees(turns * 360)).frame(width: 36, height: 36).contentShape(.circle) }
                        .buttonStyle(Pressed(round: true)).help(Say.showOthers).accessibilityLabel(Say.showOthers)
                }
            }
            if start.searching, start.offered.isEmpty { Text(Say.nothingInLibraryMatches).font(font(16)).foregroundStyle(grey).frame(maxWidth: .infinity).padding(.top, 40) }
            ScrollView {
                LazyVGrid(columns: phone ? Array(repeating: GridItem(.flexible(), spacing: 12), count: points(1) > 1.6 ? 2 : 3) : [GridItem(.adaptive(minimum: 118), spacing: 18)], alignment: .leading, spacing: 16) {
                    ForEach(Array(start.left.enumerated()), id: \.element.id) { i, t in
                        Offer(track: t, music: start.music, away: trips.contains { $0.id == t.id }, wait: calm || start.searching || trips.contains { $0.id == t.id } ? nil : 0.024 * Double(i), title: font(14, .semibold), sub: font(14)) { add(t, p) }
                            .onGeometryChange(for: CGRect.self) { let f = $0.frame(in: .named("starter")); return CGRect(x: f.minX, y: f.minY, width: f.width, height: f.width) } action: { r in
                                places.at[t.id] = r
                                if let k = trips.firstIndex(where: { $0.id == t.id && $0.out && $0.to == nil }) { trips[k] = Trip(id: t.id, track: t, from: trips[k].from, to: r, out: true) }
                            }
                            .transition(.asymmetric(insertion: .opacity, removal: calm ? .opacity : .identity))
                    }
                }
                .padding(.top, 4).padding(.bottom, 130)
            }
            .scrollIndicators(.never).scrollDismissesKeyboard(.immediately)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.78), .init(color: .clear, location: 0.97)], startPoint: .top, endPoint: .bottom))
        }
    }

    private func add(_ t: Track, _ p: StarterPlace) {
        guard !start.making, !trips.contains(where: { $0.id == t.id }) else { return }
        let from = places.at[t.id]
        touch()
        withAnimation(ease) { start.add(t) }
        guard !calm, let from, let s = start.seats.first(where: { $0.track.id == t.id }) else { return }
        let now = StarterPlace(size: p.size, top: p.top, margin: p.margin, phone: p.phone, extra: start.seats.count { $0.small })
        trips.append(Trip(id: t.id, track: t, from: from, to: now.seat(s.at, small: s.small), out: false))
    }

    private func take(_ t: Track, from r: CGRect) {
        guard !start.making, !trips.contains(where: { $0.id == t.id }) else { return }
        touch()
        guard !calm, start.offered.contains(where: { $0.id == t.id }) else { return withAnimation(ease) { start.take(t) } }
        places.at[t.id] = nil
        trips.append(Trip(id: t.id, track: t, from: r, to: nil, out: true))
        Task {
            withAnimation(ease) { start.take(t) }
            // Its place is scrolled out of sight, so there's nowhere to fly to.
            try? await Task.sleep(for: .milliseconds(200))
            trips.removeAll { $0.id == t.id && $0.to == nil }
        }
    }

    private func land(_ t: Trip) {
        trips.removeAll { $0.id == t.id }
        if !t.out { bump += 1; touch() }
    }

    private func others() {
        withAnimation(calm ? nil : .spring(duration: 0.6 * slow, bounce: 0.1)) { turns += 1 }
        start.others()
    }

    private func go(_ p: StarterPlace) {
        guard start.ready else { return writing = true }
        writing = false
        start.making = true
        make(start.name, start.chosen, start.seats.count { !$0.small } == 4 ? p.box : p.seat(0, small: false))
    }
}

struct Pressed: ButtonStyle {
    var round = false
    func makeBody(configuration c: Configuration) -> some View { Face(label: c.label, pressed: c.isPressed, round: round) }
    private struct Face<L: View>: View {
        let label: L, pressed: Bool, round: Bool
        @State private var over = false
        var body: some View {
            label.background { if round { Circle().fill(.white.opacity(over || pressed ? 0.12 : 0)) } }
                .onHover { over = $0 }.scaleEffect(pressed ? 0.95 : 1).animation(.snappy(duration: 0.2), value: pressed).animation(.easeOut(duration: 0.12), value: over)
        }
    }
}

struct Picture: View {
    let album: Album?, music: Music
    @State private var image: CGImage?
    var body: some View {
        let i = image ?? album.flatMap { music.art.ready($0, ArtStore.small) }
        Rectangle().fill(album.map { music.colours($0).key } ?? Color(white: 0.17))
            .overlay { if let i { Image(decorative: i, scale: 2).resizable().scaledToFill() } }.clipped()
            .overlay {
                if let album, album.thumb == nil {
                    GeometryReader { g in if g.size.width > 60 { Text(album.title).font(.system(size: 14, design: .rounded)).foregroundStyle(Color(white: 0.67)).multilineTextAlignment(.center).lineLimit(4).padding(8).frame(width: g.size.width, height: g.size.height) } }
                }
            }
            .task(id: album?.id) { if let album { image = await music.art.load(album, ArtStore.small) } }
    }
}

/// A playlist's picture: four covers, or one.
struct Four: View {
    let covers: [Album], music: Music
    var body: some View {
        if covers.count < 4 { Picture(album: covers.first, music: music).aspectRatio(1, contentMode: .fit) } else {
            VStack(spacing: 0) { ForEach(0..<2, id: \.self) { y in HStack(spacing: 0) { ForEach(0..<2, id: \.self) { x in Picture(album: covers[y * 2 + x], music: music) } } } }.aspectRatio(1, contentMode: .fit)
        }
    }
}

private struct Offer: View {
    let track: Track, music: Music, away: Bool, wait: Double?, title: Font, sub: Font, act: () -> Void
    @State private var came = false

    var body: some View {
        let a = music.lists.byID[track.album], here = came || wait == nil
        Button(action: act) {
            VStack(alignment: .leading, spacing: 0) {
                Picture(album: a, music: music).aspectRatio(1, contentMode: .fit).clipShape(.rect(cornerRadius: 6)).opacity(away ? 0 : 1).padding(.bottom, 7)
                Text(track.title).font(title)
                Text(track.artist ?? a?.artist ?? "").font(sub).foregroundStyle(Color(white: 0.67))
            }
            .lineLimit(1).contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .opacity(here ? 1 : 0).offset(y: here ? 0 : 14).scaleEffect(here ? 1 : 0.96)
        .onAppear { if let wait { withAnimation(.timingCurve(0.2, 0.9, 0.2, 1, duration: 0.42 * slow).delay(wait * slow)) { came = true } } else { came = true } }
        .accessibilityLabel("\(track.title), \(track.artist ?? a?.artist ?? "")").accessibilityHint(Say.addsIt)
    }
}

private struct Seat: View {
    let track: Track, music: Music, shape: UnevenRoundedRectangle, bump: Int, act: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: act) {
            Picture(album: music.lists.byID[track.album], music: music)
                .overlay { if over { Color.black.opacity(0.5).overlay { Image(systemName: "minus").font(.system(size: 18, weight: .bold)) }.transition(.opacity) } }
                .clipShape(shape).contentShape(.rect)
        }
        .buttonStyle(Pressed()).onHover { over = $0 }.animation(.easeOut(duration: 0.12), value: over)
        .help(Say.removeThing(track.title)).accessibilityLabel(track.title).accessibilityHint(Say.takesOut)
    }
}

/// One cover on its way, a little up and turned, then down onto its place.
private struct Flown: View {
    let track: Track, music: Music, from: CGRect, to: CGRect?, done: () -> Void
    @State private var t: CGFloat = 0

    var body: some View {
        Picture(album: music.lists.byID[track.album], music: music).clipShape(.rect(cornerRadius: 6)).shadow(color: .black.opacity(0.6), radius: 14, y: 12)
            .modifier(Arc(t: t, from: from, to: to ?? from))
            .allowsHitTesting(false).accessibilityHidden(true)
            .onAppear(perform: go).onChange(of: to) { go() }
    }

    private func go() {
        guard to != nil, t == 0 else { return }
        withAnimation(.timingCurve(0.35, 0.1, 0.2, 1, duration: 0.46 * slow)) { t = 1 } completion: { done() }
    }

    private struct Arc: ViewModifier, Animatable {
        var t: CGFloat
        let from: CGRect, to: CGRect
        nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }
        func body(content: Content) -> some View {
            let up = sin(.pi * t), w = from.width + (to.width - from.width) * t
            content.frame(width: w, height: w).scaleEffect(1 + 0.08 * up).rotationEffect(.degrees(-5 * up))
                .position(x: from.midX + (to.midX - from.midX) * t, y: from.midY + (to.midY - from.midY) * t - 46 * up)
        }
    }
}
