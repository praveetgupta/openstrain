import SwiftUI

/// Draws body-map outlines scaled to fit the available space, centred, keeping the aspect ratio.
struct BodyMapShape: Shape {
    let paths: [BodyMapPath]
    let viewBox: CGSize

    func path(in rect: CGRect) -> Path {
        var result = Path()
        for outline in paths {
            for command in outline.commands {
                switch command {
                case .move(let point): result.move(to: point)
                case .cubic(let control1, let control2, let end):
                    result.addCurve(to: end, control1: control1, control2: control2)
                case .close: result.closeSubpath()
                }
            }
        }
        return result.applying(BodyMapGeometry.fitTransform(viewBox: viewBox, in: rect))
    }
}

public enum BodyMapGeometry {
    /// Maps view-box coordinates into `rect`: uniform scale, centred.
    public static func fitTransform(viewBox: CGSize, in rect: CGRect) -> CGAffineTransform {
        guard viewBox.width > 0, viewBox.height > 0 else { return .identity }
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        let offsetX = rect.minX + (rect.width - viewBox.width * scale) / 2
        let offsetY = rect.minY + (rect.height - viewBox.height * scale) / 2
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offsetX, ty: offsetY)
    }
}
