import Observation
import SwiftUI

nonisolated struct Room: Decodable, Sendable, Identifiable, Equatable {
    let id: String, name: String, volume: Int?, lead: String?
    static func == (a: Room, b: Room) -> Bool { a.id == b.id && a.name == b.name }
}

/// The rooms music can play in, and the list of them.
@Observable final class Speakers {
    static let mac = "mac"

    private(set) var rooms: [Room] = []
    private(set) var open = false
    /// One plain line under the rooms, for when something went wrong.
    private(set) var message: String?
    /// How loud each one is, from 0 to 1.
    private(set) var volumes: [String: Double] = [:]
    /// The rooms that play along with each first one.
    private var along: [String: Set<String>] = [:]
    /// Rooms being joined or taken out right now.
    @ObservationIgnored private var joining = 0
    /// The row the arrow keys are on.
    private(set) var chosen: Int?
    @ObservationIgnored private let engine: Engine
    @ObservationIgnored private let player: Player
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var missing = 0
    @ObservationIgnored private var asked: ContinuousClock.Instant?
    @ObservationIgnored private var wanted: [String: Double] = [:]
    @ObservationIgnored private var sending: Set<String> = []
    @ObservationIgnored private var watch: Task<Void, Never>?

    init(engine: Engine, player: Player) {
        self.engine = engine
        self.player = player
        volumes[Self.mac] = Double(player.volume)
        player.lost = { [weak self] m in self?.show(true, saying: m) }
        player.parted = { [weak self] r in self?.along[r.id] = nil }
        player.heir = { [weak self] old, id in
            guard let self, let new = rooms.first(where: { $0.id == id }) else { return nil }
            along[id] = along.removeValue(forKey: old.id)?.subtracting([id])
            return new
        }
    }

    var ids: [String] { [Self.mac] + rooms.map(\.id) }
    var current: String { player.room?.id ?? Self.mac }
    func name(_ id: String) -> String { rooms.first { $0.id == id }?.name ?? "This Mac" }
    /// Whether music is playing there, or paused.
    func plays(_ id: String) -> Bool { id == current || along[current]?.contains(id) == true }
    var playing: [String] { ids.filter(plays) }
    enum Extra { case join, part }
    /// What the button at the end of a room's row does. This Mac can't keep in step with a speaker, so it has none.
    func extra(_ id: String) -> Extra? {
        guard id != Self.mac, current != Self.mac else { return nil }
        return !plays(id) ? .join : playing.count > 1 ? .part : nil
    }
    func icon(_ id: String) -> String { id == Self.mac ? "laptopcomputer" : "hifispeaker.fill" }

    /// Looks for rooms. One that doesn't answer once keeps its place, because these messages can get lost.
    func find(again: Bool = true) {
        if !again, let asked, .now - asked < .seconds(20) { return }
        guard !looking else { return }
        looking = true
        asked = .now
        Task {
            let steady = joining == 0, first = current
            let l: [Room] = (try? await engine.call("rooms")) ?? []
            looking = false
            // Rooms can be joined and taken out in the Sonos app too.
            if steady, joining == 0, first == current, first != Self.mac, !player.waiting, l.contains(where: { $0.id == first && $0.lead == nil }) {
                let now = Set(l.filter { $0.lead == first }.map(\.id))
                if now != along[first] ?? [] { along[first] = now }
            }
            missing = l.isEmpty ? missing + 1 : 0
            if l.isEmpty {
                if missing > 1, player.room == nil { rooms = [] } else if missing == 1 { find() }
                if rooms.isEmpty { open = false }
                return
            }
            if l != rooms { rooms = l }
            for r in l { if let v = r.volume { heard(r.id, v) } }
        }
    }

    func show(_ on: Bool, saying m: String? = nil) {
        if on, rooms.isEmpty { return }
        // What it said stays readable while it closes.
        if on { message = m }
        chosen = nil
        guard on != open else { return }
        open = on
        watch?.cancel()
        guard on else { return }
        find()
        // Someone can turn a speaker up by hand, or change things in the Sonos app.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self, !Task.isCancelled else { return }
                find()
            }
        }
    }

    private func heard(_ id: String, _ v: Int) {
        guard wanted[id] == nil, !sending.contains(id) else { return }
        volumes[id] = Double(v) / 100
    }

    /// Plus and minus.
    func press(_ e: Extra, _ id: String) {
        guard extra(id) == e, let r = rooms.first(where: { $0.id == id }) else { return }
        message = nil
        if id == current {
            // The first room leaves, so the song moves on to the next one, and the rest join that.
            let rest = playing.filter { $0 != id }
            guard let next = rooms.first(where: { $0.id == rest.first }) else { return }
            func load() {
                player.move(to: next)
                for o in rest.dropFirst() { join(rooms.first { $0.id == o }!, true) }
            }
            guard let handed = player.hand(to: next) else { return load() }
            along[id] = nil
            along[next.id] = Set(rest.dropFirst())
            joining += 1
            Task {
                let ok = await handed.value
                joining -= 1
                if ok { return }
                // This speaker can't, so the next room loads the song itself.
                along[next.id] = nil
                along[id] = Set(rest)
                load()
            }
        } else { join(r, e == .join) }
    }

    private func join(_ r: Room, _ on: Bool) {
        let first = current
        func set(_ on: Bool) { if on { along[first, default: []].insert(r.id) } else { along[first]?.remove(r.id) } }
        set(on)
        joining += 1
        Task {
            let ok = await player.join(r, on)
            joining -= 1
            guard !ok, first == current else { return }
            set(!on)
            message = "Can't reach \(r.name)."
        }
    }

    func move(to id: String) {
        guard !plays(id) else { return }
        message = nil
        player.move(to: rooms.first { $0.id == id })
    }

    /// Follows your finger. Only the latest value is sent, so a quick drag can't leave a trail of old ones.
    func volume(_ id: String, _ to: Double) {
        let v = min(1, max(0, to))
        volumes[id] = v
        if id == Self.mac { player.volume = Float(v); return }
        wanted[id] = v
        guard sending.insert(id).inserted else { return }
        Task {
            while let v = wanted.removeValue(forKey: id) {
                let _: Done? = try? await engine.call("set_room_volume", ["room": id, "to": Int((v * 100).rounded())])
            }
            sending.remove(id)
        }
    }

    // MARK: Keys

    func choose(_ by: Int) {
        let now = chosen ?? ids.firstIndex(of: current) ?? 0
        chosen = min(max(chosen == nil ? now : now + by, 0), ids.count - 1)
    }
    /// The room the arrow keys are on, when it's playing.
    func louder(_ by: Double) { let id = chosen.map { ids[$0] }.flatMap { plays($0) ? $0 : nil } ?? current; volume(id, (volumes[id] ?? 0) + by) }
    func extra(by key: Extra) { if let c = chosen, ids.indices.contains(c) { press(key, ids[c]) } }
    func press() { if let c = chosen, ids.indices.contains(c) { move(to: ids[c]) } }
}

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
