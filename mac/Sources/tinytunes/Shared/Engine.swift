import CEngine
import Foundation

nonisolated struct Album: Decodable, Identifiable, Hashable, Sendable {
    let id: String, title: String, artist: String
    let year: Int?, added: Int, played: Int?, thumb: String?, tracks: Int, letter: String
    let genres: [String], lossless: Bool
}

nonisolated struct Track: Decodable, Identifiable, Hashable, Sendable {
    let id: String, album: String, title: String, artist: String?
    let disc: Int, number: Int, ms: Int, part: String
    var kbps: Int?, bytes: Int?
}

nonisolated struct Playlist: Decodable, Hashable, Sendable { let id: String, title: String, count: Int, covers: [String], added: Int, played: Int? }
nonisolated struct Collection: Decodable, Hashable, Sendable { let id: String, title: String, albums: [String], added: Int }

nonisolated struct Person: Decodable, Equatable, Sendable { let name: String, photo: String? }

nonisolated struct Library: Decodable, Equatable, Sendable {
    var albums: [Album] = [], playlists: [Playlist] = [], collections: [Collection] = [], artists: [Person] = []
    /// When you liked each song you do. 0 is a date nobody knows.
    var liked: [String: Int] = [:]
}

nonisolated struct HomeList: Decodable, Sendable {
    struct Again: Decodable, Sendable { let album: String, track: Int?, title: String?, from: Double }
    struct New: Decodable, Sendable { let albums: [String], artist: String? }
    let again: [Again], new: [New]
}

nonisolated struct Server: Codable, Sendable {
    let id: String, name: String, url: String, token: String, section: String
    /// Other addresses that have worked.
    var others: [String]?

    var sendable: [String: any Sendable] { ["id": id, "name": name, "url": url, "token": token, "section": section, "others": others ?? []] }
}

/// Every music library the account can reach.
nonisolated struct Listing: Decodable, Equatable, Sendable {
    struct Library: Decodable, Equatable, Sendable { let section: String, title: String, albums: Int }
    /// `reached` is false for a server that's switched off. Its libraries are the ones it had last time.
    struct Server: Decodable, Equatable, Sendable, Identifiable { let id: String, name: String, owned: Bool, reached: Bool, libraries: [Library] }
    var who = "", servers: [Server] = []
    /// Other people's servers that didn't answer and never have. They may have music.
    var silent: [String] = []
}

/// One library on one server.
nonisolated struct Shelfmark: Hashable, Sendable { let server: String, section: String }

nonisolated struct EngineError: Error { let code: String }

/// The Rust engine. Its calls block, so each one runs on a background queue.
nonisolated final class Engine: @unchecked Sendable {
    private let raw: OpaquePointer
    private let queue = DispatchQueue(label: "engine", qos: .userInitiated, attributes: .concurrent)

    /// For the checks.
    nonisolated(unsafe) static weak var shared: Engine!

    init(folder: URL, clientID: String) {
        raw = tt_open(folder.path, clientID)
        Self.shared = self
    }

    /// For answers already in memory.
    func now<T: Decodable>(_ op: String, _ args: [String: Any] = [:]) throws -> T {
        try Self.call(raw, op, args)
    }

    func call<T: Decodable & Sendable>(_ op: String, _ args: [String: any Sendable] = [:]) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            queue.async { [self] in c.resume(with: Result { try Self.call(raw, op, args) }) }
        }
    }

    private struct Reply<T: Decodable>: Decodable { let ok: T?, error: String? }

    private static func call<T: Decodable>(_ raw: OpaquePointer, _ op: String, _ args: [String: Any]) throws -> T {
        let request = try JSONSerialization.data(withJSONObject: args.merging(["op": op]) { $1 })
        let reply = tt_call(raw, String(decoding: request, as: UTF8.self))!
        defer { tt_free(reply) }
        let r = try JSONDecoder().decode(Reply<T>.self, from: Data(bytesNoCopy: reply, count: strlen(reply), deallocator: .none))
        if let ok = r.ok { return ok }
        // An error comes first: nothing at all is also a good answer for calls that only say whether they worked.
        if let code = r.error { throw EngineError(code: code) }
        if let none = Optional<Bool>.none as? T { return none }
        throw EngineError(code: "empty")
    }
}

/// For calls that only say whether they worked.
nonisolated struct Done: Decodable, Sendable { init(from decoder: any Decoder) throws {} }
