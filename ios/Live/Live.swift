import ActivityKit
import SwiftUI
import WidgetKit

@main struct Live: WidgetBundle {
    var body: some Widget {
        RemoteCard()
        ColoursWidget()
        CoversWidget()
        LockWidget()
        PlayControl()
    }
}

struct RemoteCard: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Remote.self) { c in
            let s = c.state, ink = Color(s.ink)
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Cover(s: s, size: 56)
                    Words(s: s, stale: c.isStale, dim: ink.opacity(0.7))
                    Spacer(minLength: 0)
                    Keys(s: s, back: false)
                }
                Bar(s: s, stale: c.isStale)
            }
            .foregroundStyle(ink).tint(ink).padding(16).activityBackgroundTint(Color(s.back)).activitySystemActionForegroundColor(ink)
        } dynamicIsland: { c in
            let s = c.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Cover(s: s, size: 52) }
                DynamicIslandExpandedRegion(.center) { Words(s: s, stale: c.isStale, dim: .white.opacity(0.7)).frame(maxWidth: .infinity, alignment: .leading) }
                DynamicIslandExpandedRegion(.bottom) { VStack(spacing: 6) { Bar(s: s, stale: c.isStale); Keys(s: s, back: true) }.tint(.white) }
            } compactLeading: {
                Cover(s: s, size: 24)
            } compactTrailing: {
                Image(systemName: s.playing ? "hifispeaker.fill" : "pause.fill")
            } minimal: {
                Image(systemName: "hifispeaker.fill")
            }
        }
    }
}

private struct Cover: View {
    let s: Remote.ContentState, size: CGFloat
    var body: some View {
        ZStack {
            if let i = s.cover.flatMap(UIImage.init(data:)) { Image(uiImage: i).resizable().interpolation(.high) } else { Color.white.opacity(0.15) }
        }
        .frame(width: size, height: size).clipShape(.rect(cornerRadius: size / 8)).accessibilityHidden(true)
    }
}

private struct Words: View {
    let s: Remote.ContentState, stale: Bool, dim: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(stale ? s.record : s.title).font(.system(size: 17, weight: .semibold, design: .rounded))
            Text(stale ? s.by : s.artist).font(.system(size: 15, design: .rounded)).foregroundStyle(dim)
            Label(s.room, systemImage: "hifispeaker.fill").labelIconToTitleSpacing(4).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(dim)
        }
        .lineLimit(1)
    }
}

private struct Keys: View {
    let s: Remote.ContentState, back: Bool
    var body: some View {
        HStack(spacing: 4) {
            if back { key(.previous, "backward.fill", "Previous", 18) }
            key(s.playing ? .pause : .play, s.playing ? "pause.fill" : "play.fill", s.playing ? "Pause" : "Play", 26)
            key(.next, "forward.fill", "Next", 18)
        }
    }
    private func key(_ k: RemotePress.Key, _ icon: String, _ name: String, _ size: CGFloat) -> some View {
        Button(intent: RemotePress(k)) { Image(systemName: icon).font(.system(size: size)).contentTransition(.symbolEffect(.replace)).frame(width: 40, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(name)
    }
}

private struct Bar: View {
    let s: Remote.ContentState, stale: Bool
    var body: some View {
        Group {
            if stale { EmptyView() } else if s.playing {
                ProgressView(timerInterval: s.start...max(s.end, s.start.addingTimeInterval(1)), countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
            } else {
                ProgressView(value: min(1, s.at / max(1, s.end.timeIntervalSince(s.start))))
            }
        }
        .frame(height: stale ? 0 : 5)
    }
}

extension Color {
    init(_ p: [Double]) { self = p.count == 3 ? Color(.sRGB, red: p[0], green: p[1], blue: p[2]) : .white }
}
