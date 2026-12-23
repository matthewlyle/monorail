import CoreSpotlight
import SwiftUI

/// Tells iOS what's in the library, so searching from the Home Screen finds it.
final class Spotlight: NSObject, CSSearchableIndexDelegate {
    /// What iOS has been told, from each one's name to what was said about it. A dash at the end means its picture is still to come.
    private struct Told: Codable { var library = "", all: [String: String] = [:] }
    private nonisolated struct Item: Sendable { let id: String, title: String, line: String, words: [String], rank: Int, picture: Data? }
    private enum Picture { case cover(String), photo(String, else: String?), none }

    private var told = Told(), missed = 0, telling: Task<Void, Never>?
    private static let file = URL.applicationSupportDirectory.appending(path: "tinytunes/spotlight.json")

    func start() {
        if let d = try? Data(contentsOf: Self.file), let t = try? JSONDecoder().decode(Told.self, from: d) { told = t }
        CSSearchableIndex.default().indexDelegate = self
        changed()
    }

    /// Waits a moment, so it never competes with what's on screen.
    func changed(after wait: Double = 3) {
        let was = telling
        was?.cancel()
        telling = Task(priority: .utility) { [weak self] in
            await was?.value
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { await self?.tell() }
        }
    }

    private func tell() async {
        let library = model.stage == .signedOut ? "" : model.shelfmark.map { "\($0.server)-\($0.section)" } ?? ""
        if library != told.library {
            do { try await Self.forget(nil) } catch { return log.error("spotlight: \(error.localizedDescription)") }
            told = Told(library: library)
            save()
        }
        guard !library.isEmpty, !model.isEmptyLibrary else { return }
        let l = all(), gone = Set(told.all.keys).subtracting(l.map(\.0.id))
        if !gone.isEmpty {
            do { try await Self.forget(Array(gone)) } catch { return log.error("spotlight: \(error.localizedDescription)") }
            for g in gone { told.all[g] = nil }
        }
        var batch: [(Item, String)] = []
        missed = 0
        for (i, p) in l {
            let mark = "\(i.title)\n\(i.line)\n\(p)"
            guard told.all[i.id] != mark else { continue }
            let (data, whole) = await picture(p)
            guard !Task.isCancelled else { return }
            let now = whole ? mark : mark + "-"
            if told.all[i.id] == now { continue }
            batch.append((Item(id: i.id, title: i.title, line: i.line, words: i.words, rank: i.rank, picture: data), now))
            if batch.count == 50 { guard await send(batch) else { return }; batch = [] }
        }
        _ = await send(batch)
    }

    private func send(_ l: [(Item, String)]) async -> Bool {
        guard !l.isEmpty else { return true }
        do { try await Self.tell(l.map(\.0)) } catch { log.error("spotlight: \(error.localizedDescription)"); return false }
        for (i, mark) in l { told.all[i.id] = mark }
        save()
        return true
    }

    private func save() { try? JSONEncoder().encode(told).write(to: Self.file, options: .atomic) }

    private func all() -> [(Item, Picture)] {
        let l = model.lists.library, photos = Dictionary(l.artists.map { ($0.name, $0.photo) }) { a, _ in a }
        let by = Dictionary(grouping: l.albums, by: \.artist)
        func cover(_ ids: [String]) -> Picture { ids.first { model.lists.byID[$0]?.thumb != nil }.map(Picture.cover) ?? .none }
        return by.sorted { $0.key < $1.key }.map { name, albums in
            let newest = albums.sorted { ($0.year ?? 0, $0.id) > ($1.year ?? 0, $1.id) }.first { $0.thumb != nil }?.id
            let p = (photos[name] ?? nil).map { Picture.photo($0, else: newest) } ?? newest.map(Picture.cover) ?? .none
            return (Item(id: "artist/\(name)", title: name, line: "Artist, \(Lists.count(albums.count, "album"))", words: [], rank: 90, picture: nil), p)
        } + l.albums.map { (Item(id: "album/\($0.id)", title: $0.title, line: "Album, \($0.artist)", words: [$0.artist], rank: 60, picture: nil), cover([$0.id])) }
          + l.playlists.map { (Item(id: "playlist/\($0.id)", title: $0.title, line: "Playlist, \(Lists.count($0.count, "song"))", words: [], rank: 50, picture: nil), cover($0.covers)) }
          + l.collections.map { (Item(id: "collection/\($0.id)", title: $0.title, line: "Collection, \(Lists.count($0.albums.count, "album"))", words: [], rank: 40, picture: nil), cover($0.albums)) }
    }

    /// Photos of artists only come over Wi-Fi. Until then, their newest album stands in.
    /// A server that can't be reached isn't asked a thousand times.
    private func picture(_ p: Picture) async -> (Data?, whole: Bool) {
        func cover(_ id: String) async -> Data? {
            guard missed < 6 else { return nil }
            if let f: String = try? await model.engine.call("cover", ["album": id, "size": ArtStore.small]), let d = await Self.small(f) { return d }
            missed += 1
            return nil
        }
        switch p {
        case .none: return (nil, true)
        case .cover(let id):
            let d = await cover(id)
            return (d, d != nil)
        case .photo(let path, let id):
            if model.net == .wifi, missed < 3 {
                if let f: String = try? await model.engine.call("picture", ["path": path, "width": ArtStore.small, "height": ArtStore.small]), let d = await Self.small(f) { return (d, true) }
                missed += 1
            }
            return (id == nil ? nil : await cover(id!), false)
        }
    }

    // MARK: iOS

    @concurrent private nonisolated static func small(_ path: String) async -> Data? {
        let o = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary
        guard let s = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, o) else { return nil }
        let side = min(i.width, i.height)
        // Photos are wide, and square ones sit better beside covers.
        return i.cropping(to: CGRect(x: (i.width - side) / 2, y: (i.height - side) / 2, width: side, height: side)).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.8) }
    }

    @concurrent private nonisolated static func tell(_ l: [Item]) async throws {
        try await CSSearchableIndex.default().indexSearchableItems(l.map { i in
            let a = CSSearchableItemAttributeSet(contentType: .content)
            a.title = i.title
            a.displayName = i.title
            a.contentDescription = i.line
            a.keywords = i.words
            a.rankingHint = i.rank as NSNumber
            a.thumbnailData = i.picture
            let c = CSSearchableItem(uniqueIdentifier: i.id, domainIdentifier: "library", attributeSet: a)
            // iOS forgets them after a month otherwise.
            c.expirationDate = .distantFuture
            return c
        })
    }

    @concurrent private nonisolated static func forget(_ l: [String]?) async throws {
        if let l { try await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: l) } else { try await CSSearchableIndex.default().deleteAllSearchableItems() }
    }

    /// iOS lost some of it, and asks for it again.
    nonisolated func searchableIndex(_ x: CSSearchableIndex, reindexAllSearchableItemsWithAcknowledgementHandler done: @escaping () -> Void) {
        Task { @MainActor in told.all = [:]; changed(after: 0) }
        done()
    }
    nonisolated func searchableIndex(_ x: CSSearchableIndex, reindexSearchableItemsWithIdentifiers l: [String], acknowledgementHandler done: @escaping () -> Void) {
        Task { @MainActor in for i in l { told.all[i] = nil }; changed(after: 0) }
        done()
    }
}
