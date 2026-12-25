import SwiftUI

struct Contents: View {
    @Environment(Model.self) private var model

    var body: some View {
        let s = model.size
        ZStack(alignment: .topLeading) {
            switch model.stage {
            case .ready:
                Words(place: RoomPlace(s)).opacity(model.isOpen ? 1 : 0)
                    .animation(.easeOut(duration: (model.isOpen ? 0.16 : 0.08) * slow).delay(model.isOpen ? 0.08 * slow : 0), value: model.isOpen)
                if model.lists.library.albums.isEmpty || model.trouble != nil && !model.isOpen && !model.offline { Note(size: s) }
                Away()
                Bar()
                SpeakerList()
            case .signedOut, .waiting, .choosing: EmptyView()
            }
        }
        .frame(width: s.width, height: s.height, alignment: .topLeading)
        // The arrow keys have their own white ring.
        .focusEffectDisabled()
        .ignoresSafeArea().foregroundStyle(.white).preferredColorScheme(.dark)
    }
}

/// Says there's no connection, or that you chose not to have one.
private struct Away: View {
    @Environment(Model.self) private var model
    @State private var words = Say.offline
    var body: some View {
        let on = model.offline, now = model.staysOffline ? Say.offline : Say.noConnection
        Text(on ? now : words).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(model.isOpen ? model.barInk.opacity(0.69) : Color(white: 0.67))
            .frame(maxWidth: .infinity).frame(height: 18).padding(.top, 15).offset(y: on || model.calm ? 0 : -6).opacity(on ? 1 : 0)
            .animation(.easeOut(duration: 0.25 * slow), value: on).allowsHitTesting(false).accessibilityHidden(!on)
            .onChange(of: on, initial: true) { _, on in
                guard on else { return }
                words = now
                announce(now)
            }
    }
}

private struct Note: View {
    @Environment(Model.self) private var model
    let size: CGSize
    var body: some View {
        Text(model.trouble ?? Say.gettingYourAlbums).font(.system(size: 16, design: .rounded)).foregroundStyle(Color(white: 0.67))
            .frame(width: size.width, height: model.lists.library.albums.isEmpty ? size.height : 56)
    }
}

struct Still: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Controls light up a little under the pointer, and dip when pressed.
struct Dip<S: Shape>: ButtonStyle {
    var shape: S
    var ink: Color
    var lights = true

    func makeBody(configuration: Configuration) -> some View { Face(label: configuration.label, pressed: configuration.isPressed, shape: shape, ink: ink, lights: lights) }

    private struct Face<L: View>: View {
        let label: L, pressed: Bool, shape: S, ink: Color, lights: Bool
        @State private var over = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            label.overlay { shape.fill(ink).opacity(lights && enabled && (over || Self.shown) ? 0.12 : 0).allowsHitTesting(false).animation(.easeOut(duration: 0.12), value: over) }
                .onHover { over = $0 }
                .scaleEffect(pressed ? 0.95 : 1).animation(.snappy(duration: 0.2), value: pressed)
        }
        private static var shown: Bool { ProcessInfo.processInfo.environment["TINYTUNES_LIT"] != nil }
    }
}
extension Dip where S == Capsule { init(_ ink: Color = .white, lights: Bool = true) { self.init(shape: Capsule(), ink: ink, lights: lights) } }
extension Dip where S == Circle { init(round ink: Color) { self.init(shape: Circle(), ink: ink) } }
