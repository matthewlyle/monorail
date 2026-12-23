import SwiftUI
import WidgetKit

/// Keeps the widgets up to date: what's playing, or what was, and the albums before it.
final class Widgets {
    private var sending: Task<Void, Never>?, sent: Shelf?, library: String?

    func changed() {
        sending?.cancel()
        sending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { await self?.send() }
        }
    }

    private func send() async {
        guard let folder = Shelf.folder else { return }
        let files = FileManager.default, mine = model.shelfmark.map { "\($0.server)-\($0.section)" } ?? ""
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        var s = Shelf(), kept: Set<String> = ["shelf.json"]
        if model.stage != .signedOut {
            var l: [(Album, String?)] = model.player.song.map { [($0.album, $0.track.title)] } ?? []
            if let h: HomeList = try? model.engine.now("home", l.first.map { ["playing": $0.0.id] } ?? [:]) {
                l += model.here(model.lists.home(h).again).compactMap { e in e.covers.first.map { ($0, e.paused) } }
            }
            for (a, song) in l.prefix(3) {
                let c = model.colours(a), name = Self.name(mine + a.id), cover = name + ".jpg", wash = name + c.tone + ".png"
                if !files.fileExists(atPath: folder.appending(path: cover).path), let i = await model.art.load(a, ArtStore.large) { try? Self.small(i)?.write(to: folder.appending(path: cover), options: .atomic) }
                if !files.fileExists(atPath: folder.appending(path: wash).path) { try? UIImage(cgImage: WashPicture.of(a, c)).pngData()?.write(to: folder.appending(path: wash), options: .atomic) }
                guard !Task.isCancelled else { return }
                let has = files.fileExists(atPath: folder.appending(path: cover).path)
                kept.formUnion([cover, wash])
                let parts = { (x: Color) in let (r, g, b) = Device.parts(x); return [r, g, b] }
                s.items.append(.init(id: a.id, title: a.title, artist: a.artist, song: song, ink: parts(c.ink), dim: parts(c.dim), cover: has ? cover : nil, wash: wash))
            }
            s.playing = model.player.song != nil && model.player.playing
        }
        guard s != sent else { return }
        write(s)
        for f in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(f) { try? files.removeItem(at: folder.appending(path: f)) }
    }

    private func write(_ s: Shelf) {
        guard let f = Shelf.folder, let d = try? JSONEncoder().encode(s) else { return }
        do { try d.write(to: f.appending(path: "shelf.json"), options: .atomic) } catch { return log.error("widgets: \(error.localizedDescription)") }
        sent = s
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }

    /// The app is closing, and the music with it.
    func stop() {
        guard var s = sent, s.playing, model.player.room == nil else { return }
        s.playing = false
        write(s)
    }

    func press(_ id: String) async {
        for _ in 0..<80 where model.player.song == nil && model.finding { try? await Task.sleep(for: .milliseconds(100)) }
        if model.player.room != nil { await model.player.catchUp() }
        if model.player.song?.album.id == id { model.toggle() } else if let a = model.lists.byID[id] { try? Siri.play(.album(SaidAlbum(a))) }
        if model.player.room != nil { await model.player.done() }
        sending?.cancel()
        await send()
    }

    func play(_ on: Bool) async {
        if on != (model.player.song != nil && model.player.playing), let a = Shelf.read().items.first { await press(a.id) } else { sent = nil; await send() }
    }

    /// Letters and numbers only, and another library's album never has the same one.
    private static func name(_ s: String) -> String { String(s.utf8.reduce(UInt64(5381)) { ($0 << 5) &+ $0 &+ UInt64($1) }, radix: 36) }

    /// As large as it's ever shown.
    private static func small(_ i: CGImage) -> Data? {
        let side = 510.0, f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        let w = Double(i.width), h = Double(i.height), k = side / min(w, h)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).jpegData(withCompressionQuality: 0.85) { _ in
            UIImage(cgImage: i).draw(in: CGRect(x: (side - w * k) / 2, y: (side - h * k) / 2, width: w * k, height: h * k))
        }
    }
}
