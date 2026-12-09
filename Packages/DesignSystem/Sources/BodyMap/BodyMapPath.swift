import CoreGraphics

public enum BodyMapPathError: Error, Equatable {
    case empty
    case mustStartWithMove
    case unsupportedCommand(String)
    case wrongNumberCount(command: String, count: Int)
}

/// One outline of the body map in the art's view-box coordinates.
///
/// The bundled art uses only absolute `M`, `C` and `Z` commands (written by
/// `BodyMap/Tools/generate_bodymap.py`), so that is all this type reads.
public struct BodyMapPath: Equatable, Sendable {
    public enum Command: Equatable, Sendable {
        case move(CGPoint)
        case cubic(control1: CGPoint, control2: CGPoint, end: CGPoint)
        case close
    }

    public let commands: [Command]

    public init(commands: [Command]) {
        self.commands = commands
    }

    /// Parses an SVG path string such as `M 1 2 C 3 4 5 6 7 8 Z`.
    public init(svg: String) throws {
        var commands: [Command] = []
        var letter: String?
        var numbers: [CGFloat] = []

        func flush() throws {
            guard let letter else { return }
            func point(_ index: Int) -> CGPoint { CGPoint(x: numbers[index], y: numbers[index + 1]) }
            switch (letter, numbers.count) {
            case ("M", 2): commands.append(.move(point(0)))
            case ("C", 6): commands.append(.cubic(control1: point(0), control2: point(2), end: point(4)))
            case ("Z", 0): commands.append(.close)
            case ("M", _), ("C", _), ("Z", _):
                throw BodyMapPathError.wrongNumberCount(command: letter, count: numbers.count)
            default: throw BodyMapPathError.unsupportedCommand(letter)
            }
        }

        for token in svg.split(whereSeparator: { $0 == " " || $0 == "," || $0.isNewline }) {
            if let number = Double(token) {
                guard letter != nil else { throw BodyMapPathError.mustStartWithMove }
                numbers.append(CGFloat(number))
            } else {
                try flush()
                letter = String(token)
                numbers = []
            }
        }
        try flush()
        guard let first = commands.first else { throw BodyMapPathError.empty }
        guard case .move = first else { throw BodyMapPathError.mustStartWithMove }
        self.commands = commands
    }

    /// Smallest rectangle around every end point and control point. The curve lies inside it.
    public var bounds: CGRect {
        let points = commands.flatMap { command -> [CGPoint] in
            switch command {
            case .move(let point): [point]
            case .cubic(let control1, let control2, let end): [control1, control2, end]
            case .close: []
            }
        }
        guard let first = points.first else { return .null }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { rect, point in
            rect.union(CGRect(origin: point, size: .zero))
        }
    }
}
