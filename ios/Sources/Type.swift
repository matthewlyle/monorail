import UIKit

/// How text follows the iPhone's text size. It grows to about twice as large, like Apple's own music app, and the layouts grow with it.
enum Type {
    static var size: UIContentSizeCategory { min(UIApplication.shared.preferredContentSizeCategory, .accessibilityLarge) }
    static var isLarge: Bool { size.isAccessibilityCategory }
    private static var known: (UIContentSizeCategory, [CGFloat: CGFloat]) = (.large, [:])

    static func scale(_ points: CGFloat) -> CGFloat {
        let now = size
        if known.0 != now { known = (now, [:]) }
        if let k = known.1[points] { return k }
        let style: UIFont.TextStyle = points < 14 ? .footnote : points < 17 ? .subheadline : points < 20 ? .body : points < 28 ? .title2 : points < 34 ? .title1 : .largeTitle
        let k = UIFontMetrics(forTextStyle: style).scaledValue(for: 100, compatibleWith: UITraitCollection(preferredContentSizeCategory: now)) / 100
        known.1[points] = k
        return k
    }

    static func points(_ p: CGFloat, upTo most: CGFloat = .infinity) -> CGFloat { min(most, p * scale(p)) }
    /// A height that holds text of this size, and never gets smaller than usual.
    static func tall(_ h: CGFloat, _ points: CGFloat) -> CGFloat { (h * max(1, scale(points))).rounded(.up) }
}

/// What you feel when you touch something. The iPhone's own setting for this is followed.
enum Touch {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func step() { UISelectionFeedbackGenerator().selectionChanged() }
    static func done() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func no() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

func announce(_ s: String) { UIAccessibility.post(notification: .announcement, argument: s) }
