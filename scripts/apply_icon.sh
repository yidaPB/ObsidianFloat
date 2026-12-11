#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <path-to-downloaded-icon-image>" >&2
  exit 1
fi

SRC_IMG="$1"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_PNG="$ROOT_DIR/Resources/AppIcon.png"

/usr/bin/swift - "$SRC_IMG" "$OUT_PNG" << 'SWIFT'
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs("Missing arguments\n", stderr)
    exit(1)
}

let inputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let outputURL = URL(fileURLWithPath: CommandLine.arguments[2])

guard let nsImage = NSImage(contentsOf: inputURL),
      let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to load image: \(inputURL.path)\n", stderr)
    exit(1)
}

let width = cgImage.width
let height = cgImage.height

// Render into RGBA bitmap to detect the dark squircle bounding box (ignoring white outer margin)
let bytesPerPixel = 4
let bytesPerRow = width * bytesPerPixel
var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: &pixels,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}
ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

var minX = width, maxX = 0, minY = height, maxY = 0
for y in 0..<height {
    for x in 0..<width {
        let idx = y * bytesPerRow + x * bytesPerPixel
        let r = Int(pixels[idx])
        let g = Int(pixels[idx + 1])
        let b = Int(pixels[idx + 2])
        let a = Int(pixels[idx + 3])
        // Detect dark metallic outer bezel pixels (strictly excluding outer light-gray shadow)
        if a > 200 && r < 100 && g < 100 && b < 100 {
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
    }
}

let cropRect: CGRect
if maxX > minX && maxY > minY {
    let boxW = maxX - minX + 1
    let boxH = maxY - minY + 1
    let side = min(boxW, boxH)
    let cx = Double(minX + maxX) / 2.0
    let cy = Double(minY + maxY) / 2.0
    // Slight inset to guarantee zero light-gray halo along the outer bezel
    let insetSide = max(16.0, Double(side) - 12.0)
    cropRect = CGRect(
        x: max(0, cx - insetSide / 2.0),
        y: max(0, cy - insetSide / 2.0),
        width: min(Double(width), insetSide),
        height: min(Double(height), insetSide)
    ).integral
} else {
    cropRect = CGRect(x: 0, y: 0, width: width, height: height)
}

guard let cropped = cgImage.cropping(to: cropRect) else {
    fputs("Failed to crop image\n", stderr)
    exit(1)
}

// Render onto 1024x1024 transparent canvas with standard macOS HIG icon margin (824x824 squircle + subtle shadow)
let canvasSize = 1024
let margin: CGFloat = 100
let iconRect = CGRect(x: margin, y: margin, width: CGFloat(canvasSize) - margin * 2, height: CGFloat(canvasSize) - margin * 2)
let cornerRadius: CGFloat = iconRect.width * 0.225

guard let outCtx = CGContext(
    data: nil,
    width: canvasSize,
    height: canvasSize,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create output context\n", stderr)
    exit(1)
}

outCtx.interpolationQuality = .high
let squirclePath = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Subtle macOS Dock drop shadow
outCtx.saveGState()
outCtx.setShadow(offset: CGSize(width: 0, height: -18), blur: 32, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34))
outCtx.addPath(squirclePath)
outCtx.setFillColor(CGColor(red: 0.08, green: 0.07, blue: 0.11, alpha: 1.0))
outCtx.fillPath()
outCtx.restoreGState()

// Clip to squircle and draw cropped icon
outCtx.saveGState()
outCtx.addPath(squirclePath)
outCtx.clip()
outCtx.draw(cropped, in: iconRect)
outCtx.restoreGState()

guard let finalCG = outCtx.makeImage() else {
    fputs("Failed to finalize image\n", stderr)
    exit(1)
}

let rep = NSBitmapImageRep(cgImage: finalCG)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

try pngData.write(to: outputURL)
print("Saved transparent macOS icon: \(outputURL.path) (\(pngData.count) bytes)")
SWIFT

"$ROOT_DIR/scripts/make_icns.sh" "$OUT_PNG"
"$ROOT_DIR/scripts/package_release.sh"
