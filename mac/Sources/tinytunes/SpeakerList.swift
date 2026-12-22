import SwiftUI

/// The round glass button at the end of the bar.
struct SpeakerButton: View {
    @Environment(Model.self) private var model

    var body: some View {
        let s = model.speakers, away = model.player.room != nil
        Button { s.show(!s.open) } label: {
            Image(systemName: s.playing.count > 1 ? "hifispeaker.2.fill" : s.icon(s.current)).font(.system(size: 19, weight: .medium)).contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, isActive: model.player.waiting && away)
                .foregroundStyle(away ? .black : model.barInk)
                .frame(width: BarPlace.tall, height: BarPlace.tall).background { Circle().fill(.white).opacity(away ? 1 : 0) }.contentShape(.circle)
        }
        .buttonStyle(Dip(round: away ? .black : model.barInk))
        .glassEffect(.regular.tint(model.barInk == .white ? Color(white: 0.1, opacity: 0.55) : Color(white: 1, opacity: 0.5)).interactive(), in: .circle)
        .animation(.easeOut(duration: 0.2), value: away)
        .accessibilityLabel("Speakers").accessibilityValue("Playing on \(ListFormatter.localizedString(byJoining: s.playing.map(s.name)))")
    }
}

/// The list the button turns into.
struct SpeakerList: View {
    @Environment(Model.self) private var model
    static let wide: CGFloat = 330, row: CGFloat = 56, step: CGFloat = 60

    /// Where the open list sits: level with the button, on the side that leaves a record's controls clear.
    static func frame(_ model: Model) -> CGRect {
        let b = model.bar.speaker, right = model.isOpen || model.queueOpen
        let h = 20 + 36 + step * CGFloat(model.speakers.ids.count) + (model.speakers.message == nil ? 0 : 36)
        let x = min(max(12, right ? b.minX : b.maxX - wide), model.size.width - 12 - wide)
        return CGRect(x: x, y: b.maxY - h, width: wide, height: h)
    }

    var body: some View {
        let s = model.speakers, open = s.open, f = Self.frame(model), b = model.bar.speaker, r = open ? f : b
        ZStack(alignment: .topLeading) {
            if open { Button { s.show(false) } label: { Color.clear.contentShape(.rect) }.buttonStyle(Still()).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 0) {
                Text("Play on").font(.system(size: 15, design: .rounded)).foregroundStyle(Color(white: 0.67)).padding(.horizontal, 12).frame(height: 36)
                ForEach(Array(s.ids.enumerated()), id: \.element) { i, id in
                    SpeakerRow(id: id, ringed: s.chosen == i).padding(.top, Self.step - Self.row)
                }
                if let m = s.message { Text(m).font(.system(size: 15, design: .rounded)).foregroundStyle(Color(white: 0.67)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 12).frame(height: 36) }
            }
            .padding(10).opacity(open ? 1 : 0)
            .animation(.easeOut(duration: (open ? 0.2 : 0.09) * slow).delay(open ? 0.08 * slow : 0), value: open)
            .frame(width: f.width, height: f.height, alignment: .top)
            .background(Color(white: 0.11))
            .mask(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: open ? 26 : BarPlace.tall / 2).frame(width: r.width, height: r.height).offset(x: r.minX - f.minX, y: r.minY - f.minY)
            }
            .offset(x: f.minX, y: f.minY)
            .animation(model.calm ? nil : .spring(duration: (open ? 0.46 : 0.42) * slow, bounce: open ? 0.16 : 0), value: open)
            .animation(model.calm ? nil : .spring(duration: 0.42 * slow, bounce: 0), value: s.message)
            // It fades into the glass button only once it's nearly that size again.
            .opacity(open ? 1 : 0).animation(.easeOut(duration: (open ? 0.06 : 0.12) * slow).delay(open ? 0 : 0.22 * slow), value: open)
        }
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .allowsHitTesting(open).accessibilityHidden(!open)
    }
}

/// The row is the volume. Dragging across it changes how loud that room is, and a click never does.
private struct SpeakerRow: View {
    @Environment(Model.self) private var model
    let id: String, ringed: Bool
    @State private var over = false
    /// The volume when the drag began, once it has moved far enough to be one.
    @State private var from: Double?
    private static let wide = SpeakerList.wide - 20

    var body: some View {
        let s = model.speakers, on = s.plays(id), extra = s.extra(id), v = on ? s.volumes[id] ?? 0 : 0
        ZStack(alignment: .leading) {
            face(.white, v)
            face(.black, v).background(.white).mask(alignment: .leading) { Rectangle().frame(width: Self.wide * v) }
        }
        .frame(width: Self.wide, height: SpeakerList.row)
        .background(.white.opacity(over ? 0.1 : 0.06)).clipShape(.rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white, lineWidth: 2).opacity(ringed ? 1 : 0) }
        // Under a finger it follows exactly. Moving to another room fills with a spring.
        .animation(model.calm ? nil : .snappy46, value: on)
        .contentShape(.rect).onHover { over = $0 }
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            guard on, from != nil || abs(g.translation.width) >= 4 else { return }
            if from == nil { from = s.volumes[id] ?? 0 }
            s.volume(id, from! + g.translation.width / Self.wide)
        }.onEnded { _ in from = nil })
        .overlay { if !on { Button { s.move(to: id) } label: { Color.clear.contentShape(.rect) }.buttonStyle(Still()) } }
        .overlay(alignment: .trailing) {
            if let extra { Button { withAnimation(model.calm ? nil : .snappy46) { s.press(extra, id) } } label: { Color.clear.frame(width: 48, height: SpeakerList.row).contentShape(.rect) }.buttonStyle(Still()) }
        }
        .accessibilityElement().accessibilityLabel(s.name(id)).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(on ? "Volume \(Int((v * 100).rounded()))" : "").accessibilityAction { s.move(to: id) }
        .accessibilityActions { if let extra { Button(extra == .join ? "Play here too" : "Stop here") { s.press(extra, id) } } }
        .accessibilityAdjustableAction { d in if on { s.volume(id, v + (d == .increment ? 0.05 : -0.05)) } }
    }

    private func face(_ ink: Color, _ v: Double) -> some View {
        let extra = model.speakers.extra(id)
        return HStack(spacing: 13) {
            Image(systemName: model.speakers.icon(id)).font(.system(size: 18)).frame(width: 24)
            Text(model.speakers.name(id)).font(.system(size: 16, weight: .semibold, design: .rounded)).lineLimit(1)
            Spacer(minLength: 0)
            Text("\(Int((v * 100).rounded()))").font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit().opacity(from == nil ? 0 : 1).animation(.easeOut(duration: 0.15), value: from == nil)
        }
        .foregroundStyle(ink).padding(.horizontal, 16).frame(width: Self.wide, height: SpeakerList.row)
        // The plus turns into the minus. The volume takes its place while you drag.
        .overlay(alignment: .trailing) {
            ZStack {
                Capsule().frame(width: 14, height: 2)
                Capsule().frame(width: 14, height: 2).rotationEffect(.degrees(extra == .join ? 90 : 0))
            }
            .foregroundStyle(ink).frame(width: 40, height: 40).padding(.trailing, 8).opacity(extra == nil || from != nil ? 0 : 1)
            .animation(.easeOut(duration: 0.15), value: from == nil).animation(model.calm ? nil : .snappy46, value: extra)
        }
    }
}
