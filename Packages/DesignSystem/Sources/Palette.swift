import CoreModels
import SwiftUI

extension RecoveryBand {
    /// Text shown next to the colour, so the band never relies on colour alone.
    public var label: String {
        switch self {
        case .green: "Green"
        case .yellow: "Yellow"
        case .red: "Red"
        }
    }
}

/// Dark-first colour palette. Band colours are tuned for contrast on `Palette.background`.
public enum Palette {
    public static let background = Color(red: 0.05, green: 0.06, blue: 0.08)
    public static let surface = Color(red: 0.11, green: 0.12, blue: 0.15)
    public static let textSecondary = Color(white: 0.72)
    public static let strain = Color(red: 0.25, green: 0.62, blue: 1.0)
    public static let sleep = Color(red: 0.62, green: 0.55, blue: 1.0)

    public static func color(for band: RecoveryBand) -> Color {
        switch band {
        case .green: Color(red: 0.18, green: 0.80, blue: 0.42)
        case .yellow: Color(red: 1.0, green: 0.80, blue: 0.20)
        case .red: Color(red: 1.0, green: 0.36, blue: 0.33)
        }
    }
}
