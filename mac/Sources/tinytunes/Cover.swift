import SwiftUI

/// A cover. Until it loads, its own main colour holds the space.
struct Cover: View {
    let album: Album
    var large = false
    @Environment(Model.self) private var model
    @State private var image: CGImage?
    @State private var sharp: CGImage?

    var body: some View {
        let small = image ?? model.art.ready(album, ArtStore.small)
        Rectangle().fill(model.colours(album).key)
            .overlay {
                if album.thumb == nil {
                    Text(album.title).font(.system(size: 14, design: .rounded)).foregroundStyle(Color(white: 0.67)).multilineTextAlignment(.center).padding(12)
                }
                if let small { Image(decorative: small, scale: 2).resizable().scaledToFill().transition(.opacity) }
                if let sharp { Image(decorative: sharp, scale: 2).resizable().scaledToFill() }
            }
            .clipped()
            .task(id: album.id) {
                if model.art.ready(album, ArtStore.small) == nil {
                    let i = await model.art.load(album, ArtStore.small)
                    if !Task.isCancelled { withAnimation(.easeOut(duration: 0.18)) { image = i } }
                }
                if large {
                    // The sharp copy arrives after the cover has finished growing, so decoding never shares its frames.
                    let i = await model.art.load(album, ArtStore.large)
                    if !Task.isCancelled { sharp = i }
                }
            }
    }
}
