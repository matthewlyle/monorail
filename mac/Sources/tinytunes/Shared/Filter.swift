import Observation
import SwiftUI

@Observable final class Filter {
    private(set) var genres: Set<String> = []
    private(set) var decades: Set<Int> = []
    private(set) var unplayed = false
    private(set) var lossless = false
    private(set) var downloaded = false
    /// Every choice this page's albums offer, most albums first, and how many each would leave.
    private(set) var genreList: [Choice] = []
    private(set) var decadeList: [Choice] = []
    private(set) var unplayedCount = 0
    private(set) var losslessCount = 0
    private(set) var downloadedCount = 0
    private(set) var left = 0

    struct Choice: Identifiable { let id: String, decade: Int, total: Int; var count: Int }

    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private static var made = 0
    @ObservationIgnored let id: Int

    @ObservationIgnored private let least: Int

    init(least: Int = 12) {
        self.least = least
        Self.made += 1
        id = Self.made
    }

    var isOn: Bool { !genres.isEmpty || !decades.isEmpty || unplayed || lossless || downloaded }
    var isWorthIt: Bool { isOn || total >= least }
    private(set) var total = 0

    static func decade(_ a: Album) -> Int { (a.year ?? 0) / 10 * 10 }
    static func name(_ d: Int) -> String { (1930..<2000).contains(d) ? "\(d % 100)s" : "\(d)s" }

    var asked: [String: Any] { ["genres": Array(genres), "decades": Array(decades), "unplayed": unplayed, "lossless": lossless, "downloaded": downloaded] }

    func take(left: Int, total: Int, genres: [Choice], decades: [Choice], unplayed: Int, lossless: Int, downloaded: Int) {
        withAnimation(self.total == 0 ? nil : .snappy46) {
            (self.left, self.total, genreList, decadeList) = (left, total, genres, decades)
            (unplayedCount, losslessCount, downloadedCount) = (unplayed, lossless, downloaded)
        }
    }

    private func change(_ f: () -> Void) {
        withAnimation(.snappy46, f)
        changed()
    }
    func toggle(genre: String) { change { genres.formSymmetricDifference([genre]) } }
    func toggle(decade: Int) { change { decades.formSymmetricDifference([decade]) } }
    func toggleUnplayed() { change { unplayed.toggle() } }
    func toggleLossless() { change { lossless.toggle() } }
    func toggleDownloaded() { change { downloaded.toggle() } }
    func clear() { change { genres = []; decades = []; unplayed = false; lossless = false; downloaded = false } }

    var chosen: [(name: String, off: () -> Void)] {
        genreList.filter { genres.contains($0.id) }.map { g in (g.id, { self.toggle(genre: g.id) }) }
            + decadeList.filter { decades.contains($0.decade) }.map { d in (d.id, { self.toggle(decade: d.decade) }) }
            + (unplayed ? [(Say.notPlayed, { self.toggleUnplayed() })] : [])
            + (lossless ? [(Say.lossless, { self.toggleLossless() })] : [])
            + (downloaded ? [(Say.downloaded, { self.toggleDownloaded() })] : [])
    }
}
