import Network
import SwiftUI

/// Finds Sonos speakers with Bonjour, which an iPhone app is allowed to use. Each one says where it is.
enum Nearby {
    static func look() async -> [String] {
        // Checks never go near a real speaker.
        guard ProcessInfo.processInfo.environment["TINYTUNES_TEST_SERVER"] == nil else { return [] }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_sonos._tcp", domain: nil), using: .tcp)
        var found: Set<String> = []
        b.browseResultsChangedHandler = { l, _ in
            let places = l.compactMap { r -> String? in if case .bonjour(let t) = r.metadata { t["location"] } else { nil } }
            MainActor.assumeIsolated { found.formUnion(places) }
        }
        b.start(queue: .main)
        defer { b.cancel() }
        // One speaker knows about all of them, so the first answer will do.
        for _ in 0..<30 where found.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        return Array(found)
    }
}

/// Holds the list of rooms above every screen, because what goes wrong with a speaker can happen anywhere.
final class SpeakerPanel: UIView {
    private let list = UIHostingController(rootView: SpeakerList())
    private var was = false

    init(in w: UIWindow) {
        super.init(frame: w.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        list.view.backgroundColor = .clear
        list.safeAreaRegions = []
        list.view.frame = bounds
        list.view.autoresizingMask = autoresizingMask
        addSubview(list.view)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        w.addSubview(self)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateProperties() {
        super.updateProperties()
        let on = model.speakers.open
        guard on != was else { return }
        was = on
        isUserInteractionEnabled = on
        accessibilityElementsHidden = !on
        accessibilityViewIsModal = on
        if on { superview?.bringSubviewToFront(self) }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    override func accessibilityPerformEscape() -> Bool { model.speakers.show(false); return true }
}

/// The button in Room, once there are speakers. It's filled while one of them plays.
struct SpeakerKey: View {
    let c: Colours

    var body: some View {
        let s = model.speakers, away = model.player.room != nil
        Button { Touch.soft(); s.show(true) } label: {
            Image(systemName: s.playing.count > 1 ? "hifispeaker.2.fill" : "hifispeaker.fill").font(.system(size: 19, weight: .medium)).contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, isActive: model.player.waiting && away)
                .foregroundStyle(away ? c.tone == "light" ? .white : .black : c.ink)
                .frame(width: 44, height: 44).background { Circle().fill(c.ink).opacity(away ? 1 : 0) }.contentShape(.circle)
        }
        .animation(.easeOut(duration: 0.2), value: away)
        .accessibilityLabel("Speakers").accessibilityValue("Playing on \(ListFormatter.localizedString(byJoining: s.playing.map(s.name)))")
    }
}

/// The list the button turns into.
struct SpeakerList: View {
    static let gap: CGFloat = 6
    static var row: CGFloat { max(60, 38 + Type.tall(22, 17)) }
    @State private var high: CGFloat = 200

    var body: some View {
        let s = model.speakers, open = s.open
        GeometryReader { g in
            let w = min(g.size.width - 24, 400), h = min(high, g.size.height - 140)
            ZStack(alignment: .bottomLeading) {
                Color.black.opacity(open ? 0.4 : 0).contentShape(.rect).onTapGesture { close() }.accessibilityHidden(true)
                    .animation(.easeOut(duration: 0.25 * slow), value: open)
                ScrollView {
                    VStack(alignment: .leading, spacing: Self.gap) {
                        Text("Play on").font(.system(size: Type.points(15), design: .rounded)).foregroundStyle(Color(white: 0.67)).padding(.horizontal, 12).frame(minHeight: 34).accessibilityAddTraits(.isHeader)
                        ForEach(s.ids, id: \.self) { SpeakerRow(id: $0) }
                        if let m = s.message { Text(m).font(.system(size: Type.points(15), design: .rounded)).foregroundStyle(Color(white: 0.67)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 8) }
                    }
                    .padding(12).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { high = $0 }
                }
                .scrollDisabled(high <= h).scrollIndicators(.hidden)
                .opacity(open ? 1 : 0).animation(.easeOut(duration: (open ? 0.2 : 0.09) * slow).delay(open ? 0.08 * slow : 0), value: open)
                .frame(width: w, height: h).background(Color(white: 0.12))
                .mask(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: open || model.calm ? 30 : 22).frame(width: open || model.calm ? w : 44, height: open || model.calm ? h : 44).offset(x: open || model.calm ? 0 : 3, y: open || model.calm ? 0 : -4)
                }
                .animation(model.calm ? nil : .spring(duration: (open ? 0.46 : 0.4) * slow, bounce: open ? 0.16 : 0), value: open)
                .animation(model.calm ? nil : .spring(duration: 0.4 * slow, bounce: 0), value: high)
                // It fades into the button only once it's nearly that size again.
                .opacity(open ? 1 : 0).animation(.easeOut(duration: (open ? 0.06 : 0.12) * slow).delay(open || model.calm ? 0 : 0.2 * slow), value: open)
                .padding(.leading, 12).padding(.bottom, 30)
            }
        }
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
    }

    private func close() { Touch.soft(); model.speakers.show(false) }
}

/// The row is the volume. Dragging across it changes how loud that room is, and a tap never does. This iPhone has its own volume buttons.
private struct SpeakerRow: View {
    let id: String
    /// The volume when the drag began, once it has moved far enough to be one.
    @State private var from: Double?

    var body: some View {
        let s = model.speakers, on = s.plays(id), here = id == Speakers.here, extra = s.extra(id), v = !on ? 0 : here ? 1 : s.volumes[id] ?? 0
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                face(.white)
                face(.black).background(.white).mask(alignment: .leading) { Rectangle().frame(width: w * v) }
            }
            .background(.white.opacity(0.08)).clipShape(.rect(cornerRadius: 20))
            // Under a finger it follows exactly. Moving to another room fills with a spring.
            .animation(model.calm ? nil : .snappy46, value: on)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 6).onChanged { d in
                guard on, !here else { return }
                if from == nil { from = s.volumes[id] ?? 0; Touch.step() }
                s.volume(id, from! + d.translation.width / w)
            }.onEnded { _ in from = nil })
            .overlay { if !on { Button { Touch.tap(); s.move(to: id) } label: { Color.clear.contentShape(.rect) }.buttonStyle(.plain) } }
            .overlay(alignment: .trailing) {
                if let extra { Button { Touch.tap(); withAnimation(model.calm ? nil : .snappy46) { s.press(extra, id) } } label: { Color.clear.frame(width: 60, height: SpeakerList.row).contentShape(.rect) }.buttonStyle(.plain) }
            }
        }
        .frame(height: SpeakerList.row)
        .accessibilityElement().accessibilityLabel(s.name(id)).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(on && !here ? "Volume \(Int((v * 100).rounded()))" : "").accessibilityAction { s.move(to: id) }
        .accessibilityActions { if let extra { Button(extra == .join ? "Play here too" : "Stop here") { s.press(extra, id) } } }
        .accessibilityAdjustableAction { d in if on, !here { s.volume(id, v + (d == .increment ? 0.05 : -0.05)) } }
        .overlay(alignment: .trailing) { if here, on { Output(ink: .black).frame(width: 44, height: 44).padding(.trailing, 8).accessibilityLabel("AirPlay").transition(.opacity) } }
    }

    private func face(_ ink: Color) -> some View {
        let s = model.speakers, extra = s.extra(id)
        return HStack(spacing: 14) {
            Image(systemName: s.icon(id)).font(.system(size: 20)).frame(width: 26)
            Text(s.name(id)).font(.system(size: Type.points(17), weight: .semibold, design: .rounded)).lineLimit(1)
            Spacer(minLength: 48)
        }
        .foregroundStyle(ink).padding(.leading, 18).frame(maxWidth: .infinity).frame(height: SpeakerList.row)
        // The plus turns into the minus. The volume takes its place while you drag.
        .overlay(alignment: .trailing) {
            ZStack {
                Text("\(Int(((s.volumes[id] ?? 0) * 100).rounded()))").font(.system(size: Type.points(17), weight: .semibold, design: .rounded)).monospacedDigit().fixedSize().opacity(from == nil ? 0 : 1)
                ZStack {
                    Capsule().frame(width: 16, height: 2.5)
                    Capsule().frame(width: 16, height: 2.5).rotationEffect(.degrees(extra == .join ? 90 : 0))
                }
                .opacity(extra == nil || from != nil ? 0 : 1).animation(model.calm ? nil : .snappy46, value: extra)
            }
            .foregroundStyle(ink).frame(width: 60).animation(.easeOut(duration: 0.15), value: from == nil)
        }
    }
}
