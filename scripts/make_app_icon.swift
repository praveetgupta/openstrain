// Draws the placeholder app icon (two rings on a dark background) as a 1024×1024 opaque PNG.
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
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else {
    FileHandle.standardError.write(Data("could not create a bitmap context\n".utf8))
    exit(1)
}

context.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))

func ring(radius: CGFloat, width: CGFloat, fraction: CGFloat, color: CGColor) {
    let center = CGPoint(x: size / 2, y: size / 2)
    context.setLineWidth(width)
    context.setLineCap(.round)
    // Track.
    context.setStrokeColor(color.copy(alpha: 0.18) ?? color)
    context.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
    context.strokePath()
    // Progress, starting at 12 o'clock and running clockwise.
    context.setStrokeColor(color)
    let start = CGFloat.pi / 2
    context.addArc(center: center, radius: radius, startAngle: start, endAngle: start - 2 * .pi * fraction, clockwise: true)
    context.strokePath()
}

ring(radius: 330, width: 92, fraction: 0.72, color: CGColor(red: 0.18, green: 0.80, blue: 0.42, alpha: 1))
ring(radius: 200, width: 92, fraction: 0.55, color: CGColor(red: 0.25, green: 0.62, blue: 1.0, alpha: 1))

let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let image = context.makeImage(),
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
