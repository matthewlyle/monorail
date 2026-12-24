import SwiftUI

nonisolated struct Edited: Decodable, Sendable {
    /// Nothing when it's gone or has no songs left.
    let playlist: Playlist?
    /// The songs that weren't in it before.
    let added: [String]
}

/// What just happened, in a pill that goes by itself.
struct Notice: Equatable {
    let text: String
    var covers: [Album] = []
    var button = ""
    var id = 0
    var act: () -> Void = {}
    static func == (a: Notice, b: Notice) -> Bool { a.id == b.id }

    static func trouble(_ code: String, making: Bool) -> Notice {
        let text = switch code {
        case "not-allowed": making ? Say.cantMakePlaylists : Say.cantChangePlaylist
        case "gone": Say.playlistGone
        case "changed": Say.playlistChanged
        case "unreachable": Say.cantReachServer
        default: Say.couldntSave
        }
        return Notice(text: text)
    }
}

/// Something that has to be answered before anything else.
enum Question: Identifiable {
    case name([Track]), rename(Playlist), delete(Playlist)
    var id: String { switch self { case .name: "name"; case .rename(let p): "rename" + p.id; case .delete(let p): "delete" + p.id } }
}

/// A row in the list of playlists to add to.
struct Target: Identifiable {
    let playlist: Playlist, covers: [Album]
    /// Every one of the songs is in it already.
    let has: Bool
    var id: String { playlist.id }
}

extension Music {
    /// How a playlist is now. The one a page was opened with can have an older name or number of songs.
    func now(_ r: Record) -> Record { r.kind == .playlist ? playlist(r).map(lists.record) ?? r : r }
    func playlist(_ r: Record) -> Playlist? { r.kind == .playlist ? lists.library.playlists.first { $0.id == r.id } : nil }
    /// What Room shows. A playlist keeps its own picture, whichever song is playing.
    func picture(_ r: Record, _ face: Album) -> [Album] {
        guard r.kind == .playlist else { return [face] }
        let l = r.isLiked ? [Liked.cover] : now(r).albums.compactMap { lists.byID[$0] }
        return l.isEmpty ? [face] : l.count < 4 ? [l[0]] : Array(l.prefix(4))
    }
    func isYours(_ r: Record) -> Bool { playlist(r)?.yours == true }

    func say(_ s: Notice) {
        var s = s
        sayings += 1
        s.id = sayings
        said = s
        let mine = s.id
        Task {
            try? await Task.sleep(for: .seconds(s.button.isEmpty ? 3 : Device.isRead ? 20 : 5))
            if said?.id == mine { said = nil }
        }
    }

    /// Your own playlists, the one last added to first.
    func targets(_ l: [Track]) -> [Target] {
        let has: [String] = (try? engine.now("in_playlists", ["tracks": l.map(\.id)])) ?? []
        return entries(.playlists, .played).compactMap { e in
            guard case .record(let r) = e.go, let p = playlist(r), p.yours else { return nil }
            return Target(playlist: p, covers: e.covers, has: has.contains(p.id))
        }
    }

    func tracks(_ g: Go) -> [Track] { records(g).flatMap(songs) }

    /// Everything the queue is going to play, starting with what's on. Similar songs you didn't ask for aren't in it.
    var queued: [Track] { ((player.song.map { [$0] } ?? []) + queue + (radio == nil ? [] : after)).map(\.track) }

    /// A few songs to start with, each by someone else.
    func picks(_ page: Int) -> [Track] { (try? engine.now("picks", ["page": page])) ?? [] }

    func make(_ title: String, _ l: [Track]) async -> Playlist? { await edit("make", nil, ["title": title, "tracks": l.map(\.id)])?.playlist }

    func add(_ l: [Track], to p: Playlist) {
        guard let first = l.first else { return }
        Task.immediate { [self] in
            guard let r = await edit("add", p.id, ["tracks": l.map(\.id)]) else { return }
            let cover = [lists.byID[first.album]].compactMap(\.self)
            guard !r.added.isEmpty else { return say(Notice(text: Say.alreadyIn(p.title), covers: cover)) }
            say(Notice(text: l.count == 1 ? Say.addedTo(p.title) : Say.songsAddedTo(Say.songs(r.added.count), p.title), covers: cover, button: Say.undo) { [weak self] in
                Task.immediate { _ = await self?.edit("take_back", p.id, ["tracks": r.added]) }
            })
        }
    }

    func remove(_ t: Track, at i: Int, from r: Record) {
        Task.immediate { [self] in
            guard await edit("remove", r.id, ["index": i, "track": t.id]) != nil else { return }
            say(Notice(text: Say.removedFrom(now(r).title), covers: [lists.byID[t.album]].compactMap(\.self), button: Say.undo) { [weak self] in
                Task.immediate { _ = await self?.edit("put_back", r.id, ["index": i, "track": t.id]) }
            })
        }
    }

    /// `to` is its place once it has been taken out.
    func move(_ t: Track, from i: Int, to: Int, in r: Record) { Task.immediate { _ = await edit("move", r.id, ["from": i, "to": to, "track": t.id]) } }

    func rename(_ p: Playlist, to title: String) {
        guard title != p.title else { return }
        Task.immediate { _ = await edit("rename", p.id, ["title": title]) }
    }

    func delete(_ p: Playlist) {
        let cover = p.covers.compactMap { lists.byID[$0] }
        Task.immediate { if await edit("delete", p.id, [:]) != nil { say(Notice(text: Say.deleted(p.title), covers: cover)) } }
    }

    /// The covers a playlist's picture is made of: four, or one when it has fewer.
    func face(_ l: [Track]) -> [Album] {
        var seen: Set<String> = []
        let all = l.map(\.album).filter { seen.insert($0).inserted }.prefix(4).compactMap { self.lists.byID[$0] }
        return all.count < 4 ? Array(all.prefix(1)) : Array(all)
    }
}
