import CoreGraphics
import DesignSystem
import Testing

@Suite struct BodyMapPathTests {
    @Test func parsesMoveCubicClose() throws {
        let path = try BodyMapPath(svg: "M 1 2 C 3 4 5 6 7 8 C 9.5 -1 0 0 1 2 Z")
        #expect(path.commands == [
            .move(CGPoint(x: 1, y: 2)),
            .cubic(control1: CGPoint(x: 3, y: 4), control2: CGPoint(x: 5, y: 6), end: CGPoint(x: 7, y: 8)),
            .cubic(control1: CGPoint(x: 9.5, y: -1), control2: CGPoint(x: 0, y: 0), end: CGPoint(x: 1, y: 2)),
            .close
        ])
    }

    @Test func acceptsCommasAndNewLinesBetweenTokens() throws {
        let path = try BodyMapPath(svg: "M 1,2\nC 3,4 5,6 7,8 Z")
        #expect(path.commands.count == 3)
    }

    @Test func boundsCoverEndAndControlPoints() throws {
        let path = try BodyMapPath(svg: "M 10 20 C 0 25 30 5 40 60 Z")
        #expect(path.bounds == CGRect(x: 0, y: 5, width: 40, height: 55))
        #expect(BodyMapPath(commands: []).bounds.isNull)
    }

    @Test(arguments: [
        ("", BodyMapPathError.empty),
        ("   ", .empty),
        ("1 2 C 3 4 5 6 7 8", .mustStartWithMove),
        ("C 3 4 5 6 7 8 Z", .mustStartWithMove),
        ("M 1 2 L 3 4 Z", .unsupportedCommand("L")),
        ("M 1 2 c 3 4 5 6 7 8", .unsupportedCommand("c")),
        ("M 1 2 3 Z", .wrongNumberCount(command: "M", count: 3)),
        ("M 1 2 C 3 4 5 6 7 Z", .wrongNumberCount(command: "C", count: 5)),
        ("M 1 2 C 3 4 5 6 7 8 Z 9", .wrongNumberCount(command: "Z", count: 1))
    ])
    func rejectsWhatTheArtNeverContains(svg: String, expected: BodyMapPathError) {
        #expect(throws: expected) { try BodyMapPath(svg: svg) }
    }
}
