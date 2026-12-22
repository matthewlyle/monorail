import SwiftUI

/// Plain on purpose. The real tabs and Room come next, from the mockups.
struct Records: View {
    @Environment(Phone.self) private var phone

    var body: some View {
        NavigationStack {
            ScrollView {
                if let t = phone.trouble { Text(t).foregroundStyle(.secondary).padding() }
                if phone.albums.isEmpty, phone.reading { Text("Reading your library").foregroundStyle(.secondary).padding(.top, 120) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3), spacing: 20) {
                    ForEach(phone.albums) { a in
                        NavigationLink(value: a) {
                            VStack(alignment: .leading, spacing: 1) {
                                Art(album: a, size: 320).padding(.bottom, 6)
                                Text(a.title).font(.system(size: 14, weight: .semibold, design: .rounded))
                                Text(a.artist).font(.system(size: 13, design: .rounded)).foregroundStyle(.secondary)
                            }.lineLimit(1)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 20)
            }
            .background(.black).navigationTitle("Albums")
            .navigationDestination(for: Album.self) { Songs(album: $0) }
        }
        .safeAreaInset(edge: .bottom) { if phone.sound.song != nil { Controls() } }
    }
}

private struct Art: View {
    @Environment(Phone.self) private var phone
    let album: Album, size: Int
    @State private var image: UIImage?

    var body: some View {
        let ready = image ?? phone.ready(album, size)
        Color(white: 0.13).aspectRatio(1, contentMode: .fit)
            .overlay { if let ready { Image(uiImage: ready).resizable().scaledToFill().transition(.opacity) } }
            .clipShape(.rect(cornerRadius: 6))
            .task(id: album.id) {
                guard phone.ready(album, size) == nil else { return }
                let i = await phone.cover(album, size)
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.18)) { image = i } }
            }
    }
}

private struct Songs: View {
    @Environment(Phone.self) private var phone
    let album: Album

    var body: some View {
        let songs = phone.songs(album)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Art(album: album, size: 800).padding(.bottom, 16)
                Text(album.title).font(.system(size: 28, weight: .bold, design: .rounded))
                Text(album.artist).foregroundStyle(.secondary).padding(.bottom, 14)
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
                    let on = phone.sound.song?.track.id == t.id
                    Button { phone.sound.play(songs.map { .init(track: $0, album: album) }, from: i) } label: {
                        HStack(spacing: 12) {
                            Text("\(i + 1)").frame(width: 24, alignment: .trailing)
                            Text(t.title).lineLimit(1)
                            Spacer()
                            Text(time(Double(t.ms) / 1000)).font(.subheadline)
                        }
                        .monospacedDigit().fontWeight(on ? .semibold : .regular).foregroundStyle(on ? .primary : .secondary)
                        .frame(height: 46).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 20)
        }
        .background(.black).navigationBarTitleDisplayMode(.inline)
    }
}

private struct Controls: View {
    @Environment(Phone.self) private var phone
    /// Where your finger is on the bar.
    @State private var drag: Double?

    var body: some View {
        let s = phone.sound
        if let song = s.song {
            let long = max(1, Double(song.track.ms) / 1000)
            VStack(spacing: 6) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(song.track.title).fontWeight(.semibold)
                        Text(s.trouble ?? song.track.artist ?? song.album.artist).font(.subheadline).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer()
                    button("backward.fill", "Previous") { s.skip(-1) }
                    button(s.playing ? "pause.fill" : "play.fill", s.playing ? "Pause" : "Play") { s.toggle() }
                    button("forward.fill", "Next") { s.skip(1) }
                }
                Slider(value: Binding { drag ?? min(s.seconds, long) } set: { drag = $0 }, in: 0...long) { on in
                    if !on, let d = drag { s.seek(d); drag = nil }
                }.tint(.white).accessibilityLabel("Time")
                HStack { Text(time(drag ?? s.seconds)); Spacer(); Text(time(long)) }.font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(18).contentShape(.rect(cornerRadius: 28)).onTapGesture {}.glassEffect(in: .rect(cornerRadius: 28)).padding(.horizontal, 12)
        }
    }

    private func button(_ i: String, _ l: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: i).font(.title3).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(l)
    }
}

private func time(_ s: Double) -> String { Duration.seconds(Int(s)).formatted(.time(pattern: .minuteSecond)) }
