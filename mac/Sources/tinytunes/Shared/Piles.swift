import CoreGraphics
import Foundation
import Observation

@Observable final class Piles {
    struct Card: Identifiable { let id: String, image: CGImage, lean: Int }
    nonisolated struct Known: Decodable, Sendable {
        let id: String, thumb: String
        /// Where Home will show it, one from each of its first two rows in turn.
        let place: Int?
    }

    /// The last one is on top.
    private(set) var cards: [Shelfmark: [Card]] = [:]
    private(set) var growing: Shelfmark?
    private(set) var arrived = 0.0
    /// Their covers are on their way somewhere, so the rows leave them out.
    var flying: Set<Shelfmark> = []
    @ObservationIgnored private let engine: Engine

    init(engine: Engine) { self.engine = engine }

    static let resting = 3
    static func angle(_ lean: Int) -> Double { [-5, 4, -8, 7, -2, 9, -6, 3, -9, 5, -3, 8][lean % 12] }

    func clear() {
        cards = [:]
        growing = nil
        flying = []
    }

    private func known(_ m: Shelfmark, ask: Bool) async -> [Known] {
        (try? await engine.call("pile", ["server": m.server, "section": m.section, "ask": ask])) ?? []
    }

    private func card(_ k: Known, _ m: Shelfmark, _ lean: Int) async -> Card? {
        guard let p: String = try? await engine.call("pile_cover", ["server": m.server, "section": m.section, "thumb": k.thumb]), let i = await ArtStore.decode(p) else { return nil }
        return Card(id: k.id, image: i, lean: lean)
    }

    /// Fetches the covers for the wall the first library arrives on, and shows each as it comes.
    func fill(_ wall: Wall, _ m: Shelfmark, _ l: [Known]) async {
        let all = wall.albums.compactMap { id in l.first { $0.id == id } }
        await withTaskGroup(of: Void.self) { g in
            for (i, k) in all.enumerated() {
                if i >= 8 { await g.next() }
                if Task.isCancelled { break }
                g.addTask { if let c = await self.card(k, m, 0) { await wall.show(k.id, c.image) } }
            }
        }
    }
    func first(_ m: Shelfmark) async -> [Known] {
        let l = await known(m, ask: true)
        return l.isEmpty ? await known(m, ask: false) : l
    }
    /// Follows how much of the library has arrived, until the task is cancelled.
    func count(_ m: Shelfmark) async {
        growing = m
        arrived = 0
        defer { if growing == m { growing = nil } }
        await watch()
    }
    private func watch() async {
        while !Task.isCancelled {
            let p: Double = (try? engine.now("progress")) ?? 0
            if p > arrived { arrived = min(1, arrived + max(0.002, (p - arrived) * 0.12)) }
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    func show(_ all: [Shelfmark], ask: Bool) async {
        await withTaskGroup(of: Void.self) { g in
            for m in all where m != growing { g.addTask { await self.rest(m, ask: ask) } }
        }
    }

    private func rest(_ m: Shelfmark, ask: Bool) async {
        var new: [Card] = []
        // Some albums' covers can't be fetched, so there are a few to spare.
        for k in await known(m, ask: ask).prefix(8) where new.count < Self.resting {
            if let c = await card(k, m, new.count) { new.insert(c, at: 0) }
        }
        if m != growing, !Task.isCancelled, !new.isEmpty, new.map(\.id) != cards[m]?.map(\.id) { cards[m] = new }
    }

    /// Drops covers on the pile as the library arrives, until the task is cancelled. What's on top at the end is what Home shows first.
    func grow(_ m: Shelfmark, albums: Int) async {
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        growing = m
        arrived = 0
        defer { if growing == m, !flying.contains(m) { settle(m) } }
        let watch = Task { await watch() }
        defer { watch.cancel() }
        let all = await first(m)
        let drop = Array(all.prefix(albums > 3000 ? 24 : 12).reversed())
        try? await Task.sleep(for: .milliseconds(200))
        for (i, k) in drop.enumerated() {
            let c = await card(k, m, drop.count - 1 - i)
            // A small library arrives in one piece, so covers don't wait long for the count.
            let since = ContinuousClock.now
            while !Task.isCancelled, arrived < 0.92 * Double(i) / Double(drop.count), since.duration(to: .now) < .milliseconds(i < 8 ? 450 : 1500) { try? await Task.sleep(for: .milliseconds(40)) }
            guard !Task.isCancelled else { return }
            guard let c else { continue }
            var l = cards[m] ?? []
            l.removeAll { $0.id == c.id }
            cards[m] = l + [c]
            try? await Task.sleep(for: .milliseconds(130))
        }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
    }

    private func settle(_ m: Shelfmark) {
        growing = nil
        cards[m] = cards[m].map { Array($0.suffix(Self.resting)) }
        // It may have stopped before Home's first covers were on top.
        Task { await rest(m, ask: false) }
    }
}
