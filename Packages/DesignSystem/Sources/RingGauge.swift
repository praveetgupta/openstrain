import SwiftUI

/// A ring that fills clockwise from 12 o'clock, with the value in the middle.
///
/// The value is always shown as text too, and VoiceOver reads title, value and caption as one
/// element, so the gauge never relies on the ring or its colour alone.
public struct RingGauge: View {
    private let fraction: Double?
    private let title: String
    private let valueText: String
    private let caption: String?
    private let color: Color
    private let target: ClosedRange<Double>?

    /// - Parameters:
    ///   - fraction: 0...1, or nil when there is no value yet (an empty ring).
    ///   - target: optional range, as fractions of the ring, drawn as a thin outer arc.
    public init(fraction: Double?, title: String, valueText: String, caption: String? = nil, color: Color, target: ClosedRange<Double>? = nil) {
        self.fraction = fraction.map { min(1, max(0, $0)) }
        self.title = title
        self.valueText = valueText
        self.caption = caption
        self.color = color
        self.target = target
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Very large text does not fit inside a ring: the ring becomes a small picture
                // and the value sits next to it at full size.
                HStack(spacing: 16) {
                    ring.frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.footnote.weight(.semibold))
                        Text(valueText).font(.title2.weight(.semibold)).monospacedDigit()
                        if let caption {
                            Text(caption).font(.caption2).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                VStack(spacing: 6) {
                    ZStack {
                        ring
                        Text(valueText)
                            .font(.title2.weight(.semibold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                    }
                    .aspectRatio(1, contentMode: .fit)
                    .padding(9)
                    Text(title).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                    if let caption {
                        Text(caption)
                            .font(.caption2)
                            .foregroundStyle(Palette.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([valueText, caption].compactMap { $0 }.joined(separator: ", "))
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: 10)
            Circle()
                .trim(from: 0, to: fraction ?? 0)
                .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let target {
                Circle()
                    .trim(from: min(1, max(0, target.lowerBound)), to: min(1, max(0, target.upperBound)))
                    .stroke(Palette.textSecondary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(-9)
            }
        }
        .padding(dynamicTypeSize.isAccessibilitySize ? 9 : 0)
    }
}

#Preview {
    HStack {
        RingGauge(fraction: 0.72, title: "Recovery", valueText: "72%", caption: "Green", color: Palette.color(for: .green))
        RingGauge(fraction: 0.5, title: "Strain", valueText: "10.4", caption: "Target 14–18", color: Palette.strain, target: 0.67...0.86)
        RingGauge(fraction: nil, title: "Sleep", valueText: "–", color: Palette.sleep)
    }
    .padding()
    .background(Palette.background)
    .preferredColorScheme(.dark)
}
