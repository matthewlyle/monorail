import SwiftUI
import WidgetKit

struct Shown: TimelineEntry {
    var date = Date.now
    let shelf: Shelf
}

/// The app says when there's something new, so there's nothing to plan ahead.
struct Reader: TimelineProvider {
    func placeholder(in c: Context) -> Shown { Shown(shelf: Shelf()) }
    func getSnapshot(in c: Context, completion done: @escaping (Shown) -> Void) { done(Shown(shelf: .read())) }
    func getTimeline(in c: Context, completion done: @escaping (Timeline<Shown>) -> Void) { done(Timeline(entries: [Shown(shelf: .read())], policy: .never)) }
}

/// The last album on its own colours.
struct ColoursWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "colours", provider: Reader()) { e in ColoursView(shelf: e.shelf) }
            .configurationDisplayName("Last Played").description("The last album you played, on its own colours.")
            .supportedFamilies([.systemSmall, .systemMedium]).contentMarginsDisabled()
    }
}

/// Nothing but covers.
struct CoversWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "covers", provider: Reader()) { e in CoversView(shelf: e.shelf) }
            .configurationDisplayName("Covers").description("The last album you played, or the last three.")
            .supportedFamilies([.systemSmall, .systemMedium]).contentMarginsDisabled()
    }
}

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lock", provider: Reader()) { e in LockView(shelf: e.shelf) }
            .configurationDisplayName("Last Played").description("The last album you played.")
            .supportedFamilies([.accessoryRectangular])
    }
}

/// iOS opens the app for any tap on a Lock Screen widget, so playing from there is a control.
struct PlayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "play", provider: Playing()) { on in
            ControlWidgetToggle(isOn: on, action: ShelfSwitch()) { Text("tinytunes") } valueLabel: { on in Label(on ? "Pause" : "Play", systemImage: on ? "pause.fill" : "play.fill") }
                .tint(.pink)
        }
        .displayName("Play or Pause").description("Plays the last album from where you left it.")
    }

    struct Playing: ControlValueProvider {
        let previewValue = false
        func currentValue() async throws -> Bool { Shelf.read().playing }
    }
}

private struct ColoursView: View {
    let shelf: Shelf
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let a = shelf.items.first {
                if family == .systemSmall {
                    Opens(item: a) {
                        VStack(alignment: .leading, spacing: 0) {
                            Cover(item: a, corner: 7).frame(width: 84, height: 84)
                            Spacer(minLength: 8)
                            Words(item: a, sizes: (16, 14))
                        }
                        .padding(14)
                    }
                    .overlay(alignment: .topTrailing) { Press(item: a, playing: shelf.playing).padding(14) }
                } else {
                    Opens(item: a) {
                        HStack(spacing: 14) {
                            Cover(item: a, corner: 9).aspectRatio(1, contentMode: .fit)
                            Words(item: a, sizes: (20, 15), song: true, paused: !shelf.playing, wraps: true).frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 48)
                        }
                        .padding(16)
                    }
                    .overlay(alignment: .trailing) { Press(item: a, playing: shelf.playing).padding(16) }
                }
            } else { Empty() }
        }
        .containerBackground(for: .widget) { if let i = shelf.items.first.flatMap({ Shelf.picture($0.wash) }) { Image(uiImage: i).resizable() } else { Color(white: 0.11) } }
    }
}

private struct CoversView: View {
    let shelf: Shelf
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let a = shelf.items.first {
                if family == .systemSmall {
                    Opens(item: a) { Cover(item: a, corner: 0) }.overlay(alignment: .bottomTrailing) { Press(item: a, playing: shelf.playing, over: true).padding(12) }
                } else {
                    HStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { i in
                            if shelf.items.indices.contains(i) {
                                let a = shelf.items[i]
                                Opens(item: a) {
                                    VStack(alignment: .leading, spacing: 6) { Cover(item: a, corner: 7).aspectRatio(1, contentMode: .fit); Words(item: a, sizes: (13, 12), plain: true) }
                                }
                            } else { Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            } else { Empty() }
        }
        .containerBackground(Color(white: 0.11), for: .widget)
    }
}

private struct LockView: View {
    let shelf: Shelf

    var body: some View {
        Group {
            if let a = shelf.items.first {
                HStack(spacing: 9) {
                    Cover(item: a, corner: 6).aspectRatio(1, contentMode: .fit).frame(maxHeight: 50)
                    Words(item: a, sizes: (14, 13), plain: true, wraps: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else { Text("Play something and it shows up here.").font(.system(size: 14, design: .rounded)) }
        }
        .containerBackground(.clear, for: .widget)
        .widgetURL(shelf.items.first.map { Shelf.link($0.id) })
    }
}

private struct Empty: View {
    var body: some View {
        Text("Play something and it shows up here.").font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).padding(16)
    }
}

/// Everything on a widget except its play button.
private struct Opens<Content: View>: View {
    let item: Shelf.Item
    @ViewBuilder let content: Content
    var body: some View {
        Button(intent: ShelfOpen(item.id)) { content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(item.title + ", " + item.artist)
    }
}

private struct Cover: View {
    let item: Shelf.Item, corner: CGFloat
    var body: some View {
        Group {
            if let i = item.cover.flatMap(Shelf.picture) { Image(uiImage: i).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill() } else { Color.white.opacity(0.12) }
        }
        .clipShape(.rect(cornerRadius: corner)).accessibilityHidden(true)
    }
}

private struct Words: View {
    let item: Shelf.Item, sizes: (CGFloat, CGFloat)
    var song = false, paused = false, plain = false, wraps = false
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let own = !plain && mode == .fullColor, dim = own ? Color(item.dim) : .white.opacity(0.65)
        VStack(alignment: .leading, spacing: 1) {
            Text(item.title).font(.system(size: sizes.0, weight: .semibold, design: .rounded)).foregroundStyle(own ? Color(item.ink) : .white).lineLimit(wraps ? 2 : 1)
            Text(item.artist).font(.system(size: sizes.1, design: .rounded)).foregroundStyle(dim)
            if song, let s = item.song {
                HStack(spacing: 5) {
                    if paused { Image(systemName: "pause.fill").font(.system(size: 11)).accessibilityLabel("Paused in") }
                    Text(s).font(.system(size: sizes.1, design: .rounded))
                }
                .foregroundStyle(dim)
            }
        }
        .lineLimit(1).multilineTextAlignment(.leading).accessibilityElement(children: .combine)
    }
}

private struct Press: View {
    let item: Shelf.Item, playing: Bool
    /// It's on a cover, so it lets that through.
    var over = false
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let clear = over || mode != .fullColor, side: CGFloat = over ? 44 : 40
        Button(intent: ShelfPress(item.id)) {
            Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: over ? 19 : 17)).contentTransition(.symbolEffect(.replace)).foregroundStyle(clear ? .white : .black)
                .frame(width: side, height: side)
                .background { Circle().fill(!clear ? Color.white : over ? .black.opacity(0.5) : .white.opacity(0.2)).overlay { if clear { Circle().strokeBorder(.white.opacity(0.18)) } } }
        }
        .buttonStyle(.plain).accessibilityLabel(playing ? "Pause" : "Play")
    }
}

private extension Shelf {
    static func picture(_ name: String) -> UIImage? { folder.flatMap { UIImage(contentsOfFile: $0.appending(path: name).path) } }
}
