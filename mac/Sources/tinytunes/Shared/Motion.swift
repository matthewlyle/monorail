import QuartzCore
import SwiftUI

/// Slows every movement down for checking. 1 in normal use.
nonisolated let slow = Double(ProcessInfo.processInfo.environment["TINYTUNES_SLOW"] ?? "") ?? 1

func quietly(_ f: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    f()
    CATransaction.commit()
}

nonisolated let pace = 0.3

/// A spring whose place and speed are known at any moment, so it can turn around without a jump.
struct Motion {
    var from: CGFloat = 0, to: CGFloat = 0, speed: CGFloat = 0, start: CFTimeInterval = 0, time = 0.42, bounce = 0.0

    func value(_ now: CFTimeInterval) -> (at: CGFloat, speed: CGFloat) {
        let w = 2 * .pi / (time * slow), t = max(0, now - start), a = from - to
        if bounce > 0 {
            let z = 1 - bounce, k = w * sqrt(1 - z * z), b = (speed + z * w * a) / k, e = exp(-z * w * t), c = cos(k * t), s = sin(k * t)
            return (to + e * (a * c + b * s), e * ((b * k - z * w * a) * c - (a * k + z * w * b) * s))
        }
        let b = speed + w * a, e = exp(-w * t)
        return (to + (a + b * t) * e, (b - w * (a + b * t)) * e)
    }
}

extension CALayer {
    func fade(from: Float, to: Float, _ time: Double, after: Double = 0) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = time * slow
        a.beginTime = after > 0 ? CACurrentMediaTime() + after * slow : 0
        a.fillMode = .backwards
        opacity = to
        add(a, forKey: "opacity")
    }

    func glide(_ key: String, to: Any, _ time: Double, after: Double = 0, from: Any? = nil, _ curve: (Float, Float, Float, Float) = (0.25, 0.1, 0.25, 1)) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = animation(forKey: key) != nil ? presentation()?.value(forKeyPath: key) : from ?? value(forKeyPath: key)
        a.toValue = to
        a.duration = time * slow
        a.beginTime = after > 0 ? CACurrentMediaTime() + after * slow : 0
        a.fillMode = .backwards
        a.timingFunction = CAMediaTimingFunction(controlPoints: curve.0, curve.1, curve.2, curve.3)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        add(a, forKey: key)
        setValue(to, forKeyPath: key)
    }

    /// Moves a value on the spring. macOS draws these frames itself, so a busy app can't make them stutter.
    func spring(_ key: String, _ from: Any, _ to: Any, time: Double, velocity: CGFloat = 0, bounce: Double = 0, after: Double = 0) {
        let a = CASpringAnimation(perceptualDuration: time * slow, bounce: bounce)
        a.keyPath = key
        a.initialVelocity = velocity
        a.duration = a.settlingDuration
        a.fromValue = from
        a.toValue = to
        a.beginTime = after > 0 ? CACurrentMediaTime() + after * slow : 0
        a.fillMode = .backwards
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        add(a, forKey: key)
        setValue(to, forKeyPath: key)
    }
}

/// Rolls the digits when `on` changes. At rest it's plain words, because rolling ones are drawn much more slowly, even when they're still.
struct Rolling<V: Hashable & Sendable>: ViewModifier {
    let on: V, down: Bool
    @State private var was: V?

    func body(content: Content) -> some View {
        content.contentTransition(was == nil || was == on ? .identity : .numericText(countsDown: down))
            .task(id: on) {
                if was != nil { try? await Task.sleep(for: .seconds(0.7 * slow)) }
                if !Task.isCancelled { was = on }
            }
    }
}
