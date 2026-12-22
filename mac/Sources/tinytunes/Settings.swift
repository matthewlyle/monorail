import AppKit
import SwiftUI

/// Which library plays, and signing out.
final class SettingsWindow: NSWindow {
    private(set) static var open: SettingsWindow?

    static func show(_ model: Model, quiet: Bool) {
        guard model.stage == .ready else { return }
        if let open { return open.makeKeyAndOrderFront(nil) }
        model.list()
        let w = SettingsWindow(contentViewController: NSHostingController(rootView: SettingsPage().environment(model)))
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.title = "Settings"
        w.titlebarAppearsTransparent = true
        w.backgroundColor = .black
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.layoutIfNeeded()
        // Over the middle of the main window.
        if let m = model.view?.window?.frame { w.setFrameOrigin(NSPoint(x: m.midX - w.frame.width / 2, y: m.midY - w.frame.height / 2)) }
        open = w
        if quiet { w.orderBack(nil) } else { w.makeKeyAndOrderFront(nil) }
    }

    override func cancelOperation(_ sender: Any?) { close() }
    override func close() {
        super.close()
        Self.open = nil
    }
}

private struct SettingsPage: View {
    @Environment(Model.self) private var model
    @State private var asking = false
    @State private var tall: CGFloat = 200

    var body: some View {
        let l = model.listing
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if l.servers.isEmpty {
                    HStack(spacing: 10) {
                        if !model.listed { ProgressView().controlSize(.small) }
                        Text(model.listed ? "Can't reach Plex." : "Finding your libraries").font(quietFont).foregroundStyle(muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 96)
                }
                ForEach(l.servers) { s in ServerGroup(server: s) }
                Text(model.refusal ?? "Changing library stops the music and empties the queue.").font(quietFont).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 10)
                GroupName("Plex").padding(.top, 14)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(asking ? "Sign out of Plex?" : "Signed in").font(.system(size: 15, weight: .semibold, design: .rounded))
                        if asking || !l.who.isEmpty {
                            Text(asking ? "The music stops. Nothing on your server changes." : l.who).font(quietFont).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if asking { Button("Cancel") { asking = false }.buttonStyle(PillLook(on: false)) }
                    Button("Sign out") {
                        guard asking else { return asking = true }
                        SettingsWindow.open?.close()
                        model.signOut()
                    }
                    .buttonStyle(PillLook(on: asking))
                }
                .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 54).background(Color(white: 0.11), in: .rect(cornerRadius: 12))
            }
            .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 22)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 440, height: min(tall, 620))
        .foregroundStyle(.white).background(.black).preferredColorScheme(.dark)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: asking)
    }
}

private let muted = Color(white: 0.67), quietFont = Font.system(size: 14, design: .rounded)

private struct GroupName: View {
    let name: String, note: String?
    init(_ name: String, note: String? = nil) { (self.name, self.note) = (name, note) }
    var body: some View {
        HStack {
            Text(name).fontWeight(.semibold).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer()
            if let note { Text(note) }
        }
        .font(quietFont).foregroundStyle(muted).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 7)
    }
}

private struct ServerGroup: View {
    @Environment(Model.self) private var model
    let server: Listing.Server

    var body: some View {
        GroupName(server.name, note: !server.reached ? "Can't be reached" : server.owned ? nil : "Shared with you")
        VStack(spacing: 0) {
            ForEach(Array(server.libraries.enumerated()), id: \.element.section) { i, l in
                if i > 0 { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5) }
                row(l)
            }
            if server.libraries.isEmpty {
                Text("It has to be on for its libraries to show.").font(quietFont).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).padding(.horizontal, 14)
            }
        }
        .background(Color(white: 0.11)).clipShape(.rect(cornerRadius: 12))
    }

    private func row(_ l: Listing.Library) -> some View {
        let mark = Shelfmark(server: server.id, section: l.section), coming = model.heading == mark, on = model.heading == nil && model.shelfmark == mark
        let count = l.albums == 1 ? "1 album" : "\(l.albums.formatted()) albums"
        return Button { model.change(to: mark) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(l.title).font(.system(size: 15, weight: .semibold, design: .rounded)).lineLimit(1)
                    Text(coming ? "Getting \(count)" : count).font(quietFont).foregroundStyle(muted).monospacedDigit()
                }
                Spacer(minLength: 0)
                ZStack {
                    if coming { ProgressView().controlSize(.small) }
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).scaleEffect(on ? 1 : 0.5).opacity(on ? 1 : 0)
                        .animation(model.calm ? nil : .spring(duration: 0.3, bounce: 0.3), value: on)
                }
                .frame(width: 20)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 54).contentShape(.rect)
        }
        .buttonStyle(RowLook()).disabled(!server.reached).opacity(server.reached ? 1 : 0.45)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct RowLook: ButtonStyle {
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(.white.opacity(enabled && configuration.isPressed ? 0.12 : enabled && over ? 0.07 : 0))
            .animation(.easeOut(duration: 0.12), value: over).onHover { over = $0 }
    }
}

private struct PillLook: PrimitiveButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.trigger() } label: {
            configuration.label.font(.system(size: 14, weight: .semibold, design: .rounded)).fixedSize().foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 13).frame(height: 30).background(.white.opacity(on ? 1 : 0.12), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Dip(on ? .black : .white))
    }
}
