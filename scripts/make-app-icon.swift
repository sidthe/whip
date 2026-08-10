#!/usr/bin/env swift

// Renders the Whip app icon into Sources/Resources/Assets.xcassets/AppIcon.appiconset.
//
// The icon is drawn in code rather than checked in as a binary blob so the mark
// stays a single source of truth: change the geometry here and every size is
// regenerated identically. Uses only CoreGraphics, so it runs with the Swift
// toolchain alone — no design tool, no ImageMagick, no rsvg.
//
//   swift scripts/make-app-icon.swift
//
// Brand rules applied (brand/Whip Brand Book.html): full mark, white on primary
// blue, flat — no gradient, no bevel.

import AppKit
import CoreGraphics
import Foundation

let primaryBlue = CGColor(red: 0x1a / 255, green: 0x73 / 255, blue: 0xe8 / 255, alpha: 1)
let white = CGColor(gray: 1, alpha: 1)

/// The lash, in the brand book's 100x100 coordinate space.
let lashPoints: [CGPoint] = [
    CGPoint(x: 14, y: 26), CGPoint(x: 30, y: 78), CGPoint(x: 44, y: 40),
    CGPoint(x: 60, y: 78), CGPoint(x: 74, y: 40), CGPoint(x: 84, y: 28),
]
let ringCentre = CGPoint(x: 90, y: 20)
let ringRadius: CGFloat = 7
let lashWidth: CGFloat = 9
let ringWidth: CGFloat = 8

func drawIcon(size: CGFloat) -> CGImage? {
    guard let context = CGContext(
        data: nil,
        width: Int(size),
        height: Int(size),
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    // Rounded-rect plate. macOS icons are squircles; a 22.3% corner radius is
    // the conventional approximation and reads correctly at every size.
    let plate = CGRect(x: 0, y: 0, width: size, height: size)
    let radius = size * 0.2234
    let path = CGPath(roundedRect: plate, cornerWidth: radius, cornerHeight: radius, transform: nil)
    context.addPath(path)
    context.setFillColor(primaryBlue)
    context.fillPath()

    // The mark sits in the middle 78% of the plate, leaving the clear space the
    // brand book asks for.
    let inset = size * 0.11
    let scale = (size - inset * 2) / 100
    context.translateBy(x: inset, y: inset)
    context.scaleBy(x: scale, y: scale)
    // The brand geometry has y increasing downward; CoreGraphics does not.
    context.translateBy(x: 0, y: 100)
    context.scaleBy(x: 1, y: -1)

    context.setStrokeColor(white)
    context.setLineCap(.round)
    context.setLineJoin(.round)

    context.setLineWidth(lashWidth)
    context.beginPath()
    context.move(to: lashPoints[0])
    for point in lashPoints.dropFirst() { context.addLine(to: point) }
    context.strokePath()

    // Open ring: the icon shows the mark at rest, not a live status.
    context.setLineWidth(ringWidth)
    context.beginPath()
    context.addEllipse(in: CGRect(
        x: ringCentre.x - ringRadius, y: ringCentre.y - ringRadius,
        width: ringRadius * 2, height: ringRadius * 2
    ))
    context.strokePath()

    return context.makeImage()
}

func write(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: image.width, height: image.height)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "Whip", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try data.write(to: url)
}

// macOS asset catalogues want each size at 1x and 2x.
let entries: [(size: Int, scale: Int)] = [
    (16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2),
    (256, 1), (256, 2), (512, 1), (512, 2),
]

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconSet = root.appendingPathComponent("Sources/Resources/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)

var images: [[String: String]] = []
for entry in entries {
    let pixels = entry.size * entry.scale
    let filename = "icon_\(entry.size)x\(entry.size)\(entry.scale == 2 ? "@2x" : "").png"
    guard let image = drawIcon(size: CGFloat(pixels)) else {
        FileHandle.standardError.write(Data("failed to render \(filename)\n".utf8))
        exit(1)
    }
    try write(image, to: iconSet.appendingPathComponent(filename))
    images.append([
        "idiom": "mac",
        "size": "\(entry.size)x\(entry.size)",
        "scale": "\(entry.scale)x",
        "filename": filename,
    ])
    print("wrote \(filename) (\(pixels)px)")
}

let contents: [String: Any] = [
    "images": images,
    "info": ["version": 1, "author": "whip-make-app-icon"],
]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: iconSet.appendingPathComponent("Contents.json"))

let catalogue = iconSet.deletingLastPathComponent().appendingPathComponent("Contents.json")
if !FileManager.default.fileExists(atPath: catalogue.path) {
    let root: [String: Any] = ["info": ["version": 1, "author": "whip-make-app-icon"]]
    try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
        .write(to: catalogue)
}

print("app icon written to \(iconSet.path)")
