import AppKit
import SwiftUI

/// What goes on top of every page: a question to answer, and the pill that says what happened.
struct Over: View {
    @Environment(Model.self) private var model

    static func place(_ s: Notice, _ size: CGSize) -> CGRect {
        let w = Pill.wide(s, most: min(560, size.width - 48))
        return CGRect(x: ((size.width - w) / 2).rounded(), y: size.height - 92 - Pill.high, width: w, height: Pill.high)
    }
    static func cover(_ s: Notice, _ size: CGSize) -> CGRect {
        let p = place(s, size)
        return CGRect(x: p.minX + 8, y: p.minY + 8, width: Pill.cover, height: Pill.cover)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                if let q = model.question {
                    Color.black.opacity(0.55).contentShape(.rect).onTapGesture { if !model.making { model.question = nil } }.transition(.opacity)
                    QuestionPanel(question: q, music: model, phone: false, busy: model.making) { model.question = nil } done: { model.answer(q, $0, from: $1) }
                        .background(Color(white: 0.12), in: .rect(cornerRadius: 26)).shadow(color: .black.opacity(0.5), radius: 40, y: 20)
                        .id(q.id).transition(model.calm ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .frame(width: model.size.width, height: model.size.height)
            .animation(model.view?.moment.gather == nil ? .snappy(duration: 0.22 * slow) : nil, value: model.question?.id)
            ZStack(alignment: .topLeading) {
                if let s = model.said {
                    let p = Self.place(s, model.size)
                    Pill(said: s, music: model, wide: p.width).offset(x: p.minX, y: p.minY).id(s.id).transition(model.calm ? .opacity : .opacity.combined(with: .offset(y: 12)))
                }
            }
            .animation(.snappy(duration: 0.28 * slow), value: model.said?.id)
            .onChange(of: model.said?.id) { if let s = model.said { announce(s.text) } }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .focusEffectDisabled().ignoresSafeArea().preferredColorScheme(.dark)
    }
}

struct StarterView: View {
    @Environment(Model.self) private var model
    let start: Start, title: String
    var body: some View {
        Starter(start: start, top: 150, margin: (model.size.width * 0.05).rounded(), phone: false, calm: model.calm, title: title) { model.make($0, $1, from: $2) }
            .focusEffectDisabled().preferredColorScheme(.dark)
    }
}

/// Where a new playlist comes together, over everything. A click gets on with it.
final class Moment: NSView {
    var gather: Gather?
    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { gather == nil ? nil : self }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { gather?.go() }
}
