import CoreModels
import DesignSystem
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers

@Suite @MainActor struct BodyMapViewTests {
    static let sample: [Muscle: Double] = [
        .chest: 6, .frontDelts: 3, .triceps: 3.5, .lats: 10, .upperBack: 5, .biceps: 2, .rearDelts: 1,
        .quads: 8, .glutes: 4, .hamstrings: 2.5, .abs: 0.5
    ]

    private func image(of view: some View, width: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: width).padding(16).background(Palette.background))
        renderer.scale = 2
        return renderer.cgImage
    }

    @Test func bodyMapRendersAtTwiceItsWidth() throws {
        let rendered = try #require(image(of: BodyMapView(side: .front, effectiveSets: Self.sample), width: 150))
        #expect(rendered.width == (150 + 32) * 2)
        #expect(rendered.height == (300 + 32) * 2)
    }

    @Test func heatmapWithLegendRenders() throws {
        let rendered = try #require(image(of: MuscleHeatmapView(effectiveSets: Self.sample), width: 320))
        #expect(rendered.width == (320 + 32) * 2)
        #expect(rendered.height > rendered.width / 2)
    }

    /// Writes PNGs for PR screenshots: `OPENSTRAIN_BODYMAP_PREVIEW_DIR=/tmp/x swift test`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSTRAIN_BODYMAP_PREVIEW_DIR"] != nil))
    func exportsPreviewImages() throws {
        let directory = try #require(ProcessInfo.processInfo.environment["OPENSTRAIN_BODYMAP_PREVIEW_DIR"])
        let views: [(String, AnyView)] = [
            ("heatmap", AnyView(MuscleHeatmapView(effectiveSets: Self.sample))),
            ("neutral", AnyView(MuscleHeatmapView(effectiveSets: [:])))
        ]
        for (name, view) in views {
            let rendered = try #require(image(of: view, width: 320))
            let url = URL(fileURLWithPath: directory).appendingPathComponent("bodymap-\(name).png")
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
            )
            CGImageDestinationAddImage(destination, rendered, nil)
            #expect(CGImageDestinationFinalize(destination))
        }
    }

    /// A side of the body is one VoiceOver element: it reads every muscle that has a value.
    @Test func aSideReadsOutTheMusclesThatHaveAValue() {
        let values: [Muscle: String] = [.chest: "6 effective sets", .triceps: "3 effective sets", .abs: ""]
        let summary = BodyMapView.spokenSummary(muscles: [.chest, .abs, .quads, .triceps], values: values)
        #expect(summary == "Chest: 6 effective sets. Triceps: 3 effective sets")
        #expect(BodyMapView.spokenSummary(muscles: [.chest, .quads], values: [:]).isEmpty)
        #expect(BodyMapView.spokenSummary(muscles: [], values: values).isEmpty)
    }
}
