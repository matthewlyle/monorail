import SwiftUI

/// What just happened, with a way to undo it or go to it.
struct Pill: View {
    let said: Notice, music: Music, wide: CGFloat
    static let high: CGFloat = 48, cover: CGFloat = 32

    private static func length(_ s: String) -> CGFloat {
        ceil(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: Device.font(16, .bold)])), nil, nil, nil))
    }
    /// Worked out rather than measured, because a new playlist's cover flies to it before it's drawn.
    static func wide(_ s: Notice, most: CGFloat) -> CGFloat {
        min(most, (s.covers.isEmpty ? 20 : 8 + cover + 12) + length(s.text) + (s.button.isEmpty ? 20 : 14 + length(s.button) + 28 + 8))
    }

    var body: some View {
        HStack(spacing: 0) {
            if !said.covers.isEmpty { Four(covers: said.covers, music: music).frame(width: Self.cover, height: Self.cover).clipShape(.rect(cornerRadius: 5)).padding(.trailing, 12) }
            Text(said.text).font(.system(size: 16, weight: .semibold, design: .rounded)).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85)
            Spacer(minLength: said.button.isEmpty ? 0 : 14)
            if !said.button.isEmpty {
                Button { said.act(); music.said = nil } label: { Text(said.button).font(.system(size: 16, weight: .semibold, design: .rounded)).fixedSize().padding(.horizontal, 14).frame(height: 32).background(.white.opacity(0.16), in: .capsule).contentShape(.capsule) }.buttonStyle(Pressed())
            }
        }
        .padding(.leading, said.covers.isEmpty ? 20 : 8).padding(.trailing, said.button.isEmpty ? 20 : 8)
        .frame(width: wide, height: Self.high).background(Color(white: 0.17), in: .capsule).foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
    }
}

/// Naming a new playlist, renaming one, or making sure about deleting it.
struct QuestionPanel: View {
    let question: Question, music: Music, phone: Bool, busy: Bool
    let close: () -> Void
    /// The name, and where its picture is.
    let done: (String, CGRect) -> Void
    @State private var name = ""
    @State private var picture = CGRect.zero
    @FocusState private var writing: Bool

    var body: some View {
        let covers = covers
        VStack(alignment: .leading, spacing: 0) {
            if case .delete(let p) = question {
                Text("Delete \(p.title)?").font(.system(size: 22, weight: .bold, design: .rounded)).lineLimit(2)
                Text("It's deleted from Plex too. The songs stay in your library.").font(.system(size: 16, design: .rounded)).foregroundStyle(grey).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            } else {
                Text(heading).font(.system(size: 22, weight: .bold, design: .rounded))
                HStack(spacing: 18) {
                    Four(covers: covers, music: music).frame(width: 96, height: 96).clipShape(.rect(cornerRadius: 6))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { picture = $0 }
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("", text: $name, prompt: Text("Name").foregroundStyle(Color(white: 0.6))).textFieldStyle(.plain).font(.system(size: 19, weight: .semibold, design: .rounded))
                            .focused($writing).onSubmit(go).submitLabel(.done).padding(.horizontal, 14).frame(height: 46).background(.white.opacity(0.1), in: .rect(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 2).opacity(writing ? 1 : 0) }.accessibilityLabel("Playlist name")
                        Text(line).font(.system(size: 16, design: .rounded)).foregroundStyle(grey).lineLimit(1).padding(.leading, 2)
                    }
                }
                .padding(.top, 18)
            }
            HStack(spacing: 10) {
                if !phone { Spacer(minLength: 0) }
                button("Cancel", white: false, act: close)
                button(act, white: true, act: go).disabled(!ready).opacity(ready || busy ? 1 : 0.35)
            }
            .padding(.top, 22)
        }
        .padding(phone ? 22 : 26).frame(maxWidth: phone ? .infinity : 460, alignment: .leading).foregroundStyle(.white)
        .onAppear {
            if case .rename(let p) = question { name = p.title }
            if case .delete = question {} else { writing = true }
        }
        .accessibilityAddTraits(.isModal)
    }

    private let grey = Color(white: 0.67)
    private var clean: String { name.trimmingCharacters(in: .whitespaces) }
    private var ready: Bool { if case .delete = question { true } else { !clean.isEmpty && !busy } }
    private var heading: String { if case .name = question { "New Playlist" } else { "Rename Playlist" } }
    private var act: String { switch question { case .name: "Make Playlist"; case .rename: "Rename"; case .delete: "Delete" } }
    private var covers: [Album] {
        switch question {
        case .name(let l): music.face(l)
        case .rename(let p), .delete(let p): p.covers.compactMap { music.lists.byID[$0] }
        }
    }
    private var line: String {
        switch question {
        case .name(let l) where l.count == 1: l[0].title + dot + (l[0].artist ?? music.lists.byID[l[0].album]?.artist ?? "")
        case .name(let l): Lists.count(l.count, "song")
        case .rename(let p), .delete(let p): Lists.count(p.count, "song")
        }
    }

    private func button(_ t: String, white: Bool, act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(t).font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(white ? .black : .white).padding(.horizontal, 20).frame(maxWidth: phone ? .infinity : nil).frame(height: phone ? 48 : 40).background(white ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.14)), in: .capsule).contentShape(.capsule) }.buttonStyle(Pressed())
    }

    private func go() { if ready { done(clean, picture) } }
}
