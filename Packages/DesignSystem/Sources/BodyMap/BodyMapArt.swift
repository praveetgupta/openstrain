import CoreGraphics
import CoreModels
import Foundation

public enum BodyMapSide: String, CaseIterable, Sendable {
    case front, back

    public var label: String {
        switch self {
        case .front: "Front"
        case .back: "Back"
        }
    }
}

public enum BodyMapArtError: Error, Equatable {
    case resourceMissing
    case unsupportedVersion(Int)
    case invalidViewBox
}

/// The body-map drawing: a silhouette and, per side, the outlines of each muscle.
public struct BodyMapArt: Sendable {
    public static let supportedVersion = 1

    public let viewBox: CGSize
    public let silhouette: [BodyMapPath]
    private let groups: [BodyMapSide: [(muscle: Muscle, paths: [BodyMapPath])]]

    /// Art without any shape. `bundled` falls back to it if the resource cannot be read.
    public static let empty = BodyMapArt(viewBox: CGSize(width: 200, height: 400), silhouette: [], groups: [:])

    /// The art shipped with the app (`Resources/BodyMap/bodymap.json`).
    public static let bundled: BodyMapArt = {
        do {
            guard let url = Bundle.module.url(forResource: "bodymap", withExtension: "json") else {
                throw BodyMapArtError.resourceMissing
            }
            return try BodyMapArt(data: Data(contentsOf: url))
        } catch {
            AppIdentity.logger("bodymap").error("Body map art failed to load: \(String(describing: error))")
            return .empty
        }
    }()

    private init(viewBox: CGSize, silhouette: [BodyMapPath], groups: [BodyMapSide: [(muscle: Muscle, paths: [BodyMapPath])]]) {
        self.viewBox = viewBox
        self.silhouette = silhouette
        self.groups = groups
    }

    public init(data: Data) throws {
        let file = try JSONDecoder().decode(ArtFile.self, from: data)
        guard file.version == Self.supportedVersion else {
            throw BodyMapArtError.unsupportedVersion(file.version)
        }
        guard file.viewBox.count == 4, file.viewBox[2] > 0, file.viewBox[3] > 0 else {
            throw BodyMapArtError.invalidViewBox
        }
        func group(_ entries: [ArtFile.Group]) throws -> [(muscle: Muscle, paths: [BodyMapPath])] {
            try entries.map { entry in (entry.muscle, try entry.paths.map(BodyMapPath.init(svg:))) }
        }
        self.init(
            viewBox: CGSize(width: file.viewBox[2], height: file.viewBox[3]),
            silhouette: try file.silhouette.map(BodyMapPath.init(svg:)),
            groups: [.front: try group(file.front), .back: try group(file.back)]
        )
    }

    /// Muscles drawn on a side, in drawing order.
    public func muscles(on side: BodyMapSide) -> [Muscle] {
        (groups[side] ?? []).map(\.muscle)
    }

    public func paths(for muscle: Muscle, on side: BodyMapSide) -> [BodyMapPath] {
        (groups[side] ?? []).first { $0.muscle == muscle }?.paths ?? []
    }
}

private struct ArtFile: Decodable {
    struct Group: Decodable {
        let muscle: Muscle
        let paths: [String]
    }

    let version: Int
    let viewBox: [Double]
    let silhouette: [String]
    let front: [Group]
    let back: [Group]

    enum CodingKeys: String, CodingKey {
        case version, silhouette, front, back
        case viewBox = "view_box"
    }
}
