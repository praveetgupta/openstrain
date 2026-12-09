import CoreModels
import SwiftUI

/// One side of the body, each muscle filled with its own colour.
///
/// Every muscle is a VoiceOver element: its name plus the value passed in `accessibilityValues`.
public struct BodyMapView: View {
    private let side: BodyMapSide
    private let colors: [Muscle: Color]
    private let accessibilityValues: [Muscle: String]
    private let art: BodyMapArt

    /// - Parameters:
    ///   - colors: fill per muscle; muscles without an entry use the neutral colour.
    ///   - accessibilityValues: spoken after the muscle name, for example "6 effective sets".
    public init(
        side: BodyMapSide,
        colors: [Muscle: Color] = [:],
        accessibilityValues: [Muscle: String] = [:],
        art: BodyMapArt = .bundled
    ) {
        self.side = side
        self.colors = colors
        self.accessibilityValues = accessibilityValues
        self.art = art
    }

    /// Workout heatmap: colours by effective sets per muscle (spec §7.12).
    public init(side: BodyMapSide, effectiveSets: [Muscle: Double], art: BodyMapArt = .bundled) {
        self.init(
            side: side,
            colors: effectiveSets.mapValues { BodyMapIntensity(effectiveSets: $0).color },
            accessibilityValues: effectiveSets.mapValues(Self.spokenSets),
            art: art
        )
    }

    public var body: some View {
        ZStack {
            BodyMapShape(paths: art.silhouette, viewBox: art.viewBox)
                .fill(BodyMapStyle.silhouette)
                .accessibilityHidden(true)
            ForEach(art.muscles(on: side), id: \.self) { muscle in
                let shape = BodyMapShape(paths: art.paths(for: muscle, on: side), viewBox: art.viewBox)
                shape
                    .fill(colors[muscle] ?? BodyMapStyle.muscle)
                    .overlay(shape.stroke(BodyMapStyle.outline, lineWidth: 1))
            }
        }
        .aspectRatio(art.viewBox.width / art.viewBox.height, contentMode: .fit)
        // One element per side. A muscle is a few points wide, far too small to find by touch,
        // so the side reads out every muscle that has a value instead.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Body map, \(side.label.lowercased())")
        .accessibilityValue(Self.spokenSummary(muscles: art.muscles(on: side), values: accessibilityValues))
    }

    /// "Chest: 6 effective sets. Triceps: 3 effective sets." for the muscles that have a value.
    public static func spokenSummary(muscles: [Muscle], values: [Muscle: String]) -> String {
        muscles
            .compactMap { muscle in values[muscle].flatMap { $0.isEmpty ? nil : "\(muscle.displayName): \($0)" } }
            .joined(separator: ". ")
    }

    static func spokenSets(_ effectiveSets: Double) -> String {
        let rounded = (effectiveSets * 10).rounded() / 10
        let number = rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
        return rounded == 1 ? "1 effective set" : "\(number) effective sets"
    }
}

/// Front and back heatmap side by side with the legend, as shown on the workout summary.
public struct MuscleHeatmapView: View {
    private let effectiveSets: [Muscle: Double]
    private let art: BodyMapArt

    public init(effectiveSets: [Muscle: Double], art: BodyMapArt = .bundled) {
        self.effectiveSets = effectiveSets
        self.art = art
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(BodyMapSide.allCases, id: \.self) { side in
                    VStack(spacing: 4) {
                        BodyMapView(side: side, effectiveSets: effectiveSets, art: art)
                        Text(side.label)
                            .font(.caption)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
            }
            BodyMapLegend()
        }
    }
}

/// The colour scale with the effective-set range of each level written out.
public struct BodyMapLegend: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    public init() {}

    public var body: some View {
        // Five entries do not fit one line at accessibility text sizes: stack them instead.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            ForEach(BodyMapIntensity.allCases, id: \.self) { level in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(level.color)
                        .frame(width: 14, height: 14)
                    Text(level.rangeLabel)
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Colour scale: effective sets per muscle, from 0 to 10 or more")
    }
}
