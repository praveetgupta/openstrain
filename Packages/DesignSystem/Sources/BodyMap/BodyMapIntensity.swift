import SwiftUI

/// Heat level of one muscle on the workout heatmap.
///
/// Spec §7.12 colours by effective sets: 0, 1–2, 3–5, 6–9, 10+. Effective sets are fractional
/// (a secondary muscle gets half a set), so the value is rounded to the nearest whole set first,
/// except that any stimulus above zero shows at least the lightest level.
public enum BodyMapIntensity: Int, CaseIterable, Comparable, Sendable {
    case none, light, moderate, high, veryHigh

    public init(effectiveSets: Double) {
        guard effectiveSets > 0 else {
            self = .none
            return
        }
        switch effectiveSets.rounded() {
        case ...2: self = .light
        case ...5: self = .moderate
        case ...9: self = .high
        default: self = .veryHigh
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The range of effective sets this level stands for. Shown in the legend next to the colour.
    public var rangeLabel: String {
        switch self {
        case .none: "0"
        case .light: "1–2"
        case .moderate: "3–5"
        case .high: "6–9"
        case .veryHigh: "10+"
        }
    }

    /// Colour on the dark background. Levels also differ in brightness, and the legend and the
    /// VoiceOver values carry the numbers, so the map never relies on hue alone.
    public var color: Color {
        switch self {
        case .none: BodyMapStyle.muscle
        case .light: Color(red: 0.24, green: 0.42, blue: 0.56)
        case .moderate: Color(red: 0.22, green: 0.66, blue: 0.86)
        case .high: Color(red: 0.99, green: 0.76, blue: 0.26)
        case .veryHigh: Color(red: 1.0, green: 0.45, blue: 0.27)
        }
    }
}

/// Neutral colours of the body map.
public enum BodyMapStyle {
    public static let silhouette = Color(red: 0.17, green: 0.19, blue: 0.23)
    public static let muscle = Color(red: 0.29, green: 0.32, blue: 0.38)
    public static let outline = Color(red: 0.09, green: 0.10, blue: 0.13)
}
