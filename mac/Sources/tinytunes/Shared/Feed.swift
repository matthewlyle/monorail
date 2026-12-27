import AVFoundation

/// A song the server makes smaller, played from the file the engine is still fetching it into.
/// Apple's player can't carry on with one after the connection breaks, so it never hears about that: it only waits.
nonisolated final class Feed: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    struct Fed: Decodable, Sendable { let bytes: Int, size: Int, seconds: Double, done: Bool, failed: Bool }
    private struct Start: Decodable { let id: Int, path: String }

    let asset: AVURLAsset
    /// The second of the song its own clock starts at.
    let from: Double
    private let engine: Engine, id: Int, file: FileHandle
    private let queue = DispatchQueue(label: "feed")
    private var asked: [AVAssetResourceLoadingRequest] = []
    private var looking = false

    init?(_ t: Track, at: Double, _ engine: Engine) {
        guard let s: Start = try? engine.now("feed", ["track": t.id, "at": at, "ms": t.ms]) else { return nil }
        guard let f = FileHandle(forReadingAtPath: s.path) else {
            let _: Done? = try? engine.now("feed_stop", ["id": s.id])
            return nil
        }
        (self.engine, id, file, from) = (engine, s.id, f, at.rounded(.down))
        // Any made-up scheme will do. With one it knows, the player would fetch it by itself.
        asset = AVURLAsset(url: URL(string: "monorail-feed://song/\(s.id).mp3")!)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    deinit {
        try? file.close()
        let _: Done? = try? engine.now("feed_stop", ["id": id])
    }

    var fed: Fed? { try? engine.now("fed", ["id": id]) }

    func resourceLoader(_ l: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool {
        asked.append(r)
        answer()
        return true
    }

    func resourceLoader(_ l: AVAssetResourceLoader, didCancel r: AVAssetResourceLoadingRequest) { asked.removeAll { $0 === r } }

    private func answer() {
        guard !asked.isEmpty else { return }
        guard let f = fed, !f.failed else {
            asked.forEach { $0.finishLoading(with: URLError(.cannotDecodeContentData)) }
            return asked = []
        }
        if f.size > 0 { asked.removeAll { give($0, f) } }
        guard !asked.isEmpty, !looking else { return }
        looking = true
        queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.looking = false
            self?.answer()
        }
    }

    /// Hands over what's here of what was asked for, and says whether that's all of it.
    private func give(_ r: AVAssetResourceLoadingRequest, _ f: Fed) -> Bool {
        if let i = r.contentInformationRequest {
            i.contentType = AVFileType.mp3.rawValue
            i.contentLength = Int64(f.size)
            i.isByteRangeAccessSupported = true
        }
        if let d = r.dataRequest {
            let end = min(f.size, d.requestsAllDataToEndOfResource ? f.size : Int(d.requestedOffset) + d.requestedLength)
            while Int(d.currentOffset) < min(end, f.bytes) {
                guard (try? file.seek(toOffset: UInt64(d.currentOffset))) != nil,
                      let b = try? file.read(upToCount: min(1 << 18, min(end, f.bytes) - Int(d.currentOffset))), !b.isEmpty else { return false }
                d.respond(with: b)
            }
            guard Int(d.currentOffset) >= end else { return false }
        }
        r.finishLoading()
        return true
    }
}
