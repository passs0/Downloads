import Foundation
import AppKit

let scriptDir = URL(fileURLWithPath: #file).deletingLastPathComponent().path
let projectDir = URL(fileURLWithPath: scriptDir).deletingLastPathComponent().path
let assetsDir = "\(projectDir)/assets"

func padImageToMacOSGrid(inputPath: String, outputPath: String) {
    guard let rawImg = NSImage(contentsOfFile: inputPath),
          let cgImage = rawImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        fputs("Failed to load \(inputPath)\n", stderr)
        return
    }
    
    let canvasSize: CGFloat = 1024
    let bodySize: CGFloat = 824
    let margin: CGFloat = (canvasSize - bodySize) / 2.0 // 100 px
    
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(canvasSize),
        pixelsHigh: Int(canvasSize),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    
    // Draw macOS native Dock drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -12),
        blur: 24,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.40)
    )
    
    // CoreGraphics origin is bottom-left
    let bodyRect = CGRect(x: margin, y: margin + 8, width: bodySize, height: bodySize)
    ctx.draw(cgImage, in: bodyRect)
    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    
    guard let pngData = rep.representation(using: .png, properties: [:]) else { return }
    try! pngData.write(to: URL(fileURLWithPath: outputPath))
    print("✓ Padded \(inputPath) -> \(outputPath)")
}

// 1. Generate padded macOS master PNGs
padImageToMacOSGrid(inputPath: "\(assetsDir)/icon.png", outputPath: "\(assetsDir)/icon_mac.png")
padImageToMacOSGrid(inputPath: "\(assetsDir)/icon_dark.png", outputPath: "\(assetsDir)/icon_dark_mac.png")
padImageToMacOSGrid(inputPath: "\(assetsDir)/icon_clear.png", outputPath: "\(assetsDir)/icon_clear_mac.png")

// 2. Generate multi-resolution .icns
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func compileIcns(fromMaster: String, toFile: String) {
    let iconsetDir = "/tmp/Conduit_icns.iconset"
    try? FileManager.default.removeItem(atPath: iconsetDir)
    try! FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)
    
    guard let master = NSImage(contentsOfFile: fromMaster) else { return }
    
    for (name, px) in sizes {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.interpolationQuality = .high
        master.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        let data = rep.representation(using: .png, properties: [:])!
        try! data.write(to: URL(fileURLWithPath: "\(iconsetDir)/\(name)"))
    }
    
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    task.arguments = ["-c", "icns", iconsetDir, "-o", toFile]
    try! task.run()
    task.waitUntilExit()
    try? FileManager.default.removeItem(atPath: iconsetDir)
    print("✓ Compiled \(toFile)")
}

// Compile Dark Mode default AppIcon.icns (matching macOS dark system) and Light
compileIcns(fromMaster: "\(assetsDir)/icon_dark_mac.png", toFile: "\(projectDir)/AppIcon.icns")
print("✨ Done generating macOS padded icons!")
