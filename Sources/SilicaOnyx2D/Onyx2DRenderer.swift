//
//  Onyx2DRenderer.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/19/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if !SWIFT_PACKAGE || Onyx2D
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#elseif canImport(WASILibc)
import WASILibc
#endif

#if !canImport(Darwin) && canImport(FoundationEssentials)
import struct FoundationEssentials.Data
#elseif canImport(Foundation)
import struct Foundation.Data
#endif
#if canImport(Silica)
import Silica
#endif
#if canImport(SwiftTextFont)
import SwiftTextFont
#endif

/// A renderer that draws into a bitmap in pure Swift, with antialiased fills and
/// strokes, every blend mode, gradients, images, shadows, transparency layers and
/// text from TrueType and OpenType outlines.
///
/// It needs no system graphics library, so it draws the same on every platform.
/// User space has its origin at the top left with y pointing down, as the
/// ``Renderer`` protocol has it. Read the result back with ``makeImage()``.
public final class Onyx2DRenderer: Renderer {

    // MARK: - Properties

    public let size: Size

    /// Pixels per point.
    public let scale: Double

    private let pixelWidth: Int

    private let pixelHeight: Int

    /// The bitmap, then a surface for each transparency layer begun.
    private var surfaces: [Onyx2DSurface]

    private var state = State()

    private var saved: [State] = []

    private var layers: [Layer] = []

    /// The rows of the bitmap painted since they were last asked for.
    private var changedRows: Range<Int>?

    // MARK: - Initialization

    /// A bitmap `size` points across with `scale` pixels per point, or nil for a size with no pixels.
    public init?(size: Size, scale: Double = 1) {
        guard size.width > 0, size.height > 0, scale > 0, scale.isFinite,
              size.width * scale < 65536, size.height * scale < 65536 else { return nil }
        self.size = size
        self.scale = scale
        self.pixelWidth = Int((size.width * scale).rounded(.up))
        self.pixelHeight = Int((size.height * scale).rounded(.up))
        self.surfaces = [Onyx2DSurface(width: pixelWidth, height: pixelHeight)]
        Onyx2DBackend.registerIfNeeded()
    }

    // MARK: - Graphics State

    public func saveState() {
        saved.append(state)
    }

    public func restoreState() {
        guard let previous = saved.popLast() else { return }
        state = previous
    }

    public func concatenate(_ transform: AffineTransform) {
        state.ctm = transform.concatenating(state.ctm)
    }

    public func setAlpha(_ alpha: Double) {
        state.alpha = min(max(alpha, 0), 1)
    }

    public func setBlendMode(_ mode: BlendMode) {
        state.blendMode = mode
    }

    public func setShouldAntialias(_ shouldAntialias: Bool) {
        state.antialias = shouldAntialias
    }

    /// Fills with the color, in place of a fill pattern.
    public func setFillColor(_ color: Color) {
        state.fillColor = color
        state.fillPattern = nil
    }

    /// Strokes with the color, in place of a stroke pattern.
    public func setStrokeColor(_ color: Color) {
        state.strokeColor = color
        state.strokePattern = nil
    }

    public func setStrokeStyle(_ style: StrokeStyle) {
        state.strokeStyle = style
    }

    public func setShadow(_ shadow: Shadow?) {
        state.shadow = shadow
    }

    public func setInterpolationQuality(_ quality: InterpolationQuality) {
        state.interpolation = quality
    }

    // MARK: - Painting

    public func fill(_ path: Path, rule: FillRule) {
        paint(polygons(of: path), evenOdd: rule == .evenOdd, color: state.fillColor, pattern: state.fillPattern)
    }

    public func stroke(_ path: Path) {
        paint(strokePolygons(of: path), evenOdd: false, color: state.strokeColor, pattern: state.strokePattern)
    }

    public func clip(to path: Path, rule: FillRule) {
        let mask = Onyx2DRasterizer.rasterize(polygons(of: path), evenOdd: rule == .evenOdd,
                                              antialias: state.antialias, width: pixelWidth, height: pixelHeight)
        intersectClip(with: mask)
    }

    public func resetClip() {
        state.clip = nil
    }

    public func clear(_ rect: Rect) {
        let mask = Onyx2DRasterizer.rasterize([devicePolygon(of: rect)], evenOdd: false,
                                              antialias: state.antialias, width: pixelWidth, height: pixelHeight)
        let surface = surface
        noteChange(of: mask)
        forEachPixel(of: mask) { x, y, coverage in
            let offset = (y * pixelWidth + x) * 4
            surface.composite(.clear, coverage: coverage, mode: .copy, at: offset)
        }
    }

    public func draw(_ image: Image, in rect: Rect) {
        guard rect.width != 0, rect.height != 0, image.width > 0, image.height > 0,
              let inverse = deviceTransform.invertedIfPossible() else { return }
        let mask = Onyx2DRasterizer.rasterize([devicePolygon(of: rect)], evenOdd: false,
                                              antialias: state.antialias, width: pixelWidth, height: pixelHeight)
        let pixels = [UInt8](image.data)
        let width = image.width, height = image.height, stride = image.bytesPerRow
        let smooth = state.interpolation != .none
        let opacity = Float(state.alpha)
        let color: (Int, Int) -> PixelColor? = { x, y in
            let user = Point(x: Double(x) + 0.5, y: Double(y) + 0.5).applying(inverse)
            let u = (user.x - rect.origin.x) / rect.width
            let v = (user.y - rect.origin.y) / rect.height
            guard u >= 0, u <= 1, v >= 0, v <= 1 else { return nil }
            let fx = u * Double(width), fy = v * Double(height)
            func texel(_ ix: Int, _ iy: Int) -> PixelColor {
                let cx = min(max(ix, 0), width - 1), cy = min(max(iy, 0), height - 1)
                let o = cy * stride + cx * 4
                return PixelColor(red: Float(pixels[o]) / 255, green: Float(pixels[o + 1]) / 255,
                                  blue: Float(pixels[o + 2]) / 255, alpha: Float(pixels[o + 3]) / 255)
            }
            var result: PixelColor
            if smooth {
                let sx = fx - 0.5, sy = fy - 0.5
                let x0 = Int(sx.rounded(.down)), y0 = Int(sy.rounded(.down))
                let tx = Float(sx - Double(x0)), ty = Float(sy - Double(y0))
                let a = texel(x0, y0), b = texel(x0 + 1, y0), c = texel(x0, y0 + 1), d = texel(x0 + 1, y0 + 1)
                func mix(_ p: Float, _ q: Float, _ r: Float, _ s: Float) -> Float {
                    (p * (1 - tx) + q * tx) * (1 - ty) + (r * (1 - tx) + s * tx) * ty
                }
                result = PixelColor(red: mix(a.red, b.red, c.red, d.red), green: mix(a.green, b.green, c.green, d.green),
                                    blue: mix(a.blue, b.blue, c.blue, d.blue), alpha: mix(a.alpha, b.alpha, c.alpha, d.alpha))
            } else {
                result = texel(Int(fx), Int(fy))
            }
            return result.scaled(by: opacity)
        }
        paintShadow(of: mask)
        paintMask(mask, color)
    }

    public func drawLinearGradient(_ gradient: Gradient, start: Point, end: Point, options: GradientOptions) {
        let dx = end.x - start.x, dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return }
        paintGradient(gradient, options: options) { point in
            ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared
        }
    }

    public func drawRadialGradient(_ gradient: Gradient, startCenter: Point, startRadius: Double,
                                   endCenter: Point, endRadius: Double, options: GradientOptions) {
        // The largest t where the circle between the two at t contains the point.
        let cdx = endCenter.x - startCenter.x, cdy = endCenter.y - startCenter.y, dr = endRadius - startRadius
        let a = cdx * cdx + cdy * cdy - dr * dr
        paintGradient(gradient, options: options) { point in
            let px = point.x - startCenter.x, py = point.y - startCenter.y
            let b = px * cdx + py * cdy + startRadius * dr
            let c = px * px + py * py - startRadius * startRadius
            if abs(a) < 1e-12 {
                guard b != 0 else { return nil }
                let t = c / (2 * b)
                return startRadius + t * dr >= 0 ? t : nil
            }
            let discriminant = b * b - a * c
            guard discriminant >= 0 else { return nil }
            let root = discriminant.squareRoot()
            for t in [(b + root) / a, (b - root) / a].sorted(by: >) where startRadius + t * dr >= 0 {
                return t
            }
            return nil
        }
    }

    public func beginTransparencyLayer(in rect: Rect?) {
        layers.append(Layer(alpha: state.alpha, shadow: state.shadow, blendMode: state.blendMode))
        saved.append(state)
        state.alpha = 1
        state.shadow = nil
        state.blendMode = .normal
        if let rect {
            intersectClip(with: Onyx2DRasterizer.rasterize([devicePolygon(of: rect)], evenOdd: false,
                                                           antialias: state.antialias, width: pixelWidth, height: pixelHeight))
        }
        surfaces.append(Onyx2DSurface(width: pixelWidth, height: pixelHeight))
    }

    public func endTransparencyLayer() {
        guard surfaces.count > 1, let layer = layers.popLast(), let previous = saved.popLast() else { return }
        let layerSurface = surfaces.removeLast()
        state = previous
        let destination = surface
        if let shadow = layer.shadow, shadow.color.alpha > 0 {
            var alpha = CoverageMask(originX: 0, originY: 0, width: pixelWidth, height: pixelHeight,
                                     values: [UInt8](repeating: 0, count: pixelWidth * pixelHeight))
            for index in 0 ..< pixelWidth * pixelHeight { alpha.values[index] = layerSurface.data[index * 4 + 3] }
            paintShadow(of: alpha, shadow: shadow, alpha: layer.alpha)
        }
        let opacity = Float(layer.alpha)
        noteChange(rows: 0 ..< pixelHeight)
        for index in 0 ..< pixelWidth * pixelHeight {
            let offset = index * 4
            guard layerSurface.data[offset + 3] > 0 else { continue }
            var coverage: Float = 1
            if let clip = state.clip { coverage = Float(clip[index]) / 255 }
            guard coverage > 0 else { continue }
            destination.composite(layerSurface.pixel(offset).scaled(by: opacity), coverage: coverage,
                                  mode: layer.blendMode, at: offset)
        }
    }

    public func draw(_ glyphs: [Glyph], at positions: [Point], font: Font, textMatrix: AffineTransform, mode: TextDrawingMode) {
        guard let face = font.face as? Onyx2DFontFace, font.size > 0, mode != .invisible else { return }
        let em = Double(face.unitsPerEm)
        let factor = font.size / em
        var polygons: [[Point]] = []
        var elements: [Path.Element] = []
        for (glyph, position) in zip(glyphs, positions) {
            guard let outline = face.outline(of: glyph), !outline.isEmpty else { continue }
            // Font units with y up become points with y down, then the text matrix's linear part, then the position.
            func map(_ p: GlyphOutline.Point) -> Point {
                let x = p.x * factor, y = -p.y * factor
                return Point(x: textMatrix.a * x + textMatrix.c * y + position.x,
                             y: textMatrix.b * x + textMatrix.d * y + position.y)
            }
            for element in outline.elements {
                switch element {
                case .move(let p): elements.append(.move(to: map(p)))
                case .line(let p): elements.append(.line(to: map(p)))
                case .quadCurve(let p, let c): elements.append(.quadCurve(to: map(p), control: map(c)))
                case .curve(let p, let c1, let c2): elements.append(.curve(to: map(p), control1: map(c1), control2: map(c2)))
                case .close: elements.append(.closeSubpath)
                }
            }
        }
        guard !elements.isEmpty else { return }
        let path = Path(elements: elements)
        polygons = self.polygons(of: path)
        switch mode {
        case .fill, .fillClip, .fillStroke, .fillStrokeClip:
            paint(polygons, evenOdd: false, color: state.fillColor, pattern: state.fillPattern)
        default:
            break
        }
        switch mode {
        case .stroke, .strokeClip, .fillStroke, .fillStrokeClip:
            paint(strokePolygons(of: path), evenOdd: false, color: state.strokeColor, pattern: state.strokePattern)
        default:
            break
        }
        switch mode {
        case .fillClip, .strokeClip, .fillStrokeClip, .clip:
            clip(to: path, rule: .winding)
        default:
            break
        }
    }

    // MARK: - Document

    public func beginPage() { }

    public func endPage() { }

    public func finish() throws(SilicaError) { }

    /// Replaces the destination bitmap's premultiplied RGBA pixels in top-to-bottom
    /// order. The byte count must equal the bitmap's width times height times four.
    /// This includes the base bitmap while a transparency layer is active and
    /// does not affect the graphics state or the contents of any active layer.
    @discardableResult
    public func replacePixels(_ pixels: Data) -> Bool {
        guard pixels.count == surfaces[0].data.count else { return false }
        surfaces[0].data = Array(pixels)
        changedRows = 0 ..< pixelHeight
        return true
    }

    /// The rows of the bitmap painted since this was last called, or nil for
    /// none: what a copy of the bitmap kept elsewhere has to catch up with.
    public func takeChangedRows() -> Range<Int>? {
        defer { changedRows = nil }
        return changedRows
    }

    /// The bitmap's premultiplied RGBA pixels, in top-to-bottom rows of four
    /// times its width, to read or change in place. As with
    /// ``replacePixels(_:)``, they're the base bitmap's while a transparency
    /// layer is active.
    public func withUnsafeMutablePixels<T>(_ body: (UnsafeMutableRawBufferPointer) -> T) -> T {
        surfaces[0].data.withUnsafeMutableBytes { body($0) }
    }

    public func makeImage() -> Image? {
        Image(width: pixelWidth, height: pixelHeight, bytesPerRow: pixelWidth * 4,
              data: Data(surfaces[0].data), scale: scale)
    }
}

// MARK: - Patterns and Masks

public extension Onyx2DRenderer {

    /// Fills with a pattern in place of the fill color, until the fill color is set again.
    func setFillPattern(_ pattern: Onyx2DPattern?) {
        state.fillPattern = pattern
    }

    /// Strokes with a pattern in place of the stroke color, until the stroke color is set again.
    func setStrokePattern(_ pattern: Onyx2DPattern?) {
        state.strokePattern = pattern
    }

    /// Paints a pattern over everything within the clip, with the alpha, the blend mode and the shadow.
    func paint(_ pattern: Onyx2DPattern) {
        let all = CoverageMask(originX: 0, originY: 0, width: pixelWidth, height: pixelHeight,
                               values: [UInt8](repeating: 255, count: pixelWidth * pixelHeight))
        paintShadow(of: all)
        paint(pattern, within: all)
    }

    /// Clips what's drawn until the graphics state is restored to a mask of
    /// `width` by `height` bytes, rows from the top, that fills `rect`: a
    /// byte of 255 lets drawing through, and one of 0 hides it, as does
    /// everywhere outside the rectangle.
    func clip(toMask coverage: [UInt8], width: Int, height: Int, in rect: Rect) {
        guard width > 0, height > 0, coverage.count >= width * height, rect.width != 0, rect.height != 0,
              let inverse = deviceTransform.invertedIfPossible() else { return }
        var mask = Onyx2DRasterizer.rasterize([devicePolygon(of: rect)], evenOdd: false,
                                              antialias: state.antialias, width: pixelWidth, height: pixelHeight)
        for row in 0 ..< mask.height {
            for column in 0 ..< mask.width {
                let index = row * mask.width + column
                guard mask.values[index] > 0 else { continue }
                let user = Point(x: Double(mask.originX + column) + 0.5, y: Double(mask.originY + row) + 0.5).applying(inverse)
                let x = Int(((user.x - rect.origin.x) / rect.width * Double(width)).rounded(.down))
                let y = Int(((user.y - rect.origin.y) / rect.height * Double(height)).rounded(.down))
                let value = coverage[min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)]
                mask.values[index] = UInt8((UInt16(mask.values[index]) * UInt16(value) + 127) / 255)
            }
        }
        intersectClip(with: mask)
    }
}

// MARK: - Private

private extension Onyx2DRenderer {

    struct State {
        var ctm: AffineTransform = .identity
        var fillColor: Color = .black
        var strokeColor: Color = .black
        /// Painted in place of the fill color.
        var fillPattern: Onyx2DPattern?
        /// Painted in place of the stroke color.
        var strokePattern: Onyx2DPattern?
        var strokeStyle = StrokeStyle()
        var alpha: Double = 1
        var blendMode: BlendMode = .normal
        var shadow: Shadow?
        var antialias = true
        var interpolation: InterpolationQuality = .default
        /// Coverage of each pixel, or nil for no clip.
        var clip: [UInt8]?
    }

    struct Layer {
        var alpha: Double
        var shadow: Shadow?
        var blendMode: BlendMode
    }

    var surface: Onyx2DSurface { surfaces[surfaces.count - 1] }

    /// From user space to pixels.
    var deviceTransform: AffineTransform {
        state.ctm.concatenating(AffineTransform(scaleX: scale, y: scale))
    }

    /// How much the device transform scales lengths, on average.
    var deviceScale: Double {
        let t = deviceTransform
        let determinant = abs(t.a * t.d - t.b * t.c)
        return determinant > 0 ? determinant.squareRoot() : 1
    }

    func devicePolygon(of rect: Rect) -> [Point] {
        let transform = deviceTransform
        return [Point(x: rect.minX, y: rect.minY), Point(x: rect.maxX, y: rect.minY),
                Point(x: rect.maxX, y: rect.maxY), Point(x: rect.minX, y: rect.maxY)].map { $0.applying(transform) }
    }

    func polygons(of path: Path) -> [[Point]] {
        Onyx2DGeometry.flatten(path.applying(deviceTransform).elements, tolerance: 0.1).map { $0.points }
    }

    func strokePolygons(of path: Path) -> [[Point]] {
        // The pen is shaped in user space, so it transforms with the CTM.
        let style = state.strokeStyle
        let tolerance = 0.1 / max(deviceScale / scale, 1e-6)
        let outline = Onyx2DGeometry.strokePolygons(Onyx2DGeometry.flatten(path.elements, tolerance: tolerance),
                                                    width: style.lineWidth, cap: style.lineCap, join: style.lineJoin,
                                                    miterLimit: style.miterLimit, dash: (style.dashPhase, style.dash))
        let transform = deviceTransform
        return outline.map { $0.map { $0.applying(transform) } }
    }

    func intersectClip(with mask: CoverageMask) {
        var full = [UInt8](repeating: 0, count: pixelWidth * pixelHeight)
        for row in 0 ..< mask.height {
            for column in 0 ..< mask.width {
                let value = mask.values[row * mask.width + column]
                guard value > 0 else { continue }
                let index = (mask.originY + row) * pixelWidth + mask.originX + column
                if let clip = state.clip {
                    full[index] = UInt8((UInt16(value) * UInt16(clip[index]) + 127) / 255)
                } else {
                    full[index] = value
                }
            }
        }
        state.clip = full
    }

    /// Visits each pixel the mask covers within the clip, with its coverage from 0 to 1.
    func forEachPixel(of mask: CoverageMask, _ body: (Int, Int, Float) -> Void) {
        guard !mask.isEmpty else { return }
        for row in 0 ..< mask.height {
            let y = mask.originY + row
            for column in 0 ..< mask.width {
                var value = mask.values[row * mask.width + column]
                guard value > 0 else { continue }
                let x = mask.originX + column
                if let clip = state.clip {
                    let c = clip[y * pixelWidth + x]
                    guard c > 0 else { continue }
                    value = UInt8((UInt16(value) * UInt16(c) + 127) / 255)
                    guard value > 0 else { continue }
                }
                body(x, y, Float(value) / 255)
            }
        }
    }

    /// Composites a color per pixel, where it isn't nil, over what the mask covers.
    func paintMask(_ mask: CoverageMask, _ color: (Int, Int) -> PixelColor?) {
        let surface = surface
        let mode = state.blendMode
        noteChange(of: mask)
        forEachPixel(of: mask) { x, y, coverage in
            guard let source = color(x, y), source.alpha > 0 || mode != .normal else { return }
            surface.composite(source, coverage: coverage, mode: mode, at: (y * pixelWidth + x) * 4)
        }
    }

    func paint(_ polygons: [[Point]], evenOdd: Bool, color: Color, pattern: Onyx2DPattern?) {
        let mask = Onyx2DRasterizer.rasterize(polygons, evenOdd: evenOdd, antialias: state.antialias,
                                              width: pixelWidth, height: pixelHeight)
        guard !mask.isEmpty else { return }
        paintShadow(of: mask)
        if let pattern {
            paint(pattern, within: mask)
        } else {
            let source = PixelColor(color, opacity: state.alpha)
            paintMask(mask) { _, _ in source }
        }
    }

    /// Paints what the mask covers with a pattern.
    func paint(_ pattern: Onyx2DPattern, within mask: CoverageMask) {
        let opacity = Float(state.alpha), scale = self.scale
        let smooth = state.interpolation != .none
        paintMask(mask) { x, y in
            pattern.color(at: Point(x: (Double(x) + 0.5) / scale, y: (Double(y) + 0.5) / scale), smooth: smooth).scaled(by: opacity)
        }
    }

    /// Remembers that the rows a mask covers are about to be painted.
    func noteChange(of mask: CoverageMask) {
        guard !mask.isEmpty else { return }
        noteChange(rows: mask.originY ..< mask.originY + mask.height)
    }

    /// Only the bitmap's own rows count, not a transparency layer's.
    func noteChange(rows: Range<Int>) {
        guard surfaces.count == 1, !rows.isEmpty else { return }
        changedRows = changedRows.map { min($0.lowerBound, rows.lowerBound) ..< max($0.upperBound, rows.upperBound) } ?? rows
    }

    /// The shadow what the mask covers casts, drawn first.
    func paintShadow(of mask: CoverageMask) {
        guard let shadow = state.shadow, shadow.color.alpha > 0 else { return }
        paintShadow(of: mask, shadow: shadow, alpha: state.alpha)
    }

    func paintShadow(of mask: CoverageMask, shadow: Shadow, alpha: Double) {
        guard !mask.isEmpty else { return }
        // The offset is in base space, unaffected by the transform.
        let dx = Int((shadow.offset.width * scale).rounded()), dy = Int((shadow.offset.height * scale).rounded())
        let sigma = max(shadow.blur, 0) * scale / 2
        let spread = Int((sigma * 3).rounded(.up))
        var shifted = mask
        shifted.originX += dx - spread
        shifted.originY += dy - spread
        shifted.width += 2 * spread
        shifted.height += 2 * spread
        shifted.values = [UInt8](repeating: 0, count: shifted.width * shifted.height)
        for row in 0 ..< mask.height {
            for column in 0 ..< mask.width {
                shifted.values[(row + spread) * shifted.width + column + spread] = mask.values[row * mask.width + column]
            }
        }
        if sigma > 0.3 { Self.blur(&shifted, sigma: sigma) }
        // Clip to the surface.
        let x0 = max(0, shifted.originX), y0 = max(0, shifted.originY)
        let x1 = min(pixelWidth, shifted.originX + shifted.width), y1 = min(pixelHeight, shifted.originY + shifted.height)
        guard x0 < x1, y0 < y1 else { return }
        var visible = CoverageMask(originX: x0, originY: y0, width: x1 - x0, height: y1 - y0,
                                   values: [UInt8](repeating: 0, count: (x1 - x0) * (y1 - y0)))
        for y in y0 ..< y1 {
            for x in x0 ..< x1 {
                visible.values[(y - y0) * visible.width + x - x0] = shifted.values[(y - shifted.originY) * shifted.width + x - shifted.originX]
            }
        }
        let source = PixelColor(shadow.color, opacity: alpha)
        paintMask(visible) { _, _ in source }
    }

    /// A gaussian blur, approximated by three box blurs of each direction.
    static func blur(_ mask: inout CoverageMask, sigma: Double) {
        let ideal = (12 * sigma * sigma / 3 + 1).squareRoot()
        var lower = Int(ideal.rounded(.down))
        if lower % 2 == 0 { lower -= 1 }
        lower = max(lower, 1)
        let upper = lower + 2
        let m = Int(((12 * sigma * sigma - Double(3 * lower * lower) - Double(12 * lower) - 3) / Double(-4 * lower - 4)).rounded())
        for pass in 0 ..< 3 {
            let radius = ((pass < m ? lower : upper) - 1) / 2
            guard radius > 0 else { continue }
            boxBlur(&mask, radius: radius, horizontal: true)
            boxBlur(&mask, radius: radius, horizontal: false)
        }
    }

    private static func boxBlur(_ mask: inout CoverageMask, radius: Int, horizontal: Bool) {
        let lines = horizontal ? mask.height : mask.width
        let length = horizontal ? mask.width : mask.height
        let divisor = Float(2 * radius + 1)
        var result = mask.values
        for line in 0 ..< lines {
            func index(_ i: Int) -> Int { horizontal ? line * mask.width + i : i * mask.width + line }
            var sum: Float = 0
            for i in -radius ... radius where i >= 0 && i < length { sum += Float(mask.values[index(i)]) }
            for i in 0 ..< length {
                result[index(i)] = UInt8(min(sum / divisor + 0.5, 255))
                let leaving = i - radius, entering = i + radius + 1
                if leaving >= 0 { sum -= Float(mask.values[index(leaving)]) }
                if entering < length { sum += Float(mask.values[index(entering)]) }
            }
        }
        mask.values = result
    }

    /// Paints every pixel within the clip with the gradient's color at the pixel's `t`, or nothing where
    /// `t` is nil or past an end that isn't extended.
    func paintGradient(_ gradient: Gradient, options: GradientOptions, t: @escaping (Point) -> Double?) {
        guard let first = gradient.stops.first, let last = gradient.stops.last,
              let inverse = deviceTransform.invertedIfPossible() else { return }
        let stops = gradient.stops
        let opacity = state.alpha
        let all = CoverageMask(originX: 0, originY: 0, width: pixelWidth, height: pixelHeight,
                               values: [UInt8](repeating: 255, count: pixelWidth * pixelHeight))
        paintMask(all) { x, y in
            let user = Point(x: Double(x) + 0.5, y: Double(y) + 0.5).applying(inverse)
            guard var value = t(user) else { return nil }
            if value < 0 {
                guard options.contains(.drawsBeforeStartLocation) else { return nil }
                value = 0
            } else if value > 1 {
                guard options.contains(.drawsAfterEndLocation) else { return nil }
                value = 1
            }
            let color: Color
            if value <= first.location {
                color = first.color
            } else if value >= last.location {
                color = last.color
            } else {
                var index = 1
                while stops[index].location < value { index += 1 }
                let a = stops[index - 1], b = stops[index]
                let span = b.location - a.location
                let f = span > 0 ? (value - a.location) / span : 0
                color = Color(red: a.color.red + (b.color.red - a.color.red) * f,
                              green: a.color.green + (b.color.green - a.color.green) * f,
                              blue: a.color.blue + (b.color.blue - a.color.blue) * f,
                              alpha: a.color.alpha + (b.color.alpha - a.color.alpha) * f)
            }
            return PixelColor(color, opacity: opacity)
        }
    }
}
#endif
