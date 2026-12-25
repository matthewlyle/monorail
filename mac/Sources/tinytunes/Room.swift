import SwiftUI

struct RoomPlace {
    let margin, side, top, right, list: CGFloat
    init(_ s: CGSize) {
        let edge = (s.width * 0.07).rounded(), gap = min(edge, 100)
        // 184 is the controls under the cover. They stay clear of the tab bar, which takes the bottom 86.
        side = max(160, min(390, s.width * 0.33, s.height - 318)).rounded()
        top = min((s.height - side - 184) / 2, s.height - side - 184 - 86).rounded()
        list = min(520, s.width - 2 * edge - side - gap)
        margin = ((s.width - side - gap - list) / 2).rounded()
        right = margin + side + gap
    }
    var cover: CGRect { CGRect(x: margin, y: top, width: side, height: side) }
}

struct Words: View {
    @Environment(Model.self) private var model
    let place: RoomPlace

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let r = model.reading, let a = model.face {
                ZStack(alignment: .topLeading) {
                    Transport(album: a, place: place)
                    Songs(record: r, album: a, place: place)
                }
                .foregroundStyle(model.colours(a).ink)
                .animation(.easeOut(duration: 0.2), value: a.id)
            }
        }
    }
}

private struct Songs: View {
    @Environment(Model.self) private var model
    let record: Record, album: Album, place: RoomPlace
    @State private var hand = Hand()
    @State private var scroll = ScrollPosition()

    var body: some View {
        // The top fades what scrolls under it, and never the title at rest.
        let c = model.colours(album), clear = min(0.1, place.top / max(1, model.size.height))
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let now = model.now(record), own = model.isYours(record)
                    Text(now.title).font(.system(size: 44, weight: .bold, design: .rounded)).tracking(-0.6).lineLimit(2).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader).accessibilityAction(named: Say.nextAlbum) { model.step(1) }.accessibilityAction(named: Say.previousAlbum) { model.step(-1) }
                    HStack(spacing: 0) {
                        if let artist = record.artist {
                            Name(artist: artist, colours: c)
                            if let y = album.year { Text(dot + String(y)).accessibilityLabel(String(y)) }
                        } else { Text(record.isLiked ? Say.songs(model.lists.liked?.count ?? 0) : now.line).contentTransition(.numericText()) }
                        Spacer(minLength: 12)
                        DownloadButton(record: record, colours: c).id(record.id).padding(.vertical, -6)
                        if own, !model.offline, let p = model.playlist(record) { Dots(playlist: p, ink: c.ink).padding(.vertical, -6) }
                    }
                    .lineLimit(1).font(.system(size: 20, design: .rounded)).foregroundStyle(c.dim).padding(.top, 6).padding(.bottom, 18)
                    LazyVStack(spacing: 0) {
                        // The same song can be in a playlist twice, so its place is its identity.
                        ForEach(Array(zip(model.keys, model.tracks).enumerated()), id: \.element.0) { i, x in
                            if own, !model.offline { row(x.1, i, c).modifier(Movable(hand: hand, key: x.0, at: i, ink: c.ink) { lift(x.0, i, $0) } dropped: { drop(x.1) }) } else { row(x.1, i, c) }
                        }
                    }
                    if let day = record.kind == .album ? album.released : nil { Text(day).font(.system(size: 15, design: .rounded)).foregroundStyle(c.dim).padding(.top, 18) }
                }
                .padding(.leading, 40).padding(.trailing, 12).padding(.top, place.top - 6).padding(.bottom, max(104, model.size.height * 0.23))
                .frame(width: 40 + place.list + 12).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollPosition($scroll).coordinateSpace(.named("songs"))
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { hand.scrolled = $1; hand.follow(model.tracks.count) }
            .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .clear, location: clear * 0.2), .init(color: .black, location: clear), .init(color: .black, location: 0.78), .init(color: .clear, location: 0.94)], startPoint: .top, endPoint: .bottom))
            .onChange(of: model.pick) { _, i in
                guard model.keys.indices.contains(i), hand.key == nil, !model.isEditing else { return }
                withAnimation(.smooth42) { proxy.scrollTo(model.keys[i], anchor: i < 3 ? .bottom : nil) }
            }
        }
        .id(record.id)
        .opacity(model.hushed ? 0 : 1).animation(.easeOut(duration: (model.hushed ? 0.1 : 0.2) * slow), value: model.hushed)
        .padding(.leading, place.right - 40)
    }

    private func lift(_ key: Int, _ i: Int, _ y: CGFloat) {
        if hand.key == nil {
            hand.key = key
            (hand.from, hand.to) = (i, i)
            hand.start = y + hand.scrolled
            hand.reaching = Task {
                while !Task.isCancelled {
                    // Near an edge the list moves on by itself, faster the closer you are.
                    let low = model.size.height * 0.78, by: CGFloat = hand.y < 90 ? (hand.y - 90) / 9 : hand.y > low ? (hand.y - low) / 9 : 0
                    if by != 0 { scroll.scrollTo(y: max(0, hand.scrolled + max(-14, min(14, by)))) }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }
        hand.y = y
        hand.follow(model.tracks.count)
    }

    private func drop(_ t: Track) {
        hand.reaching?.cancel()
        let from = hand.from, to = hand.to, key = hand.key
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if from != to { model.move(song: from, to: to) }
            hand.lift -= CGFloat(to - from) * Hand.row
            (hand.from, hand.dropping) = (to, true)
        }
        withAnimation(model.calm ? nil : .spring(duration: 0.3 * slow, bounce: 0.2)) { hand.lift = 0 } completion: { if hand.key == key { hand.key = nil; hand.dropping = false } }
    }

    private func row(_ t: Track, _ i: Int, _ c: Colours) -> Row {
        let cover = record.kind == .playlist ? model.lists.byID[t.album] : nil
        return Row(track: t, number: i + 1, on: model.pick == i, colours: c, inLikes: record.isLiked, cover: cover, play: { model.play(i) }, add: { model.enqueue(song: i, next: $0) }, radio: { model.startRadio(t) }, remove: model.isYours(record) && !model.offline ? { model.remove(song: i) } : nil)
    }
}

/// The song being dragged to another place in a playlist.
@Observable private final class Hand {
    static let row: CGFloat = 54
    var key: Int?
    var from = 0
    var to = 0
    var lift: CGFloat = 0
    var dropping = false
    @ObservationIgnored var start: CGFloat = 0
    @ObservationIgnored var y: CGFloat = 0
    @ObservationIgnored var scrolled: CGFloat = 0
    @ObservationIgnored var reaching: Task<Void, Never>?

    func follow(_ n: Int) {
        guard key != nil, !dropping else { return }
        lift = y + scrolled - start
        let t = min(max(0, from + Int((lift / Self.row).rounded())), n - 1)
        if t != to { to = t }
    }
}

private struct Movable: ViewModifier {
    let hand: Hand, key: Int, at: Int, ink: Color, moved: (CGFloat) -> Void, dropped: () -> Void
    func body(content: Content) -> some View {
        let mine = hand.key == key, aside: CGFloat = hand.key == nil || hand.dropping || mine ? 0 : at > hand.from && at <= hand.to ? -Hand.row : at < hand.from && at >= hand.to ? Hand.row : 0
        content
            .background { if mine { RoundedRectangle(cornerRadius: 12).fill(ink.opacity(0.14)).padding(.horizontal, -8) } }
            .scaleEffect(mine && !hand.dropping ? 1.02 : 1).animation(.snappy(duration: 0.2), value: mine && !hand.dropping)
            .offset(y: mine ? hand.lift : aside).animation(mine || hand.dropping || hand.key == nil ? nil : .snappy(duration: 0.24 * slow), value: aside)
            .zIndex(mine ? 1 : 0)
            // Ahead of the click, or letting go would play it.
            .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("songs")).onChanged { moved($0.location.y) }.onEnded { _ in dropped() })
    }
}

private struct Dots: View {
    @Environment(Model.self) private var model
    let playlist: Playlist, ink: Color
    var body: some View {
        Menu {
            Button(Say.renameMenu) { model.question = .rename(playlist) }
            Button(Say.deletePlaylistMenu) { model.question = .delete(playlist) }
        } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(ink).frame(width: 36, height: 36).contentShape(.circle) }
            .menuStyle(.button).buttonStyle(Dip(round: ink)).menuIndicator(.hidden).fixedSize().help(Say.more).accessibilityLabel(Say.moreFor(playlist.title))
    }
}

/// The playlists to add some songs to, with a tick on those that have them.
struct AddMenu: View {
    let model: Model, songs: [Track]
    var body: some View {
        Menu(Say.addToPlaylist) {
            let all = model.targets(songs)
            Button(Say.newPlaylistMenu) { model.question = .name(songs) }
            if !all.isEmpty { Divider() }
            ForEach(all) { t in
                Toggle(isOn: Binding { t.has } set: { _ in model.add(songs, to: t.playlist) }) { Label { Text(t.playlist.title) } icon: { Image(nsImage: model.icon(t.covers)) } }.labelStyle(.titleAndIcon)
            }
        }
    }
}

private struct Name: View {
    @Environment(Model.self) private var model
    let artist: String, colours: Colours
    @State private var over = false
    var body: some View {
        Button(artist) { model.openArtist(artist) }.buttonStyle(Still()).foregroundStyle(over ? colours.ink : colours.dim).onHover { over = $0 }
    }
}

struct Row: View {
    @Environment(Model.self) private var model
    let track: Track, number: Int, on: Bool, colours: Colours, inLikes: Bool; var cover: Album? = nil; let play: () -> Void, add: (Bool) -> Void, radio: () -> Void; var remove: (() -> Void)? = nil
    @State var over = false

    var body: some View {
        let liked = model.isLiked(track), mark = model.downloads.mark(track), can = model.canPlay(track)
        Button(action: play) {
            HStack(spacing: 14) {
                if let cover {
                    Cover(album: cover).frame(width: 40, height: 40).clipShape(.rect(cornerRadius: coverCorner, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).fontWeight(on ? .semibold : .regular).foregroundStyle(colours.ink)
                        Text(track.artist ?? cover.artist).font(.system(size: 14, design: .rounded))
                    }
                    .lineLimit(1)
                } else {
                    Text(number, format: .number).monospacedDigit().scaleEffect(mark == .coming ? 0.4 : 1).opacity(mark == .coming ? 0 : 1)
                        .overlay { if mark == .coming { Turning().transition(.opacity) } }
                        .frame(width: 26, alignment: .trailing).animation(model.calm ? nil : .easeOut(duration: 0.22), value: mark == .coming)
                    Text(track.artist.map { track.title + dot + $0 } ?? track.title).fontWeight(on ? .semibold : .regular).lineLimit(1)
                }
                Spacer(minLength: inLikes ? 0 : KeptMark.shows(track, model) ? 76 : 54)
                if inLikes { Text(Liked.day(model.liked(track) ?? 0)).lineLimit(1).fixedSize().frame(minWidth: 68, alignment: .trailing).opacity(over ? 0 : 1) }
                Text(clock(Double(track.ms) / 1000)).monospacedDigit().frame(minWidth: 40, alignment: .trailing)
            }
            .font(.system(size: 16, design: .rounded)).foregroundStyle(on || over ? colours.ink : colours.dim)
            .frame(height: cover == nil ? 34 : 54).contentShape(.rect)
            // One you stop liking stays until you leave, so a wrong click is easy to undo.
            .opacity(!can ? 0.35 : inLikes && !liked && !over ? 0.45 : 1).animation(.easeOut(duration: 0.25), value: can)
            .background { Landing(track: track, ink: colours.ink).padding(.leading, cover == nil ? 0 : -8).padding(.trailing, -8) }
        }
        .contextMenu {
            Button(Say.play, action: play)
            Button(Say.playNext) { add(true) }
            Button(Say.addToQueue) { add(false) }
            if !model.offline { AddMenu(model: model, songs: [track]) }
            Divider()
            Button(liked ? Say.unlike : Say.like) { model.like(track) }
            Button(Say.startRadio, action: radio)
            if let remove { Divider(); Button(Say.removeFromPlaylist, action: remove) }
            KeepItems(l: model.keeping(track))
        }
        .buttonStyle(Still())
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) {
                KeptMark(track: track).foregroundStyle(on || over ? colours.ink : colours.dim).padding(.trailing, 8).opacity(can ? 1 : 0.35)
                if over, can {
                    Button { add(false) } label: { Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(colours.ink).frame(width: 34, height: 34).contentShape(.rect) }
                        .buttonStyle(Dip(round: colours.ink)).help(Say.addToQueue).accessibilityLabel(Say.addSongToQueue(track.title))
                }
                if over || liked && !inLikes { HeartButton(track: track, ink: on || over ? colours.ink : colours.dim) }
            }
            .padding(.trailing, 46)
        }
        .accessibilityAddTraits(on ? .isSelected : []).padding(.leading, cover == nil ? -40 : 0).onHover { over = $0 }
    }
}

struct HeartButton: View {
    @Environment(Model.self) private var model
    let track: Track, ink: Color
    var size: CGFloat = 14
    var body: some View {
        let on = model.isLiked(track)
        Button { model.like(track) } label: { Heart(music: model, track: track, size: size, calm: model.calm).foregroundStyle(ink).frame(width: 34, height: 34).contentShape(.rect) }
            .buttonStyle(Dip(round: ink)).help(on ? Say.unlike : Say.like).accessibilityLabel(on ? Say.unlikeSong(track.title) : Say.likeSong(track.title))
    }
}

func clock(_ s: Double) -> String {
    let n = Int(s)
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
}

private struct Transport: View {
    @Environment(Model.self) private var model
    let album: Album, place: RoomPlace
    @State private var drag: Double?
    @State private var back = 0
    @State private var ahead = 0

    var body: some View {
        let c = model.colours(album), p = model.player, here = model.showsPlaying
        let i = here ? model.row(p.song!, in: model.tracks) : model.pick
        let track = model.tracks.indices.contains(i) ? model.tracks[i] : here ? p.song!.track : nil
        let length = Double(track?.ms ?? 0) / 1000, at = here ? drag ?? min(p.seconds, length) : 0
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                Text(track?.title ?? "").font(.system(size: 18, weight: .semibold, design: .rounded)).frame(height: 26)
                Text(track?.artist ?? album.artist).font(.system(size: 16, design: .rounded)).foregroundStyle(c.dim).frame(height: 22)
              }
              .lineLimit(1).contentTransition(.opacity)
              Spacer(minLength: 0)
              // Its right edge is the time bar's. A new song has a heart of its own, so that one doesn't beat.
              if let track { HeartButton(track: track, ink: c.ink, size: 20).id(track.id).padding(.top, 6).padding(.trailing, -6) }
            }
            .frame(height: 60, alignment: .top)

            bar(at, length, c, on: here)
            HStack {
                time(at, of: track?.id ?? "", forward: p.forward)
                Spacer(minLength: 0)
                time(length, of: track?.id ?? "", forward: p.forward)
            }
            .foregroundStyle(drag == nil ? c.dim : c.ink)
            // Only a new song or album rolls the digits. Ticking doesn't.
            .animation(model.calm ? nil : .snappy46, value: track?.id)

            HStack(spacing: min(34, (place.side - 180) / 2)) {
                icon("backward.fill", Say.previous, size: 28, wide: 58, bounce: back) { back += 1; model.skip(-1) }.offset(x: here ? 0 : 92).scaleEffect(here ? 1 : 0.4).opacity(here ? 1 : 0).allowsHitTesting(here).accessibilityHidden(!here)
                icon(here && p.playing ? "pause.fill" : "play.fill", here && p.playing ? Say.pause : Say.play, size: 40, wide: 64) { here ? model.toggle() : model.play() }.zIndex(1)
                icon("forward.fill", Say.next, size: 28, wide: 58, bounce: ahead) { ahead += 1; model.skip(1) }.offset(x: here ? 0 : -92).scaleEffect(here ? 1 : 0.4).opacity(here ? 1 : 0).allowsHitTesting(here).accessibilityHidden(!here)
            }
            .frame(maxWidth: .infinity).frame(height: 64)
            .animation(model.calm ? nil : .snappy46, value: here)
        }
        .onChange(of: track?.id) { drag = nil }
        .frame(width: place.side).padding(.leading, place.margin).padding(.top, place.top + place.side + 20)
    }

    private func bar(_ at: Double, _ length: Double, _ c: Colours, on: Bool) -> some View {
        Rectangle().fill(c.ink.opacity(0.24))
            .overlay(alignment: .leading) { Rectangle().fill(c.ink).frame(width: length > 0 ? place.side * min(1, at / length) : 0) }
            .frame(height: drag == nil ? 6 : 12).clipShape(.capsule).frame(height: 22).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if on { drag = length * min(max(g.location.x / place.side, 0), 1) }
            }.onEnded { _ in
                if let d = drag { model.player.seek(d) }
                drag = nil
            })
            .animation(model.calm ? nil : .spring(duration: 0.25), value: drag == nil)
            .accessibilityRepresentation {
                // A slider crashes when its step is longer than its range, so a very short song still gets 15 seconds.
                Slider(value: Binding { min(at, length) } set: { if on { model.player.seek($0) } }, in: 0...max(15, length), step: 15) { Text(Say.time) }.accessibilityValue(Say.of(clock(at), clock(length)))
            }
    }

    private func time(_ s: Double, of song: String, forward: Bool) -> some View {
        Text(clock(s)).font(.system(size: 15, design: .rounded)).monospacedDigit().modifier(Rolling(on: song, down: !forward))
    }

    private func icon(_ name: String, _ label: String, size: CGFloat, wide: CGFloat, bounce: Int = 0, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: name).font(.system(size: size)).contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce.down, options: .speed(1.4), value: model.calm ? 0 : bounce).frame(width: wide, height: wide).contentShape(.rect)
        }
        .buttonStyle(Dip(round: model.colours(album).ink)).accessibilityLabel(label)
    }
}
