import CoreGraphics
import DesignSystem
import Testing

@Suite struct BodyMapIntensityTests {
    @Test(arguments: [
        (-1.0, BodyMapIntensity.none), (0.0, .none),
        (0.1, .light), (0.5, .light), (1.0, .light), (2.0, .light), (2.4, .light),
        (2.5, .moderate), (3.0, .moderate), (5.0, .moderate), (5.4, .moderate),
        (5.5, .high), (6.0, .high), (9.0, .high), (9.4, .high),
        (9.5, .veryHigh), (10.0, .veryHigh), (40.0, .veryHigh)
    ])
    func levelsFollowTheSpecRanges(effectiveSets: Double, expected: BodyMapIntensity) {
        #expect(BodyMapIntensity(effectiveSets: effectiveSets) == expected)
    }

    @Test func levelsAreOrderedAndLabelled() {
        #expect(BodyMapIntensity.allCases == BodyMapIntensity.allCases.sorted())
        #expect(BodyMapIntensity.allCases.map(\.rangeLabel) == ["0", "1–2", "3–5", "6–9", "10+"])
    }

    @Test func fitTransformScalesUniformlyAndCentres() {
        let viewBox = CGSize(width: 200, height: 400)
        let wide = BodyMapGeometry.fitTransform(viewBox: viewBox, in: CGRect(x: 10, y: 20, width: 300, height: 200))
        #expect(wide.a == 0.5 && wide.d == 0.5 && wide.b == 0 && wide.c == 0)
        #expect(CGPoint(x: 0, y: 0).applying(wide) == CGPoint(x: 110, y: 20))
        #expect(CGPoint(x: 200, y: 400).applying(wide) == CGPoint(x: 210, y: 220))

        let tall = BodyMapGeometry.fitTransform(viewBox: viewBox, in: CGRect(x: 0, y: 0, width: 100, height: 400))
        #expect(tall.a == 0.5)
        #expect(CGPoint(x: 100, y: 200).applying(tall) == CGPoint(x: 50, y: 200))

        #expect(BodyMapGeometry.fitTransform(viewBox: .zero, in: CGRect(x: 0, y: 0, width: 10, height: 10)).isIdentity)
    }
}
