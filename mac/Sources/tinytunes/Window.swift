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
                if model.lists.library.albums.isEmpty || model.trouble != nil && !model.isOpen { Note(size: s) }
                Bar()
                SpeakerList()
            case .signedOut, .waiting: SignIn().frame(width: s.width, height: s.height).background(.black)
            }
        }
        .frame(width: s.width, height: s.height, alignment: .topLeading)
        // The arrow keys have their own white ring.
        .focusEffectDisabled()
        .ignoresSafeArea().foregroundStyle(.white).preferredColorScheme(.dark)
    }
}

private struct Note: View {
    @Environment(Model.self) private var model
    let size: CGSize
    var body: some View {
        Text(model.trouble ?? "Getting your records").font(.system(size: 16, design: .rounded)).foregroundStyle(Color(white: 0.67))
            .frame(width: size.width, height: model.lists.library.albums.isEmpty ? size.height : 56)
    }
}

private struct SignIn: View {
    @Environment(Model.self) private var model
    var body: some View {
        VStack(spacing: 24) {
            Text("tinytunes").font(.system(size: 44, weight: .bold, design: .rounded)).tracking(-0.6)
            Button(model.stage == .waiting ? "Open Plex again" : "Sign in with Plex") { model.signIn() }
                .buttonStyle(SignInLook())
            Text(model.trouble ?? (model.stage == .waiting ? "Finish signing in in your browser." : " ")).font(.system(size: 16, design: .rounded)).foregroundStyle(Color(white: 0.67))
        }
    }
}

private struct SignInLook: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.trigger() } label: {
            configuration.label.font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(.black).padding(.horizontal, 20).frame(height: 40).background(.white, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Dip(.black))
    }
}

struct Still: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Controls light up a little under the pointer, and dip when pressed.
struct Dip<S: Shape>: ButtonStyle {
    var shape: S
    /// The colour of the words or icon. The light is a little of it.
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
        /// Lights everything, for pictures in checks.
        private static var shown: Bool { ProcessInfo.processInfo.environment["TINYTUNES_LIT"] != nil }
    }
}
extension Dip where S == Capsule { init(_ ink: Color = .white, lights: Bool = true) { self.init(shape: Capsule(), ink: ink, lights: lights) } }
extension Dip where S == Circle { init(round ink: Color) { self.init(shape: Circle(), ink: ink) } }
