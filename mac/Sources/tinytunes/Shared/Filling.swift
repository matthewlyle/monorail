import SwiftUI

/// A thin line that fills as a library arrives. It keeps its place from the start, but only shows once the wait is long enough to notice and something has come. A small library comes in one piece, and an empty line would look stuck.
struct Filling: View {
    let share: Double
    @State private var late = false

    private var seen: Bool { late && share > 0 && share < 1 }

    var body: some View {
        Capsule().fill(.white.opacity(0.11))
            .overlay {
                GeometryReader { g in
                    Capsule().fill(.white).offset(x: g.size.width * (min(1, share) - 1)).animation(.spring(duration: 0.6 * slow, bounce: 0), value: share)
                }
            }
            .clipShape(.capsule).frame(maxWidth: 190).frame(height: 3).padding(.top, 10)
            .opacity(seen ? 1 : 0).animation(.easeInOut(duration: 0.5 * slow), value: seen)
            .task { try? await Task.sleep(for: .seconds(0.9 * slow)); if !Task.isCancelled { late = true } }
            .accessibilityHidden(true)
    }
}
