import AVKit
import SwiftUI

struct Controls: View {
    let state: RoomState, leave: () -> Void, toggle: () -> Void, press: (Bool) -> Void
    static var words: CGFloat { Type.tall(23, 18) + Type.tall(21, 16) }
    static var time: CGFloat { Type.tall(18, 15) - 18 }
    static var high: CGFloat { 144 + words + time }

    @State private var drag: Double?
    @State private var back = 0
    @State private var ahead = 0

    /// One you've stopped liking plays from its album, and Room goes along.
    private func play() {
        guard let t = state.tracks[safe: state.pick] else { return }
        let (r, at) = model.place(t, state.pick, in: state.record)
        model.begin([r], at: at, from: state.from)
        if r != state.record { leave() }
    }

    var body: some View {
        let p = model.player, open = state.queue, here = state.here || (open && p.song != nil), c = open ? .plain : state.face.map { model.colours($0) } ?? .plain
        let track = here ? p.song?.track : state.tracks[safe: state.pick]
        let long = Double(track?.ms ?? 0) / 1000, at = here ? drag ?? min(p.seconds, long) : min(state.from, long)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(track?.title ?? "").font(.system(size: Type.points(18), weight: .semibold, design: .rounded)).frame(height: Type.tall(23, 18))
                    Text(track?.artist ?? state.face?.artist ?? "").font(.system(size: Type.points(16), design: .rounded)).foregroundStyle(c.dim).frame(height: Type.tall(21, 16))
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let track {
                    Button { Touch.tap(); model.like(track) } label: { Heart(music: model, track: track, size: 22, calm: model.calm).frame(width: 44, height: 44).contentShape(.rect) }
                        .buttonStyle(Press()).padding(.trailing, -10).accessibilityLabel(model.isLiked(track) ? Say.unlikeSong(track.title) : Say.likeSong(track.title))
                }
            }
            .frame(height: Self.words)
            // A new song has a heart of its own, so that one doesn't beat.
            .id(track?.id).transition(.opacity)
            .opacity(open ? 0 : 1).accessibilityHidden(open)
            bar(at, long, c, on: here).padding(.top, 4)
            HStack {
                time(at, track?.id ?? "", p.forward)
                Spacer()
                time(long, track?.id ?? "", p.forward)
            }
            .overlay { if here, p.room != nil { rooms.transition(.opacity) } }
            .foregroundStyle(drag == nil ? c.dim : c.ink).offset(y: drag == nil ? 0 : 5).padding(.top, -4)
            keys(here, c).padding(.top, 4)
        }
        .foregroundStyle(c.ink).padding(.horizontal, 20).padding(.bottom, 26)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .animation(model.calm ? .easeOut(duration: 0.16) : .snappy46, value: here)
        .animation(.easeOut(duration: 0.2), value: track?.id)
        .animation(.easeOut(duration: 0.2), value: open)
        .animation(.spring(duration: 0.25), value: drag == nil)
    }

    private func bar(_ at: Double, _ long: Double, _ c: Colours, on: Bool) -> some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(c.ink.opacity(0.24))
                Rectangle().fill(c.ink).frame(width: long > 0 ? w * at / long : 0)
            }
            .frame(height: drag == nil ? 6 : 14).clipShape(.capsule).frame(height: 26).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if on { if drag == nil { Touch.step() }; drag = long * min(max(v.location.x / w, 0), 1) }
            }.onEnded { _ in
                if let d = drag { Touch.tap(); model.player.seek(d) }
                drag = nil
            })
        }
        .frame(height: 26)
        .accessibilityElement().accessibilityLabel(Say.time).accessibilityValue(Say.of(clock(at), clock(long)))
        .accessibilityAdjustableAction { d in if on { model.player.seek(min(max(at + (d == .increment ? 15 : -15), 0), long)) } }
    }

    private func time(_ s: Double, _ song: String, _ forward: Bool) -> some View {
        Text(clock(s)).font(.system(size: Type.points(15), design: .rounded)).monospacedDigit().modifier(Rolling(on: song, down: !forward))
    }

    private var rooms: some View {
        let s = model.speakers, l = s.playing.map(s.name)
        return Label(ListFormatter.localizedString(byJoining: l), systemImage: l.count > 1 ? "hifispeaker.2.fill" : "hifispeaker.fill")
            .labelIconToTitleSpacing(5).font(.system(size: Type.points(14), weight: .semibold, design: .rounded)).lineLimit(1).padding(.horizontal, 60)
            .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: l).opacity(drag == nil ? 1 : 0)
            .accessibilityLabel(Say.playingOn(ListFormatter.localizedString(byJoining: l)))
    }

    private func keys(_ here: Bool, _ c: Colours) -> some View {
        let playing = here && model.player.playing
        return ZStack {
            HStack {
                ZStack {
                    if here, !model.speakers.rooms.isEmpty { SpeakerKey(c: c).transition(.opacity) }
                    else if here { Output(ink: c.ink).frame(width: 44, height: 44).accessibilityLabel(Say.airPlay).transition(.opacity) }
                    else if let a = model.player.song?.album {
                        Button(action: leave) { Small(album: a).frame(width: 36, height: 36).frame(width: 44, height: 60).contentShape(.rect) }
                            .accessibilityLabel(Say.openPlaying).transition(.opacity)
                    }
                }.offset(x: -5)
                Spacer()
                Button(action: toggle) {
                    ZStack {
                        if let n = state.added, !state.queue { Text("+\(n)").font(.system(size: 16, weight: .bold, design: .rounded)).minimumScaleFactor(0.6).transition(.scale(scale: 0.4).combined(with: .opacity)) }
                        else { Image(systemName: state.queue ? "xmark" : "list.bullet").font(.system(size: 18, weight: .semibold)).contentTransition(.symbolEffect(.replace)).transition(.scale(scale: 0.4).combined(with: .opacity)) }
                    }
                    .foregroundStyle(.white).frame(width: 44, height: 44).contentShape(.circle)
                    .animation(model.calm ? .easeOut(duration: 0.16) : .snappy46, value: state.added).animation(.easeOut(duration: 0.2), value: state.queue)
                }
                .buttonStyle(Press(told: press)).accessibilityLabel(state.queue ? Say.closeQueue : Say.queue)
            }
            Group {
                key("backward.fill", Say.previous, 30, back) { back += 1; Touch.tap(); model.skip(-1) }.offset(x: here ? -82 : 0)
                key("forward.fill", Say.next, 30, ahead) { ahead += 1; Touch.tap(); model.skip(1) }.offset(x: here ? 82 : 0)
            }
            .scaleEffect(here ? 1 : 0.4).opacity(here ? 1 : 0).allowsHitTesting(here).accessibilityHidden(!here)
            key(playing ? "pause.fill" : "play.fill", playing ? Say.pause : Say.play, 44) { Touch.tap(); here ? model.toggle() : play() }
                .opacity(here || model.can(state.record) ? 1 : 0.4).disabled(!here && !model.can(state.record))
        }
        .frame(height: 60).buttonStyle(Press())
    }

    private func key(_ icon: String, _ name: String, _ size: CGFloat, _ bounce: Int = 0, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: icon).font(.system(size: size)).contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce.down, options: .speed(1.4), value: model.calm ? 0 : bounce).frame(width: 66, height: 60).contentShape(.rect) }.accessibilityLabel(name)
    }
}

private struct Press: ButtonStyle {
    var told: (Bool) -> Void = { _ in }
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.86 : 1).animation(.spring(duration: c.isPressed ? 0.12 : 0.34, bounce: 0.2), value: c.isPressed).onChange(of: c.isPressed) { _, on in told(on) }
    }
}

private struct Small: UIViewRepresentable {
    let album: Album
    func makeUIView(context: Context) -> CoverView { CoverView() }
    func updateUIView(_ v: CoverView, context: Context) { v.show(album) }
    func sizeThatFits(_ p: ProposedViewSize, uiView: CoverView, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions() }
}

struct Output: UIViewRepresentable {
    let ink: Color
    func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(); v.prioritizesVideoDevices = false; return v }
    func updateUIView(_ v: AVRoutePickerView, context: Context) { v.tintColor = UIColor(ink); v.activeTintColor = UIColor(ink) }
}
