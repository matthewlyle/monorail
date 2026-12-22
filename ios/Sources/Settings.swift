import SwiftUI

/// Which library plays, and signing out. A sheet as tall as what's in it.
final class SettingsSheet: UIHostingController<SettingsPage> {
    private var tall: CGFloat = 420

    init() {
        super.init(rootView: SettingsPage())
        rootView.grew = { [weak self] h in self?.fit(h) }
        rootView.close = { [weak self] in self?.dismiss(animated: true) }
        view.backgroundColor = UIColor(white: 0.08, alpha: 1)
        overrideUserInterfaceStyle = .dark
        guard let s = sheetPresentationController else { return }
        s.detents = [.custom(identifier: .init("fit")) { [weak self] c in min(self?.tall ?? 420, c.maximumDetentValue) }]
        s.prefersGrabberVisible = true
    }
    required init?(coder: NSCoder) { fatalError() }

    private func fit(_ h: CGFloat) {
        guard abs(h - tall) > 0.5 else { return }
        tall = h
        guard let s = sheetPresentationController else { return }
        if view.window == nil || model.calm { s.invalidateDetents() } else { s.animateChanges { s.invalidateDetents() } }
    }
}

struct SettingsPage: View {
    var grew: (CGFloat) -> Void = { _ in }, close: () -> Void = {}
    @State private var asking = false
    @State private var clearing = false
    /// What downloads take up, in every library.
    @State private var used = 0

    var body: some View {
        let l = model.listing
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: Type.points(22), weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).contentShape(.circle) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Close")
            }
            .padding(.leading, 34).padding(.trailing, 20).padding(.top, 22).padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if l.servers.isEmpty {
                        HStack(spacing: 10) {
                            if !model.listed { ProgressView() }
                            Text(model.listed ? "Can't reach Plex." : "Finding your libraries").font(small).foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 110)
                    }
                    ForEach(l.servers) { ServerGroup(server: $0) }
                    if !l.servers.isEmpty {
                        Text(model.refusal ?? "Changing library stops the music and empties the queue.").font(small).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 10)
                    }
                    GroupName(name: "Mobile data").padding(.top, 14)
                    VStack(spacing: 0) {
                        choice("Send smaller songs", "Your server makes them 320 kbps. On Wi-Fi you get the original files.", Bindable(model).savesData)
                        Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 14)
                        choice("Download on mobile data", "Otherwise downloads wait for Wi-Fi.", Bindable(model.downloads).roams)
                    }
                    .background(panel).clipShape(.rect(cornerRadius: 18))
                    if used > 0 { kept }
                    GroupName(name: "Plex").padding(.top, 14)
                    account(l.who)
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { grew($0 + 26 + max(44, Type.tall(27, 22))) }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(.white)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: asking)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: clearing)
        .animation(model.calm ? nil : .snappy(duration: 0.25), value: used > 0)
        .task(id: model.downloads.bytes) { used = await model.downloads.measure() }
    }

    private func choice(_ t: String, _ why: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(strong)
                Text(why).font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(Switch()).padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 64)
    }

    @ViewBuilder private var kept: some View {
        GroupName(name: "Downloads").padding(.top, 14)
        VStack(alignment: .leading, spacing: 14) {
            beside {
                VStack(alignment: .leading, spacing: 2) {
                    Text(clearing ? "Remove every download?" : Int64(used).formatted(.byteCount(style: .file))).font(strong).monospacedDigit()
                    Text(clearing ? "This covers all your libraries. Nothing on your server changes." : "Used on this iPhone").font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !clearing { pill("Remove all", on: false) { clearing = true }.fixedSize() }
            }
            if clearing {
                HStack(spacing: 10) {
                    pill("Cancel", on: false) { clearing = false }
                    pill("Remove all", on: true) { model.downloads.clear(); used = 0; clearing = false }
                }
            }
        }
        .padding(14).frame(minHeight: 64).background(panel, in: .rect(cornerRadius: 18))
    }

    private func account(_ who: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            beside {
                VStack(alignment: .leading, spacing: 2) {
                    Text(asking ? "Sign out of Plex?" : "Signed in").font(strong)
                    if asking || !who.isEmpty {
                        Text(asking ? used > 0 ? "The music stops and your downloads are removed. Nothing on your server changes." : "The music stops. Nothing on your server changes." : who).font(small).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !asking { pill("Sign out", on: false) { asking = true }.fixedSize() }
            }
            if asking {
                HStack(spacing: 10) {
                    pill("Cancel", on: false) { asking = false }
                    pill("Sign out", on: true) { model.signOut() }
                }
            }
        }
        .padding(14).frame(minHeight: 64).background(panel, in: .rect(cornerRadius: 18))
    }

    /// With large text, a button goes under its words.
    private var beside: AnyLayout { Type.isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 10)) }

    private func pill(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: Type.points(16), weight: .semibold, design: .rounded)).foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 44).background(.white.opacity(on ? 1 : 0.14), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(Press())
    }
}

private let muted = Color(white: 0.67), panel = Color(white: 0.15)
private var small: Font { .system(size: Type.points(15), design: .rounded) }
private var strong: Font { .system(size: Type.points(17), weight: .semibold, design: .rounded) }

private struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// White when it's on, like everything else that's chosen.
private struct Switch: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { Touch.step(); c.isOn.toggle() } label: {
            HStack(spacing: 14) {
                c.label.frame(maxWidth: .infinity, alignment: .leading)
                Capsule().fill(c.isOn ? .white : Color(white: 0.3)).frame(width: 52, height: 30)
                    .overlay(alignment: c.isOn ? .trailing : .leading) { Circle().fill(c.isOn ? .black : .white).frame(width: 24, height: 24).padding(3) }
                    .animation(model.calm ? nil : .spring(duration: 0.3, bounce: 0.15), value: c.isOn)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

private struct GroupName: View {
    let name: String
    var note: String?
    var body: some View {
        HStack {
            Text(name).fontWeight(.semibold).lineLimit(Type.isLarge ? 2 : 1).accessibilityAddTraits(.isHeader)
            Spacer()
            if let note { Text(note) }
        }
        .font(small).foregroundStyle(muted).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
    }
}

private struct ServerGroup: View {
    let server: Listing.Server

    var body: some View {
        GroupName(name: server.name, note: !server.reached ? "Can't be reached" : server.owned ? nil : "Shared with you")
        VStack(spacing: 0) {
            ForEach(Array(server.libraries.enumerated()), id: \.element.section) { i, l in
                if i > 0 { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 14) }
                row(l)
            }
            if server.libraries.isEmpty {
                Text("It has to be on for its libraries to show.").font(small).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading).padding(.horizontal, 14)
            }
        }
        .background(panel).clipShape(.rect(cornerRadius: 18))
    }

    private func row(_ l: Listing.Library) -> some View {
        let mark = Shelfmark(server: server.id, section: l.section), coming = model.heading == mark, on = model.heading == nil && model.shelfmark == mark
        let count = Lists.count(l.albums, "album")
        return Button { Touch.step(); model.change(to: mark) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.title).font(strong).lineLimit(Type.isLarge ? 2 : 1).multilineTextAlignment(.leading)
                    Text(coming ? "Getting \(count)" : count).font(small).foregroundStyle(muted).monospacedDigit()
                }
                Spacer(minLength: 0)
                ZStack {
                    if coming { ProgressView() }
                    Image(systemName: "checkmark").font(.system(size: 17, weight: .bold)).scaleEffect(on ? 1 : 0.5).opacity(on ? 1 : 0)
                        .animation(model.calm ? nil : .spring(duration: 0.3, bounce: 0.3), value: on)
                }
                .frame(width: 24)
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 64).contentShape(.rect)
        }
        .buttonStyle(Row()).disabled(!server.reached).opacity(server.reached ? 1 : 0.45)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Row: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(.white.opacity(configuration.isPressed ? 0.1 : 0)).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
