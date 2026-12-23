import Observation
import SwiftUI

nonisolated struct Room: Decodable, Sendable, Identifiable, Equatable {
    let id: String, name: String, volume: Int?, lead: String?
    static func == (a: Room, b: Room) -> Bool { a.id == b.id && a.name == b.name }
}

/// The rooms music can play in, and the list of them.
@Observable final class Speakers {
    /// This device, among the rooms.
    static let here = "here"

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
    /// The network was asked and there are rooms.
    @ObservationIgnored var found: () -> Void = {}
    /// Where there are speakers, for a device whose engine can't ask the network itself.
    @ObservationIgnored var places: (() async -> [String])?
    /// Whether the list stays up to say what went wrong when every room is gone. It needs a place of its own for that, not only its button's.
    @ObservationIgnored var stays = false

    init(engine: Engine, player: Player) {
        self.engine = engine
        self.player = player
        volumes[Self.here] = Double(player.volume)
        player.lost = { [weak self] m in self?.show(true, saying: m) }
        player.parted = { [weak self] r in self?.along[r.id] = nil }
        player.heir = { [weak self] old, id in
            guard let self, let new = rooms.first(where: { $0.id == id }) else { return nil }
            along[id] = along.removeValue(forKey: old.id)?.subtracting([id])
            return new
        }
    }

    var ids: [String] { [Self.here] + rooms.map(\.id) }
    var current: String { player.room?.id ?? Self.here }
    func name(_ id: String) -> String { rooms.first { $0.id == id }?.name ?? "This \(Device.name)" }
    /// Whether music is playing there, or paused.
    func plays(_ id: String) -> Bool { id == current || along[current]?.contains(id) == true }
    var playing: [String] { ids.filter(plays) }
    enum Extra { case join, part }
    /// What the button at the end of a room's row does. This device can't keep in step with a speaker, so it has none.
    func extra(_ id: String) -> Extra? {
        guard id != Self.here, current != Self.here else { return nil }
        return !plays(id) ? .join : playing.count > 1 ? .part : nil
    }
    func icon(_ id: String) -> String { id == Self.here ? Device.icon : "hifispeaker.fill" }

    /// Looks for rooms. One that doesn't answer once keeps its place, because these messages can get lost.
    func find(again: Bool = true) {
        if !again, let asked, .now - asked < .seconds(20) { return }
        guard !looking else { return }
        looking = true
        asked = .now
        Task {
            let steady = joining == 0, first = current
            var how: [String: any Sendable] = [:]
            // Rooms it already knows are asked first, so the network only matters when there are none or they're quiet.
            if let places { how["at"] = rooms.isEmpty || missing > 0 ? await places() : [] }
            let l: [Room] = (try? await engine.call("rooms", how)) ?? []
            looking = false
            // Rooms can be joined and taken out in the Sonos app too.
            if steady, joining == 0, first == current, first != Self.here, !player.waiting, l.contains(where: { $0.id == first && $0.lead == nil }) {
                let now = Set(l.filter { $0.lead == first }.map(\.id))
                if now != along[first] ?? [] { along[first] = now }
            }
            missing = l.isEmpty ? missing + 1 : 0
            if l.isEmpty {
                if missing > 1, player.room == nil { rooms = [] } else if missing == 1 { find() }
                if rooms.isEmpty, !(stays && message != nil) { open = false }
                return
            }
            if l != rooms { rooms = l }
            for r in l { if let v = r.volume { heard(r.id, v) } }
            found()
        }
    }

    func show(_ on: Bool, saying m: String? = nil) {
        if on, rooms.isEmpty, !(stays && m != nil) { return }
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
        if id == Self.here { player.volume = Float(v); return }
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
