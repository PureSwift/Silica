//
//  Onyx2DPattern.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/31/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if !SWIFT_PACKAGE || Onyx2D
#if !canImport(Darwin) && canImport(FoundationEssentials)
import struct FoundationEssentials.Data
#elseif canImport(Foundation)
import struct Foundation.Data
#endif
#if canImport(Silica)
import Silica
#endif

/// An image repeated without end across and down, painted in place of a color.
public struct Onyx2DPattern {

    /// The image, premultiplied RGBA.
    private let pixels: [UInt8]

    private let width: Int

    private let height: Int

    private let bytesPerRow: Int

    /// From the renderer's base space to the image's pixels, from its top left.
    private let baseToTile: AffineTransform

    /// An image repeated, its pixels lying in the renderer's base space (the
    /// user space it starts with) by `tileToBase`, whatever the transform is
    /// when it's painted. Nil for an image without pixels, or a transform
    /// that flattens it.
    public init?(_ tile: Image, tileToBase: AffineTransform) {
        guard tile.width > 0, tile.height > 0, let inverse = tileToBase.invertedIfPossible() else { return nil }
        self.pixels = [UInt8](tile.data)
        self.width = tile.width
        self.height = tile.height
        self.bytesPerRow = tile.bytesPerRow
        self.baseToTile = inverse
    }

    /// The color at a point of base space.
    func color(at point: Point, smooth: Bool) -> PixelColor {
        let place = point.applying(baseToTile)
        guard place.x.isFinite, place.y.isFinite, abs(place.x) < 1e15, abs(place.y) < 1e15 else { return .clear }
        guard smooth else { return texel(Self.cell(place.x), Self.cell(place.y)) }
        // Between the centers of the four pixels around it.
        let x = place.x - 0.5, y = place.y - 0.5
        let left = x.rounded(.down), top = y.rounded(.down)
        let across = Float(x - left), down = Float(y - top)
        // Pixels that land on the device's own are copied as they are.
        if across < 1e-4, down < 1e-4 { return texel(left, top) }
        let upper = Self.mix(texel(left, top), texel(left + 1, top), across)
        let lower = Self.mix(texel(left, top + 1), texel(left + 1, top + 1), across)
        return Self.mix(upper, lower, down)
    }

    private static func cell(_ value: Double) -> Double { (value + 1e-9).rounded(.down) }

    private static func mix(_ a: PixelColor, _ b: PixelColor, _ amount: Float) -> PixelColor {
        PixelColor(red: a.red + (b.red - a.red) * amount, green: a.green + (b.green - a.green) * amount,
                   blue: a.blue + (b.blue - a.blue) * amount, alpha: a.alpha + (b.alpha - a.alpha) * amount)
    }

    /// The pixel of a column and row counted on through the repeats.
    private func texel(_ column: Double, _ row: Double) -> PixelColor {
        func wrapped(_ value: Double, _ count: Int) -> Int {
            let rest = value.truncatingRemainder(dividingBy: Double(count))
            return Int(rest < 0 ? rest + Double(count) : rest)
        }
        let offset = wrapped(row, height) * bytesPerRow + wrapped(column, width) * 4
        return PixelColor(red: Float(pixels[offset]) / 255, green: Float(pixels[offset + 1]) / 255,
                          blue: Float(pixels[offset + 2]) / 255, alpha: Float(pixels[offset + 3]) / 255)
    }
}
#endif
