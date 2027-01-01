//
//  Onyx2DDrawing.swift
//  SilicaCoreGraphicsABI
//
//  Created by Alsey Coleman Miller on 12/31/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

// What contexts draw with where there isn't Cairo: Silica's Onyx2D renderer,
// which is all Swift. CairoDrawing.swift has the same for where there is.
#if !canImport(Darwin) && SWIFT_PACKAGE && Onyx2D && !(CoreGraphicsCairo && canImport(Cairo))

import CSilicaCoreGraphics
import Silica
import SilicaOnyx2D
#if canImport(FoundationEssentials)
import struct FoundationEssentials.Data
#else
import struct Foundation.Data
#endif

// MARK: - Surfaces

internal typealias BitmapRenderer = Onyx2DRenderer

/// The bitmap info of a bitmap in the renderer's own layout: red, green, blue
/// and premultiplied alpha.
internal let nativeBitmapInfo: UInt32 = CGBitmapInfo(kCGImageAlphaPremultipliedLast)

/// The renderer a bitmap context draws with, and its pixels.
internal final class DrawingSurface {

    let renderer: Onyx2DRenderer
    /// The renderer's pixels are its own, never the context's memory.
    let isDirect = false
    private let width: Int

    init?(width: Int, height: Int, bytesPerRow: Int, format: PixelFormat, data: UnsafeMutableRawPointer) {
        guard let renderer = Onyx2DRenderer(size: Silica.Size(width: Double(width), height: Double(height)), scale: 1)
            else { return nil }
        self.renderer = renderer
        self.width = width
    }

    func flush() {}

    /// The rows painted since the last time.
    func takePaintedRows() -> Range<Int>? { renderer.takeChangedRows() }

    /// Runs `body` with the pixels and the bytes in a row of them.
    func withPixels(changing: Bool, _ body: (UnsafeMutableRawPointer, Int) -> Void) {
        renderer.withUnsafeMutablePixels { pixels in
            guard let base = pixels.baseAddress else { return }
            body(base, width * 4)
        }
    }

    /// Writes premultiplied red, green, blue and alpha as the surface has them: in that order.
    static func store(_ pixel: (UInt8, UInt8, UInt8, UInt8), to target: UnsafeMutableRawPointer) {
        target.storeBytes(of: pixel.0, as: UInt8.self)
        target.storeBytes(of: pixel.1, toByteOffset: 1, as: UInt8.self)
        target.storeBytes(of: pixel.2, toByteOffset: 2, as: UInt8.self)
        target.storeBytes(of: pixel.3, toByteOffset: 3, as: UInt8.self)
    }

    static func load(_ source: UnsafeRawPointer) -> (UInt8, UInt8, UInt8, UInt8) {
        (source.load(as: UInt8.self), source.load(fromByteOffset: 1, as: UInt8.self),
         source.load(fromByteOffset: 2, as: UInt8.self), source.load(fromByteOffset: 3, as: UInt8.self))
    }
}

// MARK: - Sources

/// A pattern repeating a tile: the tile's pixels lie in device space by
/// `tileToDevice`, from its top left.
internal func repeating(_ tile: Silica.Image, tileToDevice: Silica.AffineTransform) -> Onyx2DPattern? {
    Onyx2DPattern(tile, tileToBase: tileToDevice)
}

extension Onyx2DRenderer {

    func setFillSource(_ source: Onyx2DPattern) { setFillPattern(source) }

    func setStrokeSource(_ source: Onyx2DPattern) { setStrokePattern(source) }

    /// Draws a bitmap in a rectangle, from its top left.
    func draw(_ storage: BitmapStorage, in rect: Silica.Rect) {
        draw(storage.image(), in: rect)
    }

    /// Clips to how much of each pixel a mask lets through, filling a rectangle from its top left.
    func clip(toCoverageOf mask: ImageObject, in rect: Silica.Rect) {
        clip(toMask: mask.coverage, width: mask.width, height: mask.height, in: rect)
    }
}

// MARK: - Fonts

/// What a `CGFontRef` points to: a face read from a font file's bytes.
internal final class FontObject {

    let face: Onyx2DFontFace

    init(face: Onyx2DFontFace) {
        self.face = face
    }

    var postScriptName: String? { face.font.postScriptName }

    var fullName: String { face.fullName }

    var unitsPerEm: Int { face.unitsPerEm }

    var glyphCount: Int { face.font.glyphCount }

    var ascent: Int { face.font.ascent }

    /// Negative, below the baseline.
    var descent: Int { face.font.descent }

    var leading: Int { face.font.lineGap }

    var capHeight: Int { face.capitalTop }

    var xHeight: Int { face.smallTop }

    var italicAngle: Double { face.italicAngle }

    var box: Silica.Rect { face.boundingBox }

    func boxes(of glyphs: [Glyph]) -> [Silica.Rect] { glyphs.map { face.boundingBox(of: $0) } }

    func advances(of glyphs: [Glyph]) -> [Int] { glyphs.map { face.font.advance(of: $0) ?? 0 } }

    func glyph(named name: String) -> Glyph { face.glyph(named: name) }

    func name(of glyph: Glyph) -> String? { face.glyphName(of: glyph) }

    /// The bytes of a table, or nil without it.
    func table(_ tag: UInt32) -> [UInt8]? { face.table(tag) }

    /// A font by name, or nil without one of that name.
    static func make(named name: String) -> FontObject? {
        (Onyx2DBackend.fontFace(named: name) as? Onyx2DFontFace).map { FontObject(face: $0) }
    }

    /// A font from a font file's bytes.
    static func make(bytes: [UInt8]) -> FontObject? {
        Onyx2DFontFace(bytes: bytes).map { FontObject(face: $0) }
    }
}

/// Silica's fonts by name come from the default backend: Onyx2D's, here.
internal func registerDefaultBackend() {
    if SilicaBackend.default == nil {
        Onyx2DBackend.register()
    }
}

// MARK: - PNG

/// A PNG's pixels: RGBA, not premultiplied, and whether it has no alpha.
internal func decodePNG(_ bytes: [UInt8]) -> (width: Int, height: Int, data: [UInt8], isOpaque: Bool)? {
    guard let image = Onyx2DBackend.decodePNG(Data(bytes)), image.width > 0, image.height > 0 else { return nil }
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    image.data.withUnsafeBytes { source in
        for y in 0 ..< image.height {
            for x in 0 ..< image.width {
                let from = y * image.bytesPerRow + x * 4, to = (y * image.width + x) * 4
                let alpha = source[from + 3]
                for component in 0 ..< 3 { data[to + component] = unpremultiply(source[from + component], alpha) }
                data[to + 3] = alpha
            }
        }
    }
    return (image.width, image.height, data, isOpaquePNG(bytes))
}

/// Whether a PNG has neither an alpha channel nor transparent colors.
private func isOpaquePNG(_ bytes: [UInt8]) -> Bool {
    // the color type, in the header chunk
    guard bytes.count > 25, bytes[25] & 4 == 0 else { return false }
    var position = 8
    while position + 12 <= bytes.count {
        let length = bytes[position ..< position + 4].reduce(0) { $0 << 8 | UInt32($1) }
        let type = bytes[position + 4 ..< position + 8]
        if type.elementsEqual("tRNS".utf8) { return false }
        if type.elementsEqual("IDAT".utf8) { return true }
        guard let skip = Int(exactly: length), skip <= bytes.count - position - 12 else { return true }
        position += skip + 12
    }
    return true
}

#endif
