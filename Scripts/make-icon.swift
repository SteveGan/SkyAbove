#!/usr/bin/env swift
// Run "swift Scripts/make-icon.swift" to rebuild the app icon and menu bar template.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

private let space = CGColorSpace(name: CGColorSpace.sRGB)!
private let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

// Draw the right half from nose to tail, then return along its reflection.
// A single closed path keeps the outline continuous across the centerline.
private func airplane() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0, y: 139))
    var returning: [() -> Void] = []
    func mirror(_ point: CGPoint) -> CGPoint { CGPoint(x: -point.x, y: point.y) }
    func line(_ x: CGFloat, _ y: CGFloat) {
        let opposite = mirror(path.currentPoint)
        path.addLine(to: CGPoint(x: x, y: y))
        returning.append { path.addLine(to: opposite) }
    }
    func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        let opposite = mirror(path.currentPoint)
        let first = CGPoint(x: x1, y: y1)
        let second = CGPoint(x: x2, y: y2)
        path.addCurve(to: CGPoint(x: x, y: y), control1: first, control2: second)
        returning.append { path.addCurve(to: opposite, control1: mirror(second), control2: mirror(first)) }
    }

    curve(25, 139, 47, 180, 47, 236)
    line(47, 357)
    curve(47, 364, 49, 368, 56, 372)
    line(325, 534)
    curve(338, 542, 343, 553, 343, 567)
    line(343, 593)
    curve(343, 604, 337, 608, 326, 605)
    line(56, 524)
    curve(50, 522, 46, 525, 46, 533)
    curve(45, 601, 40, 679, 32, 731)
    curve(31, 737, 33, 741, 39, 745)
    line(108, 793)
    curve(116, 799, 119, 805, 119, 815)
    line(119, 836)
    curve(119, 845, 114, 849, 105, 846)
    line(28, 825)
    curve(23, 824, 21, 826, 20, 831)
    curve(15, 853, 10, 868, 0, 868)
    for append in returning.reversed() { append() }
    path.closeSubpath()
    return path
}

private func menuBarTemplate(_ plane: CGPath, to url: URL) throws {
    var page = CGRect(x: 0, y: 0, width: 18, height: 18)
    guard let ctx = CGContext(url as CFURL, mediaBox: &page, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    ctx.beginPDFPage(nil)
    let bounds = plane.boundingBoxOfPath
    let stroke: CGFloat = 1.1
    let scale = (page.height - 2 * stroke - 0.5) / bounds.height
    ctx.translateBy(x: page.midX, y: page.midY)
    ctx.scaleBy(x: scale, y: -scale)
    ctx.translateBy(x: -bounds.midX, y: -bounds.midY)
    // Stroke only outside the silhouette so the narrow fuselage stays hollow at 1x.
    ctx.addRect(bounds.insetBy(dx: -100, dy: -100))
    ctx.addPath(plane)
    ctx.clip(using: .evenOdd)
    ctx.setLineWidth(2 * stroke / scale)
    ctx.setLineJoin(.round)
    ctx.addPath(plane)
    ctx.strokePath()
    ctx.endPDFPage()
    ctx.closePDF()
}

private func artwork(_ plane: CGPath, pixels: Int) -> CGImage {
    // Supersample each size separately, preserving fine edges down to 16 pixels.
    let samples = 4
    let size = pixels * samples
    let format = CGImageAlphaInfo.premultipliedLast.rawValue
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: size * 4, space: space, bitmapInfo: format)!
    ctx.translateBy(x: 0, y: CGFloat(size))
    let scale = CGFloat(size) / 1024
    ctx.scaleBy(x: scale, y: -scale)

    // Four continuously curved corners with the standard 100-unit clear margin.
    let plate = CGMutablePath()
    plate.move(to: CGPoint(x: 924, y: 512))
    for i in 0..<4 {
        let t = CGAffineTransform(translationX: 512, y: 512).rotated(by: CGFloat(i) * .pi / 2)
        plate.addLine(to: CGPoint(x: 412, y: 120), transform: t)
        plate.addCurve(to: CGPoint(x: 352, y: 352), control1: CGPoint(x: 412, y: 255),
                       control2: CGPoint(x: 404, y: 300), transform: t)
        plate.addCurve(to: CGPoint(x: 120, y: 412), control1: CGPoint(x: 300, y: 404),
                       control2: CGPoint(x: 255, y: 412), transform: t)
        plate.addLine(to: CGPoint(x: 0, y: 412), transform: t)
    }
    plate.closeSubpath()
    ctx.addPath(plate)
    ctx.clip()
    ctx.translateBy(x: 100, y: 100)
    ctx.scaleBy(x: 824.0 / 1024, y: 824.0 / 1024)
    ctx.setFillColor(CGColor(srgbRed: 0, green: 149.0 / 255, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: -2, y: -2, width: 1028, height: 1028))

    ctx.translateBy(x: 512, y: 4)
    ctx.addPath(plane)
    ctx.clip()
    let tint = CGColor(srgbRed: 216.0 / 255, green: 242.0 / 255, blue: 1, alpha: 1)
    let gradient = CGGradient(colorsSpace: space, colors: [white, white, tint] as CFArray,
                              locations: [0, 0.44, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 139), end: CGPoint(x: 0, y: 874),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.setStrokeColor(white)
    ctx.setLineWidth(6)
    ctx.addPath(plane)
    ctx.strokePath()

    // Reflect the averaged pixels so antialiasing is identical on both sides.
    let out = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                        bytesPerRow: pixels * 4, space: space, bitmapInfo: format)!
    let source = ctx.data!.assumingMemoryBound(to: UInt8.self)
    let target = out.data!.assumingMemoryBound(to: UInt8.self)
    let count = samples * samples
    for y in 0..<pixels {
        for x in 0..<(pixels / 2) {
            for channel in 0..<4 {
                var total = 0
                for row in 0..<samples {
                    let start = ((y * samples + row) * size + x * samples) * 4 + channel
                    for column in 0..<samples { total += Int(source[start + 4 * column]) }
                }
                let value = UInt8((total + count / 2) / count)
                target[(y * pixels + x) * 4 + channel] = value
                target[(y * pixels + pixels - 1 - x) * 4 + channel] = value
            }
        }
    }
    return out.makeImage()!
}

private func build() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let output = root.appending(path: "Packaging/SkyAbove.icns")
    let plane = airplane()
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appending(path: "\(UUID()).iconset")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    for points in [16, 32, 128, 256, 512] {
        for scale in 1...2 {
            let suffix = scale == 1 ? "" : "@2x"
            let file = folder.appending(path: "icon_\(points)x\(points)\(suffix).png")
            guard let png = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(png, artwork(plane, pixels: points * scale), nil)
            guard CGImageDestinationFinalize(png) else { throw CocoaError(.fileWriteUnknown) }
        }
    }
    let task = Process()
    task.executableURL = URL(filePath: "/usr/bin/iconutil")
    task.arguments = ["-c", "icns", "-o", output.path, folder.path]
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    try menuBarTemplate(plane, to: root.appending(path: "Sources/SkyAbove/Resources/MenuBarPlane.pdf"))
}

try build()
