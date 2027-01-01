//
//  CairoDrawing.swift
//  SilicaCoreGraphicsABI
//
//  Created by Alsey Coleman Miller on 12/31/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

// What contexts draw with where there is Cairo: Silica's Cairo renderer.
// Onyx2DDrawing.swift has the same for where there isn't.
#if !canImport(Darwin) && (!SWIFT_PACKAGE || CoreGraphicsCairo) && canImport(Cairo)

import Cairo
import CCairo
import CFreeType
import CSilicaCoreGraphics
import Silica
import SilicaCairo

#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#endif

// MARK: - Surfaces

internal typealias BitmapRenderer = CairoRenderer

/// The bitmap info of a bitmap in Cairo's own layout, which a Cairo surface
/// draws into directly.
internal let nativeBitmapInfo: UInt32 = 1.littleEndian == 1
    ? CGBitmapInfo(kCGImageAlphaPremultipliedFirst) | CGBitmapInfo(kCGBitmapByteOrder32Little)
    : CGBitmapInfo(kCGImageAlphaPremultipliedFirst)

/// The Cairo surface a bitmap context draws into, and its renderer.
internal final class DrawingSurface {

    let image: Cairo.Surface.Image
    let renderer: CairoRenderer
    /// Whether it draws into the context's memory itself.
    let isDirect: Bool
    private let height: Int

    init?(width: Int, height: Int, bytesPerRow: Int, format: PixelFormat, data: UnsafeMutableRawPointer) {
        let direct = format.isCairoNative && bytesPerRow == width * 4
        let image: Cairo.Surface.Image
        do {
            if direct {
                image = try Cairo.Surface.Image(mutableBytes: data.assumingMemoryBound(to: UInt8.self),
                                                format: format.alpha == .skip ? .rgb24 : .argb32,
                                                width: width, height: height, stride: bytesPerRow)
            } else {
                image = try Cairo.Surface.Image(format: .argb32, width: width, height: height)
            }
        } catch {
            return nil
        }
        guard let renderer = try? CairoRenderer(surface: image, size: Silica.Size(width: Double(width), height: Double(height)))
            else { return nil }
        self.image = image
        self.renderer = renderer
        self.isDirect = direct
        self.height = height
    }

    func flush() {
        image.flush()
    }

    /// The rows painted since the last time: Cairo doesn't say, so all of them.
    func takePaintedRows() -> Range<Int>? { 0 ..< height }

    /// Runs `body` with the pixels and the bytes in a row of them.
    func withPixels(changing: Bool, _ body: (UnsafeMutableRawPointer, Int) -> Void) {
        image.flush()
        let stride = image.stride
        _ = image.withUnsafeMutableBytes { body(UnsafeMutableRawPointer($0), stride) }
        if changing { image.markDirty() }
    }

    /// Writes premultiplied red, green, blue and alpha as the surface has them: 0xAARRGGBB.
    static func store(_ pixel: (UInt8, UInt8, UInt8, UInt8), to target: UnsafeMutableRawPointer) {
        let word = UInt32(pixel.3) << 24 | UInt32(pixel.0) << 16 | UInt32(pixel.1) << 8 | UInt32(pixel.2)
        target.storeBytes(of: word, as: UInt32.self)
    }

    static func load(_ source: UnsafeRawPointer) -> (UInt8, UInt8, UInt8, UInt8) {
        let word = source.load(as: UInt32.self)
        return (UInt8(truncatingIfNeeded: word >> 16), UInt8(truncatingIfNeeded: word >> 8),
                UInt8(truncatingIfNeeded: word), UInt8(truncatingIfNeeded: word >> 24))
    }
}

private extension PixelFormat {

    /// Whether this is Cairo's own layout: premultiplied (or skipped) alpha
    /// and color in a 32-bit word of the host's byte order, 0xAARRGGBB.
    var isCairoNative: Bool {
        guard alpha == .premultiplied || alpha == .skip,
              case let .rgb(red, green, blue, alpha?) = layout else { return false }
        let native = 1.littleEndian == 1 ? (red: 2, green: 1, blue: 0, alpha: 3) : (red: 1, green: 2, blue: 3, alpha: 0)
        return red == native.red && green == native.green && blue == native.blue && alpha == native.alpha
    }
}

// MARK: - Sources

/// A Cairo surface of premultiplied RGBA pixels, rows from the top.
private func makeSurface(rgba image: Silica.Image) -> Cairo.Surface.Image? {
    guard image.width > 0, image.height > 0,
          let surface = try? Cairo.Surface.Image(format: .argb32, width: image.width, height: image.height) else { return nil }
    let stride = surface.stride
    image.data.withUnsafeBytes { source in
        _ = surface.withUnsafeMutableBytes { pixels in
            for y in 0 ..< image.height {
                let row = UnsafeMutableRawPointer(pixels + y * stride)
                for x in 0 ..< image.width {
                    let offset = y * image.bytesPerRow + x * 4
                    let word = UInt32(source[offset + 3]) << 24 | UInt32(source[offset]) << 16
                        | UInt32(source[offset + 1]) << 8 | UInt32(source[offset + 2])
                    row.storeBytes(of: word, toByteOffset: x * 4, as: UInt32.self)
                }
            }
        }
    }
    surface.markDirty()
    return surface
}

/// A Cairo source repeating a tile: the tile's pixels lie in device space by
/// `tileToDevice`, from its top left.
internal func repeating(_ tile: Silica.Image, tileToDevice: Silica.AffineTransform) -> CairoRenderer.Source? {
    guard let deviceToTile = tileToDevice.invertedIfPossible(), let surface = makeSurface(rgba: tile) else { return nil }
    let pattern = Cairo.Pattern(surface: surface)
    pattern.extend = .repeat
    return CairoRenderer.Source(pattern: pattern, deviceMatrix: deviceToTile.toCairo())
}

extension CairoRenderer {

    /// Draws a bitmap in a rectangle, from its top left.
    func draw(_ storage: BitmapStorage, in rect: Silica.Rect) {
        draw(surface: storage.surface.image, width: storage.width, height: storage.height, in: rect)
    }

    /// Clips to how much of each pixel a mask lets through, filling a rectangle from its top left.
    func clip(toCoverageOf mask: ImageObject, in rect: Silica.Rect) {
        guard let surface = mask.maskSurface() else { return }
        clip(toMask: surface, width: mask.width, height: mask.height, in: rect)
    }
}

private extension ImageObject {

    /// The coverage as a Cairo alpha surface, to clip to.
    func maskSurface() -> Cairo.Surface.Image? {
        guard let surface = try? Cairo.Surface.Image(format: .a8, width: width, height: height) else { return nil }
        let stride = surface.stride
        let coverage = self.coverage
        _ = surface.withUnsafeMutableBytes { pixels in
            for y in 0 ..< height {
                for x in 0 ..< width {
                    pixels[y * stride + x] = coverage[y * width + x]
                }
            }
        }
        surface.markDirty()
        return surface
    }
}

// MARK: - Fonts

/// What a `CGFontRef` points to: a FreeType face, through Cairo.
internal final class FontObject {

    let face: CairoFontHandle

    /// The temporary file a font made from bytes was loaded from.
    private let temporaryFile: String?

    init(face: CairoFontHandle, temporaryFile: String? = nil) {
        self.face = face
        self.temporaryFile = temporaryFile
    }

    deinit {
        if let temporaryFile {
            unlink(temporaryFile)
        }
    }

    private var scaledFont: Cairo.ScaledFont { face.scaledFont }

    var postScriptName: String? { scaledFont.postScriptName }

    var fullName: String { scaledFont.fullName }

    var unitsPerEm: Int { scaledFont.unitsPerEm }

    var glyphCount: Int { scaledFont.glyphCount }

    var ascent: Int { withFace { Int($0.pointee.ascender) } }

    /// Negative, below the baseline.
    var descent: Int { withFace { Int($0.pointee.descender) } }

    var leading: Int { withFace { Int($0.pointee.height) - Int($0.pointee.ascender) + Int($0.pointee.descender) } }

    var capHeight: Int {
        let height = Int(scaledFont.capHeight)
        return height != 0 ? height : top(of: "H")
    }

    var xHeight: Int {
        let height = Int(scaledFont.xHeight)
        return height != 0 ? height : top(of: "x")
    }

    var italicAngle: Double { Double(scaledFont.italicAngle) }

    var box: Silica.Rect {
        let box = scaledFont.fontBBox
        return Silica.Rect(x: Double(box.x), y: Double(box.y), width: Double(box.width), height: Double(box.height))
    }

    func boxes(of glyphs: [Glyph]) -> [Silica.Rect] {
        scaledFont.boundingBoxes(for: glyphs).map {
            Silica.Rect(x: Double($0.x), y: Double($0.y), width: Double($0.width), height: Double($0.height))
        }
    }

    func advances(of glyphs: [Glyph]) -> [Int] { scaledFont.advances(for: glyphs).map { Int($0) } }

    func glyph(named name: String) -> Glyph { scaledFont[name] }

    func name(of glyph: Glyph) -> String? { scaledFont[glyph] }

    /// The bytes of a table, or nil without it.
    func table(_ tag: UInt32) -> [UInt8]? {
        withFace { face in
            var length: FT_ULong = 0
            guard FT_Load_Sfnt_Table(face, FT_ULong(tag), 0, nil, &length) == 0, length > 0 else { return nil }
            var bytes = [UInt8](repeating: 0, count: Int(length))
            guard FT_Load_Sfnt_Table(face, FT_ULong(tag), 0, &bytes, &length) == 0 else { return nil }
            return bytes
        }
    }

    /// A font by name, or nil without one of that name.
    static func make(named name: String) -> FontObject? {
        CairoFontHandle(named: name).map { FontObject(face: $0) }
    }

    /// The top of a character's glyph, in font units: for metrics an older
    /// font's tables don't have.
    private func top(of character: Unicode.Scalar) -> Int {
        let glyph = scaledFont[UInt(character.value)]
        guard glyph != 0, let box = scaledFont.boundingBoxes(for: [glyph]).first else { return 0 }
        return box.y + box.height
    }

    /// Runs `body` with the FreeType face, locked.
    private func withFace<T>(_ body: (FT_Face) -> T) -> T {
        scaledFont.withUnsafePointer { scaled in
            let ftFace = cairo_ft_scaled_font_lock_face(scaled)!
            defer { cairo_ft_scaled_font_unlock_face(scaled) }
            return body(ftFace)
        }
    }

    /// A font from a font file's bytes, loaded from a temporary file.
    static func make(bytes: [UInt8]) -> FontObject? {
        var template = Array("/tmp/silica-font-XXXXXX".utf8CString)
        let descriptor = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard descriptor >= 0 else { return nil }
        let path = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        let written = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress!, $0.count) }
        close(descriptor)
        guard written == bytes.count, let face = CairoFontHandle(file: path) else {
            unlink(path)
            return nil
        }
        return FontObject(face: face, temporaryFile: path)
    }
}

/// Silica's fonts by name come from the default backend: Cairo's, here.
internal func registerDefaultBackend() {
    if SilicaBackend.default == nil {
        CairoBackend.register()
    }
}

// MARK: - PNG

/// The bytes a PNG is read from, as Cairo reads them.
private final class PNGReader {

    let bytes: [UInt8]
    var offset = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }
}

/// A PNG's pixels: RGBA, not premultiplied, and whether it has no alpha.
internal func decodePNG(_ bytes: [UInt8]) -> (width: Int, height: Int, data: [UInt8], isOpaque: Bool)? {
    let reader = PNGReader(bytes: bytes)
    let surface = withExtendedLifetime(reader) {
        cairo_image_surface_create_from_png_stream({ closure, data, length in
            let reader = Unmanaged<PNGReader>.fromOpaque(closure!).takeUnretainedValue()
            let count = Int(length)
            guard let data, reader.offset + count <= reader.bytes.count else { return CAIRO_STATUS_READ_ERROR }
            reader.bytes.withUnsafeBufferPointer { bytes in
                data.update(from: bytes.baseAddress! + reader.offset, count: count)
            }
            reader.offset += count
            return CAIRO_STATUS_SUCCESS
        }, Unmanaged.passUnretained(reader).toOpaque())
    }
    guard let surface else { return nil }
    defer { cairo_surface_destroy(surface) }
    let cairoFormat = cairo_image_surface_get_format(surface)
    guard cairo_surface_status(surface) == CAIRO_STATUS_SUCCESS,
          cairoFormat == CAIRO_FORMAT_ARGB32 || cairoFormat == CAIRO_FORMAT_RGB24 else { return nil }
    cairo_surface_flush(surface)
    let width = Int(cairo_image_surface_get_width(surface)), height = Int(cairo_image_surface_get_height(surface))
    let stride = Int(cairo_image_surface_get_stride(surface))
    guard width > 0, height > 0, let pixels = cairo_image_surface_get_data(surface) else { return nil }
    let opaque = cairoFormat == CAIRO_FORMAT_RGB24
    var data = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0 ..< height {
        let row = UnsafeRawPointer(pixels + y * stride)
        for x in 0 ..< width {
            let word = row.load(fromByteOffset: x * 4, as: UInt32.self)
            let alpha = opaque ? 255 : UInt8(truncatingIfNeeded: word >> 24)
            let offset = (y * width + x) * 4
            data[offset] = UInt8(truncatingIfNeeded: word >> 16)
            data[offset + 1] = UInt8(truncatingIfNeeded: word >> 8)
            data[offset + 2] = UInt8(truncatingIfNeeded: word)
            data[offset + 3] = alpha
            if opaque == false {
                for component in offset ..< offset + 3 {
                    data[component] = unpremultiply(data[component], alpha)
                }
            }
        }
    }
    return (width, height, data, opaque)
}

#endif
