import AppKit
import SwiftUI

/// The songs you downloaded one at a time.
final class SongsPage: Page {
    private let back: () -> Void
    private var songs: [Track] = []

    init(model: Model, back: @escaping () -> Void) {
        self.back = back
        super.init(model: model)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func regather(moving: Bool) { settle() }
    override func kept(moving: Bool) { settle() }

    /// With the last song gone, there's nothing to stay for.
    func settle() {
        songs = model.picked
        if songs.isEmpty, superview != nil, model.view?.pages.current === self { return back() }
        head.rootView = AnyView(SongsList(heading: Heading(title: Collection.picked.title, count: songs.count, back: back), songs: songs).environment(model))
        arrange()
    }

    private static func columns(_ wide: CGFloat) -> Int { max(1, min(3, Int((wide * 0.9 + 24) / 274))) }

    override func arrange() {
        guard bounds.width > 0 else { return }
        let n = Self.columns(bounds.width), tall = 140 + CGFloat((songs.count + n - 1) / n) * ArtistPlace.song
        head.frame = CGRect(x: 0, y: 0, width: bounds.width, height: tall)
        paper.setFrameSize(NSSize(width: bounds.width, height: max(bounds.height, tall + 90)))
    }

    private struct SongsList: View {
        @Environment(Model.self) private var model
        let heading: Heading, songs: [Track]
        var body: some View {
            ZStack(alignment: .topLeading) {
                HeadingView(heading: heading)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: SongsPage.columns(model.size.width)), spacing: 0) {
                    ForEach(songs) { t in if let a = model.lists.byID[t.album] { SongRow(track: t, album: a) { model.play(t, among: model.picked) } } }
                }
                .padding(.horizontal, (model.size.width * 0.05).rounded() - 8).padding(.top, 140).focusEffectDisabled()
            }
            .animation(model.calm ? nil : .smooth42, value: songs.map(\.id))
        }
    }
}
