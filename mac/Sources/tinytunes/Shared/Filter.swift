import Observation
import SwiftUI

/// What one page is narrowed down to. Within genres or decades, any match counts. Between them, all must match.
@Observable final class Filter {
    private(set) var genres: Set<String> = []
    private(set) var decades: Set<Int> = []
    private(set) var unplayed = false
    private(set) var lossless = false
    private(set) var downloaded = false
    /// Every choice this page's records offer, most records first, and how many each would leave.
    private(set) var genreList: [Choice] = []
    private(set) var decadeList: [Choice] = []
    private(set) var unplayedCount = 0
    private(set) var losslessCount = 0
    private(set) var downloadedCount = 0
    private(set) var left = 0

    struct Choice: Identifiable { let id: String, decade: Int, total: Int; var count: Int }

    @ObservationIgnored var all: [Album] = []
    @ObservationIgnored var isPlayed: (Album) -> Bool = { $0.played != nil }
    /// Only for an app that has downloads.
    @ObservationIgnored var isDownloaded: ((Album) -> Bool)?
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private static var made = 0
    @ObservationIgnored let id: Int

    /// A page you can see at a glance doesn't need filters.
    @ObservationIgnored private let least: Int

    init(least: Int = 12) {
        self.least = least
        Self.made += 1
        id = Self.made
    }

    var isOn: Bool { !genres.isEmpty || !decades.isEmpty || unplayed || lossless || downloaded }
    var isWorthIt: Bool { isOn || total >= least }
    private(set) var total = 0

    private enum Part { case genre, decade, unplayed, lossless, downloaded }
    private func fits(_ a: Album, but p: Part? = nil) -> Bool {
        (p == .genre || genres.isEmpty || a.genres.contains(where: genres.contains))
            && (p == .decade || decades.isEmpty || decades.contains(Self.decade(a)))
            && (p == .unplayed || !unplayed || !isPlayed(a))
            && (p == .lossless || !lossless || a.lossless)
            && (p == .downloaded || !downloaded || isDownloaded?(a) ?? true)
    }
    func passes(_ a: Album) -> Bool { fits(a) }

    static func decade(_ a: Album) -> Int { (a.year ?? 0) / 10 * 10 }
    static func name(_ d: Int) -> String { d >= 2000 ? "\(d)s" : "\(d % 100)s" }

    func count() {
        var g: [String: (Int, Int)] = [:], d: [Int: (Int, Int)] = [:], u = 0, l = 0, k = 0, n = 0
        for a in all {
            let byGenre = fits(a, but: .genre), year = Self.decade(a)
            for x in a.genres { let o = g[x] ?? (0, 0); g[x] = (o.0 + 1, o.1 + (byGenre ? 1 : 0)) }
            if year > 0 { let o = d[year] ?? (0, 0); d[year] = (o.0 + 1, o.1 + (fits(a, but: .decade) ? 1 : 0)) }
            if !isPlayed(a), fits(a, but: .unplayed) { u += 1 }
            if a.lossless, fits(a, but: .lossless) { l += 1 }
            if isDownloaded?(a) == true, fits(a, but: .downloaded) { k += 1 }
            if fits(a) { n += 1 }
        }
        genreList = g.map { Choice(id: $0.key, decade: 0, total: $0.value.0, count: $0.value.1) }.sorted { ($1.total, $0.id) < ($0.total, $1.id) }
        decadeList = d.map { Choice(id: Self.name($0.key), decade: $0.key, total: $0.value.0, count: $0.value.1) }.sorted { $0.decade > $1.decade }
        (unplayedCount, losslessCount, downloadedCount, left, total) = (u, l, k, n, all.count)
    }

    private func change(_ f: () -> Void) {
        withAnimation(.snappy46) { f(); count() }
        changed()
    }
    func toggle(genre: String) { change { genres.formSymmetricDifference([genre]) } }
    func toggle(decade: Int) { change { decades.formSymmetricDifference([decade]) } }
    func toggleUnplayed() { change { unplayed.toggle() } }
    func toggleLossless() { change { lossless.toggle() } }
    func toggleDownloaded() { change { downloaded.toggle() } }
    func clear() { change { genres = []; decades = []; unplayed = false; lossless = false; downloaded = false } }

    /// What's chosen, in the menu's order, and how to take each one off.
    var chosen: [(name: String, off: () -> Void)] {
        genreList.filter { genres.contains($0.id) }.map { g in (g.id, { self.toggle(genre: g.id) }) }
            + decadeList.filter { decades.contains($0.decade) }.map { d in (d.id, { self.toggle(decade: d.decade) }) }
            + (unplayed ? [("Not played", { self.toggleUnplayed() })] : [])
            + (lossless ? [("Lossless", { self.toggleLossless() })] : [])
            + (downloaded ? [("Downloaded", { self.toggleDownloaded() })] : [])
    }
}
