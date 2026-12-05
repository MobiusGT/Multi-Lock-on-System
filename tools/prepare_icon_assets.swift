#!/usr/bin/env swift
// Converts Icon/source/icon-standby.* and Icon/source/icon-active.* (.png/.jpg/.jpeg)
// into clean 1024x1024 lossless 8-bit sRGB RGBA PNGs for Icon Composer bundles,
// and optionally composites a rendered ictool squircle onto a 1024x1024 macOS Dock canvas
// with standard ~10% transparent margin (824x824 body) and subtle Dock drop shadow.

import AppKit
import CoreGraphics
import Foundation

func writeRGBA1024PNG(from sourceURL: URL, to destURL: URL) throws {
    guard let image = NSImage(contentsOf: sourceURL),
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        throw NSError(domain: "IconPrep", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not load image at \(sourceURL.path)"])
    }
    let size = 1024
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: size,
              height: size,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        throw NSError(domain: "IconPrep", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not allocate 1024x1024 RGBA context"])
    }
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let output = ctx.makeImage() else {
        throw NSError(domain: "IconPrep", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to make CGImage"])
    }
    let rep = NSBitmapImageRep(cgImage: output)
    rep.size = NSSize(width: size, height: size)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconPrep", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try pngData.write(to: destURL, options: .atomic)
}

func makeDockCanvas(from squircleURL: URL, to destURL: URL) throws {
    guard let data = try? Data(contentsOf: squircleURL),
          let rep = NSBitmapImageRep(data: data),
          let cgImage = rep.cgImage else {
        throw NSError(domain: "IconPrep", code: 5, userInfo: [NSLocalizedDescriptionKey: "Could not read squircle PNG at \(squircleURL.path)"])
    }
    let canvasSize = 1024
    let bodySize: CGFloat = 824 // Standard macOS Dock squircle body ratio (824 / 1024 = 80.47%, ~9.8% margin per side)
    let inset = (CGFloat(canvasSize) - bodySize) / 2.0

    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: canvasSize,
              height: canvasSize,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        throw NSError(domain: "IconPrep", code: 6, userInfo: [NSLocalizedDescriptionKey: "Could not create Dock canvas context"])
    }
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize))

    // Subtle macOS Dock drop shadow matching Apple's compiled AppIcon.icns framing.
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -12),
        blur: 28,
        color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.32])
    )
    ctx.draw(cgImage, in: CGRect(x: inset, y: inset, width: bodySize, height: bodySize))
    ctx.restoreGState()

    guard let output = ctx.makeImage() else {
        throw NSError(domain: "IconPrep", code: 7, userInfo: [NSLocalizedDescriptionKey: "Failed to create Dock canvas image"])
    }
    let outRep = NSBitmapImageRep(cgImage: output)
    outRep.size = NSSize(width: 512, height: 512) // 1024x1024 @2x logical size for sharp Retina Dock display
    guard let pngData = outRep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconPrep", code: 8, userInfo: [NSLocalizedDescriptionKey: "Failed to encode Dock PNG"])
    }
    try FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try pngData.write(to: destURL, options: .atomic)
}

let args = CommandLine.arguments
guard args.count >= 4 else {
    fputs("Usage:\n  prepare_icon_assets.swift rgba <src> <dst.png>\n  prepare_icon_assets.swift dock <squircle.png> <dst.png>\n", stderr)
    exit(1)
}

do {
    let src = URL(fileURLWithPath: args[2])
    let dst = URL(fileURLWithPath: args[3])
    switch args[1] {
    case "rgba":
        try writeRGBA1024PNG(from: src, to: dst)
    case "dock":
        try makeDockCanvas(from: src, to: dst)
    default:
        fputs("Unknown command: \(args[1])\n", stderr)
        exit(1)
    }
} catch {
    fputs("error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
