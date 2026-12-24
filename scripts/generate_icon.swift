#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Resources/AppIcon_1024.png"

let size: CGFloat = 1024
let width = Int(size)
let height = Int(size)

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Failed to create CGContext")
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
}

// macOS HIG icon grid inset (824x824 centered in 1024x1024)
let inset: CGFloat = 100
let iconRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let cornerRadius: CGFloat = 186
let squircle = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Outer ambient drop shadow (subtle, matching dark Dock icons)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: color(0, 0, 0, 0.45))
ctx.addPath(squircle)
ctx.setFillColor(color(0.05, 0.055, 0.065, 1.0))
ctx.fillPath()
ctx.restoreGState()

// Clip to squircle for all interior layers
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()

// 1. Deep dark graphite glass background (top-lit, matching macOS Dark Dock)
let bgColors = [
    color(0.042, 0.045, 0.052, 1.0), // bottom: obsidian black
    color(0.072, 0.076, 0.086, 1.0), // mid: deep graphite
    color(0.118, 0.123, 0.138, 1.0)  // top: soft charcoal glass
] as CFArray
let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.56, 1.0])!
ctx.drawLinearGradient(
    bgGradient,
    start: CGPoint(x: iconRect.midX, y: iconRect.minY),
    end: CGPoint(x: iconRect.midX, y: iconRect.maxY),
    options: []
)

// 2. Subtle top-center cool silver glass reflection (Liquid Glass dome sheen)
let domeColors = [
    color(1.0, 1.0, 1.0, 0.085),
    color(0.90, 0.93, 1.0, 0.025),
    color(1.0, 1.0, 1.0, 0.0)
] as CFArray
let domeGrad = CGGradient(colorsSpace: colorSpace, colors: domeColors, locations: [0.0, 0.45, 1.0])!
ctx.drawRadialGradient(
    domeGrad,
    startCenter: CGPoint(x: iconRect.midX, y: iconRect.maxY - 20),
    startRadius: 0,
    endCenter: CGPoint(x: iconRect.midX, y: iconRect.maxY - 80),
    endRadius: 560,
    options: [.drawsBeforeStartLocation]
)

// 3. Subtle bottom rim bounce
let bottomBounceColors = [
    color(1.0, 1.0, 1.0, 0.035),
    color(1.0, 1.0, 1.0, 0.0)
] as CFArray
let bottomBounce = CGGradient(colorsSpace: colorSpace, colors: bottomBounceColors, locations: [0.0, 1.0])!
ctx.drawRadialGradient(
    bottomBounce,
    startCenter: CGPoint(x: iconRect.midX, y: iconRect.minY),
    startRadius: 0,
    endCenter: CGPoint(x: iconRect.midX, y: iconRect.minY + 40),
    endRadius: 380,
    options: [.drawsBeforeStartLocation]
)

// 4. Crisp directional glass bezel rim (brighter top, subtle sides/bottom)
ctx.saveGState()
let rimRect = iconRect.insetBy(dx: 2.5, dy: 2.5)
let rimPath = CGPath(roundedRect: rimRect, cornerWidth: cornerRadius - 2.5, cornerHeight: cornerRadius - 2.5, transform: nil)
ctx.addPath(rimPath)
ctx.setLineWidth(5.0)
ctx.replacePathWithStrokedPath()
ctx.clip()

let rimColors = [
    color(1.0, 1.0, 1.0, 0.06),
    color(1.0, 1.0, 1.0, 0.11),
    color(1.0, 1.0, 1.0, 0.26)
] as CFArray
let rimGradient = CGGradient(colorsSpace: colorSpace, colors: rimColors, locations: [0.0, 0.55, 1.0])!
ctx.drawLinearGradient(
    rimGradient,
    start: CGPoint(x: iconRect.midX, y: iconRect.minY),
    end: CGPoint(x: iconRect.midX, y: iconRect.maxY),
    options: []
)
ctx.restoreGState()

// 5. Minimalist pure white / silver-glass soundwave (5 bold symmetrical bars, no capsule)
let barHeights: [CGFloat] = [156, 312, 456, 312, 156]
let barWidth: CGFloat = 58
let barSpacing: CGFloat = 44
let totalBarsWidth = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
let startX = (size - totalBarsWidth) / 2

for (i, barH) in barHeights.enumerated() {
    let x = startX + CGFloat(i) * (barWidth + barSpacing)
    let y = (size - barH) / 2
    let rect = CGRect(x: x, y: y, width: barWidth, height: barH)
    let barPath = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)

    // Depth shadow beneath each silver bar
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: color(0, 0, 0, 0.58))
    ctx.addPath(barPath)
    ctx.setFillColor(color(0.92, 0.93, 0.96, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Pure white to cool silver vertical glass fill
    ctx.saveGState()
    ctx.addPath(barPath)
    ctx.clip()

    let isCenter = (i == 2)
    let barColors = [
        color(0.76, 0.78, 0.82, 1.0),
        color(0.92, 0.93, 0.96, 1.0),
        color(1.0, 1.0, 1.0, isCenter ? 1.0 : 0.98)
    ] as CFArray
    let barGradient = CGGradient(colorsSpace: colorSpace, colors: barColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        barGradient,
        start: CGPoint(x: rect.midX, y: rect.minY),
        end: CGPoint(x: rect.midX, y: rect.maxY),
        options: []
    )
    ctx.restoreGState()

    // Crisp micro specular edge on each bar
    ctx.saveGState()
    let innerBar = rect.insetBy(dx: 1.5, dy: 1.5)
    let innerPath = CGPath(roundedRect: innerBar, cornerWidth: innerBar.width / 2, cornerHeight: innerBar.width / 2, transform: nil)
    ctx.addPath(innerPath)
    ctx.setLineWidth(2.5)
    ctx.setStrokeColor(color(1.0, 1.0, 1.0, 0.35))
    ctx.strokePath()
    ctx.restoreGState()
}

ctx.restoreGState() // end squircle clip

guard let cgImage = ctx.makeImage() else {
    fatalError("Failed to create CGImage")
}

let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode PNG")
}

let url = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
try pngData.write(to: url)
print("Generated \(outputPath)")
