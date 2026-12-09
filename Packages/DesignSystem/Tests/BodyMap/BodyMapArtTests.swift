import CoreGraphics
import CoreModels
import DesignSystem
import Foundation
import Testing

@Suite struct BodyMapArtTests {
    let art = BodyMapArt.bundled

    @Test func bundledArtLoads() {
        #expect(art.viewBox == CGSize(width: 200, height: 400))
        #expect(!art.silhouette.isEmpty)
        #expect(!art.muscles(on: .front).isEmpty)
        #expect(!art.muscles(on: .back).isEmpty)
    }

    @Test func everyMuscleIsDrawnOnAtLeastOneSide() {
        let drawn = Set(BodyMapSide.allCases.flatMap { art.muscles(on: $0) })
        #expect(drawn == Set(Muscle.allCases))
    }

    @Test func sidesShowTheMusclesYouExpectThere() {
        let front = Set(art.muscles(on: .front))
        let back = Set(art.muscles(on: .back))
        #expect(front.isSuperset(of: [.chest, .abs, .quads, .biceps, .frontDelts, .obliques]))
        #expect(back.isSuperset(of: [.lats, .glutes, .hamstrings, .triceps, .rearDelts, .lowerBack]))
        #expect(front.isDisjoint(with: [.lats, .glutes, .hamstrings, .triceps, .rearDelts, .lowerBack]))
        #expect(back.isDisjoint(with: [.chest, .abs, .quads, .biceps, .frontDelts]))
    }

    @Test func noMuscleIsListedTwiceOnASide() {
        for side in BodyMapSide.allCases {
            let muscles = art.muscles(on: side)
            #expect(Set(muscles).count == muscles.count)
        }
    }

    @Test func everyOutlineIsClosedAndInsideTheViewBox() {
        let viewBox = CGRect(origin: .zero, size: art.viewBox)
        var outlines = art.silhouette
        for side in BodyMapSide.allCases {
            for muscle in art.muscles(on: side) {
                let paths = art.paths(for: muscle, on: side)
                #expect(!paths.isEmpty, "\(side.rawValue) \(muscle.rawValue)")
                outlines += paths
            }
        }
        for outline in outlines {
            #expect(outline.commands.last == .close)
            #expect(viewBox.contains(outline.bounds))
        }
    }

    @Test func pairedMusclesAreMirroredAboutTheCentreLine() {
        for side in BodyMapSide.allCases {
            for muscle in art.muscles(on: side) {
                let bounds = art.paths(for: muscle, on: side).map(\.bounds).reduce(CGRect.null) { $0.union($1) }
                #expect(abs(bounds.midX - art.viewBox.width / 2) < 0.1, "\(side.rawValue) \(muscle.rawValue)")
            }
        }
    }

    @Test func musclesNotOnASideHaveNoPaths() {
        #expect(art.paths(for: .lats, on: .front).isEmpty)
        #expect(art.paths(for: .chest, on: .back).isEmpty)
    }

    @Test func rejectsFilesItCannotDraw() throws {
        func file(version: Int = 1, viewBox: String = "[0,0,200,400]", path: String = "M 1 2 C 3 4 5 6 7 8 Z") -> Data {
            Data("""
            {"version":\(version),"view_box":\(viewBox),"commands":"MCZ","silhouette":["\(path)"],
             "front":[{"muscle":"chest","paths":["\(path)"]}],"back":[]}
            """.utf8)
        }
        let valid = try BodyMapArt(data: file())
        #expect(valid.muscles(on: .front) == [.chest])
        #expect(valid.muscles(on: .back).isEmpty)
        #expect(throws: BodyMapArtError.unsupportedVersion(2)) { try BodyMapArt(data: file(version: 2)) }
        #expect(throws: BodyMapArtError.invalidViewBox) { try BodyMapArt(data: file(viewBox: "[0,0,0,400]")) }
        #expect(throws: BodyMapArtError.invalidViewBox) { try BodyMapArt(data: file(viewBox: "[0,0,200]")) }
        #expect(throws: BodyMapPathError.unsupportedCommand("L")) { try BodyMapArt(data: file(path: "M 1 2 L 3 4 Z")) }
    }

    @Test func emptyArtHasNothingToDraw() {
        #expect(BodyMapArt.empty.silhouette.isEmpty)
        #expect(BodyMapArt.empty.muscles(on: .front).isEmpty)
    }
}
