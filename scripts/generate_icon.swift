#!/usr/bin/env swift
import AppKit
import Foundation

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let rootDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = rootDir.appendingPathComponent("Resources", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")
let iconsetURL = fileManager.temporaryDirectory
    .appendingPathComponent("Vorkcast-\(UUID().uuidString).iconset", isDirectory: true)

try fileManager.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
try fileManager.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: iconsetURL) }

// Status bar uses SF Symbol "command.square.fill". Palette [.white, .black]
// paints that same mark: black rounded square, white command glyph.
let symbolName = "command.square.fill"
let symbolColors = [NSColor.white, NSColor.black]

func configuredSymbol(pointSize: CGFloat) -> NSImage {
    let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        .applying(NSImage.SymbolConfiguration(paletteColors: symbolColors))
    guard let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Vorkcast")?
        .withSymbolConfiguration(configuration) else {
        fatalError("Missing SF Symbol \(symbolName)")
    }
    image.isTemplate = false
    return image
}

func opaqueSide(of image: NSImage) -> CGFloat {
    let pixels = 1400
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to allocate probe bitmap")
    }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: pixels, height: pixels).fill()
    let origin = NSPoint(
        x: (CGFloat(pixels) - image.size.width) / 2,
        y: (CGFloat(pixels) - image.size.height) / 2
    )
    image.draw(in: NSRect(origin: origin, size: image.size))
    NSGraphicsContext.restoreGraphicsState()

    var minX = pixels
    var minY = pixels
    var maxX = 0
    var maxY = 0
    for y in 0..<pixels {
        for x in 0..<pixels {
            guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.04 else { continue }
            minX = min(minX, x)
            minY = min(minY, y)
            maxX = max(maxX, x)
            maxY = max(maxY, y)
        }
    }
    return CGFloat(max(maxX - minX + 1, maxY - minY + 1))
}

let probePointSize: CGFloat = 800
let probeOpaqueSide = opaqueSide(of: configuredSymbol(pointSize: probePointSize))

func renderIconPNG(pixelSize: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "VorkcastIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    guard let nsContext = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "VorkcastIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsContext
    let ctx = nsContext.cgContext
    let canvas = CGFloat(pixelSize)
    let scale = canvas / 1024.0

    ctx.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Same content box as a standard macOS app icon (824pt inside 1024pt).
    let targetOpaque = 824 * scale
    let pointSize = probePointSize * (targetOpaque / probeOpaqueSide)
    let symbol = configuredSymbol(pointSize: pointSize)
    let symbolRect = NSRect(
        x: (canvas - symbol.size.width) / 2,
        y: (canvas - symbol.size.height) / 2,
        width: symbol.size.width,
        height: symbol.size.height
    )

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18 * scale),
        blur: 32 * scale,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.34).cgColor
    )
    symbol.draw(in: symbolRect)
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "VorkcastIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

let entries: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for entry in entries {
    try renderIconPNG(pixelSize: entry.pixels, to: iconsetURL.appendingPathComponent(entry.name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
    throw NSError(domain: "VorkcastIcon", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "iconutil failed"])
}

print("Generated icon: \(icnsURL.path)")
