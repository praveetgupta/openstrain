// Generates the 1024×1024 opaque OpenStrain app icon (open-source telemetry brackets + R-R pulse wave).
// Usage: swift scripts/make_app_icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make_app_icon.swift <output.png>\n".utf8))
    exit(2)
}

let size = 1024
let width = CGFloat(size)
let height = CGFloat(size)
let center = CGPoint(x: width / 2, y: height / 2)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else {
    FileHandle.standardError.write(Data("could not create a bitmap context\n".utf8))
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

func rgba(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [red, green, blue, alpha])!
}

// 1. Deep matte navy-slate radial backdrop.
let bgColors = [rgba(0.08, 0.13, 0.21), rgba(0.045, 0.068, 0.11), rgba(0.025, 0.036, 0.060)] as CFArray
if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawRadialGradient(
        bgGradient,
        startCenter: center,
        startRadius: 20,
        endCenter: center,
        endRadius: width * 0.72,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}

// 2. Subtle precision telemetry grid lines.
ctx.saveGState()
ctx.setStrokeColor(rgba(0.55, 0.80, 0.96, 0.06))
ctx.setLineWidth(2)
for step in stride(from: 128, through: 896, by: 128) {
    let coord = CGFloat(step)
    ctx.move(to: CGPoint(x: coord, y: 120))
    ctx.addLine(to: CGPoint(x: coord, y: 904))
    ctx.move(to: CGPoint(x: 120, y: coord))
    ctx.addLine(to: CGPoint(x: 904, y: coord))
}
ctx.strokePath()
ctx.restoreGState()

// 3. Sculpted open-source twin frame brackets [  ] (top/bottom open aperture around the pulse).
func strokeRoundedCornerBracket(isLeft: Bool) {
    let path = CGMutablePath()
    let outerX: CGFloat = isLeft ? 168 : 856
    let innerX: CGFloat = isLeft ? 304 : 720
    let topY: CGFloat = 788
    let bottomY: CGFloat = 236
    let corner: CGFloat = 76
    let dir: CGFloat = isLeft ? 1 : -1

    path.move(to: CGPoint(x: innerX, y: topY))
    path.addLine(to: CGPoint(x: outerX + dir * corner, y: topY))
    path.addQuadCurve(to: CGPoint(x: outerX, y: topY - corner), control: CGPoint(x: outerX, y: topY))
    path.addLine(to: CGPoint(x: outerX, y: bottomY + corner))
    path.addQuadCurve(to: CGPoint(x: outerX + dir * corner, y: bottomY), control: CGPoint(x: outerX, y: bottomY))
    path.addLine(to: CGPoint(x: innerX, y: bottomY))

    let stroked = path.copy(strokingWithWidth: 46, lineCap: .round, lineJoin: .round, miterLimit: 10)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 22, color: rgba(0, 0, 0, 0.45))
    ctx.addPath(stroked)
    ctx.setFillColor(rgba(0.84, 0.90, 0.96, 0.92))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(stroked)
    ctx.clip()
    if let grad = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgba(0.95, 0.98, 1.0, 0.96), rgba(0.64, 0.74, 0.86, 0.88)] as CFArray,
        locations: [0, 1]
    ) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: center.x, y: topY + 25),
            end: CGPoint(x: center.x, y: bottomY - 25),
            options: []
        )
    }
    ctx.restoreGState()
}

strokeRoundedCornerBracket(isLeft: true)
strokeRoundedCornerBracket(isLeft: false)

// 4. Crisp glowing R-R / ECG heartbeat pulse wave cutting horizontally through center.
let wavePoints: [CGPoint] = [
    CGPoint(x: 224, y: 512),
    CGPoint(x: 344, y: 512),
    CGPoint(x: 396, y: 444),
    CGPoint(x: 464, y: 742),
    CGPoint(x: 546, y: 294),
    CGPoint(x: 616, y: 590),
    CGPoint(x: 668, y: 512),
    CGPoint(x: 800, y: 512),
]

let wavePath = CGMutablePath()
wavePath.move(to: wavePoints[0])
for point in wavePoints.dropFirst() {
    wavePath.addLine(to: point)
}

let strokedWave = wavePath.copy(strokingWithWidth: 46, lineCap: .round, lineJoin: .round, miterLimit: 10)

// Outer cyan/mint telemetry glow
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 42, color: rgba(0.20, 0.80, 0.96, 0.55))
ctx.addPath(strokedWave)
ctx.setFillColor(rgba(0.22, 0.76, 0.98, 0.55))
ctx.fillPath()
ctx.restoreGState()

// Gradient fill clipped to the pulse wave
ctx.saveGState()
ctx.addPath(strokedWave)
ctx.clip()
if let waveGrad = CGGradient(
    colorsSpace: colorSpace,
    colors: [rgba(0.22, 0.74, 0.98), rgba(0.18, 0.86, 0.76), rgba(0.22, 0.86, 0.52)] as CFArray,
    locations: [0.0, 0.5, 1.0]
) {
    ctx.drawLinearGradient(
        waveGrad,
        start: CGPoint(x: 224, y: 512),
        end: CGPoint(x: 800, y: 512),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}
ctx.restoreGState()

// Bright peak node dot at R-peak
let rPeak = wavePoints[3]
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 20, color: rgba(0.75, 1.0, 0.95, 0.8))
ctx.setFillColor(rgba(0.96, 1.0, 0.99, 0.98))
ctx.fillEllipse(in: CGRect(x: rPeak.x - 16, y: rPeak.y - 16, width: 32, height: 32))
ctx.restoreGState()

let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let image = ctx.makeImage(),
      let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
else {
    FileHandle.standardError.write(Data("could not create the PNG\n".utf8))
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    FileHandle.standardError.write(Data("could not write \(url.path)\n".utf8))
    exit(1)
}
