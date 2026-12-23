import SwiftUI

/// Where the bar's shapes sit. The stage needs this too, because covers fly out of the bar.
struct BarPlace {
    static let pill: CGFloat = 290, tall: CGFloat = 58, gap: CGFloat = 10, low: CGFloat = 16
    let size: CGSize, count: Int, pill: Bool, small: Bool
    /// There are speakers, so there's a button for them at the end.
    var speakers = false

    /// One tab. All five are a little narrower in a small window.
    var tab: CGFloat { size.width < 800 && count > 4 ? 70 : 82 }
    var tabs: CGFloat { tab * CGFloat(count) + 10 }
    private var tabsWide: CGFloat { small ? Self.tall : tabs }
    /// A little narrower in the smallest window, to leave room for the speaker button.
    var pillWide: CGFloat { min(Self.pill, size.width - 32 - tabsWide - Self.gap - (speakers ? Self.gap + Self.tall : 0)) }
    var frame: CGRect {
        let w = tabsWide + (pill ? Self.gap + pillWide : 0) + (speakers ? Self.gap + Self.tall : 0)
        return CGRect(x: ((size.width - w) / 2).rounded(), y: size.height - Self.low - Self.tall, width: w, height: Self.tall)
    }
    var pillFrame: CGRect { CGRect(x: frame.minX + tabsWide + Self.gap, y: frame.minY, width: pillWide, height: Self.tall) }
    var speaker: CGRect { CGRect(x: frame.maxX - Self.tall, y: frame.minY, width: Self.tall, height: Self.tall) }
    var cover: CGRect { CGRect(x: pillFrame.minX + 10, y: pillFrame.minY + 8, width: 42, height: 42) }
}

/// Four tabs in glass, with the playing record beside them. In that record's Room it's one round button.
struct Bar: View {
    @Environment(Model.self) private var model

    var body: some View {
        let place = model.bar, p = model.player
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: BarPlace.gap) {
                Tabs(small: place.small)
                if place.pill, let s = p.song {
                    Playing(song: s).transition(.scale(scale: 0.5, anchor: .leading).combined(with: .opacity))
                }
                if place.speakers { SpeakerButton().transition(.scale(scale: 0.5).combined(with: .opacity)) }
            }
        }
        .frame(width: model.size.width, height: model.size.height - BarPlace.low, alignment: .bottom)
        .foregroundStyle(model.barInk)
        .environment(\.colorScheme, model.barInk == .white ? .dark : .light)
        .animation(model.calm ? .easeOut(duration: 0.15) : slow > 1 ? .spring(duration: 0.34 * slow, bounce: 0.14) : .spring(duration: 0.34, bounce: 0.14), value: [place.small, place.pill, place.speakers])
        .animation(model.calm ? nil : .snappy46, value: place.count)
    }
}

private struct Tabs: View {
    @Environment(Model.self) private var model
    let small: Bool

    var body: some View {
        let tab = model.bar.tab, at = CGFloat(model.tabs.firstIndex(of: model.tab) ?? 0)
        ZStack(alignment: .leading) {
            Capsule().fill(model.barInk.opacity(0.16)).frame(width: tab, height: 48)
                .offset(x: at * tab).opacity(small ? 0 : 1)
                .animation(model.calm ? nil : .snappy46, value: model.tab)
            HStack(spacing: 0) {
                ForEach(model.tabs, id: \.self) { t in
                    let on = t == model.tab
                    Button { model.go(to: t) } label: {
                        VStack(spacing: 2) {
                            Image(systemName: t.icon).font(.system(size: 18, weight: .medium)).frame(height: 24).offset(y: small ? 8 : 0)
                            Text(t.name).font(.system(size: 11, weight: .semibold, design: .rounded)).opacity(small ? 0 : 1)
                        }
                        .lineLimit(1).frame(width: tab, height: 48).contentShape(.rect)
                    }
                    .buttonStyle(Dip(shape: small ? AnyShape(Rectangle().inset(by: -5)) : AnyShape(Capsule()), ink: model.barInk, lights: !on || small)).opacity(small && !on ? 0 : 1).allowsHitTesting(!small || on)
                    .accessibilityLabel(small ? "Back to \(t.name)" : t.name).accessibilityAddTraits(on ? .isSelected : []).accessibilityHidden(small && !on)
                }
            }
        }
        .padding(5)
        // The round button is a window onto the tab you came from.
        .offset(x: small ? (BarPlace.tall - tab) / 2 - 5 - at * tab : 0)
        .frame(width: small ? BarPlace.tall : model.bar.tabs, height: BarPlace.tall, alignment: .leading)
        .clipShape(.capsule).contentShape(.capsule)
        .glassEffect(.regular.tint(model.barInk == .white ? Color(white: 0.1, opacity: 0.55) : Color(white: 1, opacity: 0.5)).interactive(), in: .capsule)
    }
}

/// The record that's playing. It leaves when that record fills the window.
private struct Playing: View {
    @Environment(Model.self) private var model
    let song: Queued

    var body: some View {
        let on = model.player.playing
        HStack(spacing: 11) {
            Button { model.openPlaying() } label: {
                HStack(spacing: 11) {
                    Cover(album: song.album).frame(width: 42, height: 42).clipShape(.rect(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(song.track.title).font(.system(size: 14, weight: .semibold, design: .rounded))
                        Text(song.track.artist ?? song.album.artist).font(.system(size: 13, design: .rounded)).opacity(0.75)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(Still()).accessibilityLabel("Playing: \(song.track.title), \(song.track.artist ?? song.album.artist)")
            Button { model.toggle() } label: {
                Image(systemName: on ? "pause.fill" : "play.fill").font(.system(size: 18)).contentTransition(.symbolEffect(.replace)).frame(width: 42, height: 42).contentShape(.circle)
            }
            .buttonStyle(Dip(round: model.barInk)).accessibilityLabel(on ? "Pause" : "Play")
        }
        .padding(.leading, 10).padding(.trailing, 8).frame(width: model.bar.pillWide, height: BarPlace.tall)
        .glassEffect(.regular.tint(model.barInk == .white ? Color(white: 0.1, opacity: 0.55) : Color(white: 1, opacity: 0.5)).interactive(), in: .capsule)
    }
}
