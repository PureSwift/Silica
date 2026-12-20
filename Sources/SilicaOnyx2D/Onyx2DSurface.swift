//
//  Onyx2DSurface.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/19/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if !SWIFT_PACKAGE || Onyx2D
#if canImport(Silica)
import Silica
#endif

/// A premultiplied RGBA color with components from 0 to 1.
struct PixelColor: Equatable {

    var red: Float
    var green: Float
    var blue: Float
    var alpha: Float

    static let clear = PixelColor(red: 0, green: 0, blue: 0, alpha: 0)

    init(red: Float, green: Float, blue: Float, alpha: Float) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// The premultiplied form of a color, with `opacity` applied.
    init(_ color: Color, opacity: Double = 1) {
        let color = color.clamped
        let alpha = Float(color.alpha * min(max(opacity, 0), 1))
        self.init(red: Float(color.red) * alpha, green: Float(color.green) * alpha,
                  blue: Float(color.blue) * alpha, alpha: alpha)
    }

    func scaled(by factor: Float) -> PixelColor {
        PixelColor(red: red * factor, green: green * factor, blue: blue * factor, alpha: alpha * factor)
    }
}

/// A bitmap of premultiplied RGBA pixels, 8 bits each, rows from the top.
final class Onyx2DSurface {

    let width: Int

    let height: Int

    var data: [UInt8]

    init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.data = [UInt8](repeating: 0, count: self.width * self.height * 4)
    }

    @inline(__always)
    func pixel(_ offset: Int) -> PixelColor {
        PixelColor(red: Float(data[offset]) / 255, green: Float(data[offset + 1]) / 255,
                   blue: Float(data[offset + 2]) / 255, alpha: Float(data[offset + 3]) / 255)
    }

    @inline(__always)
    func store(_ color: PixelColor, at offset: Int) {
        @inline(__always) func byte(_ value: Float) -> UInt8 { UInt8(min(max(value, 0), 1) * 255 + 0.5) }
        let alpha = byte(color.alpha)
        data[offset] = min(byte(color.red), alpha)
        data[offset + 1] = min(byte(color.green), alpha)
        data[offset + 2] = min(byte(color.blue), alpha)
        data[offset + 3] = alpha
    }

    /// Composites a color into a pixel, scaled by `coverage` from 0 to 1.
    @inline(__always)
    func composite(_ source: PixelColor, coverage: Float, mode: BlendMode, at offset: Int) {
        if mode == .normal {
            // The common case, with no conversion to floats of the destination's own bytes beyond one read.
            let scaled = coverage >= 1 ? source : source.scaled(by: coverage)
            if scaled.alpha >= 1 {
                store(scaled, at: offset)
                return
            }
            let inverse = 1 - scaled.alpha
            let destination = pixel(offset)
            store(PixelColor(red: scaled.red + destination.red * inverse, green: scaled.green + destination.green * inverse,
                             blue: scaled.blue + destination.blue * inverse, alpha: scaled.alpha + destination.alpha * inverse),
                  at: offset)
            return
        }
        let destination = pixel(offset)
        let result = Onyx2DBlend.blend(source, over: destination, mode: mode)
        if coverage >= 1 {
            store(result, at: offset)
        } else {
            store(PixelColor(red: destination.red + (result.red - destination.red) * coverage,
                             green: destination.green + (result.green - destination.green) * coverage,
                             blue: destination.blue + (result.blue - destination.blue) * coverage,
                             alpha: destination.alpha + (result.alpha - destination.alpha) * coverage), at: offset)
        }
    }
}

/// The blend modes: the separable and non-separable color blends, and the Porter-Duff compositing operators.
enum Onyx2DBlend {

    static func blend(_ s: PixelColor, over d: PixelColor, mode: BlendMode) -> PixelColor {
        let sa = s.alpha, da = d.alpha
        switch mode {
        case .normal:
            let inverse = 1 - sa
            return PixelColor(red: s.red + d.red * inverse, green: s.green + d.green * inverse,
                              blue: s.blue + d.blue * inverse, alpha: sa + da * inverse)
        case .clear:
            return .clear
        case .copy:
            return s
        case .sourceIn:
            return s.scaled(by: da)
        case .sourceOut:
            return s.scaled(by: 1 - da)
        case .sourceAtop:
            return add(s.scaled(by: da), d.scaled(by: 1 - sa))
        case .destinationOver:
            return add(d, s.scaled(by: 1 - da))
        case .destinationIn:
            return d.scaled(by: sa)
        case .destinationOut:
            return d.scaled(by: 1 - sa)
        case .destinationAtop:
            return add(s.scaled(by: 1 - da), d.scaled(by: sa))
        case .xor:
            return add(s.scaled(by: 1 - da), d.scaled(by: 1 - sa))
        case .plusLighter:
            return PixelColor(red: min(s.red + d.red, 1), green: min(s.green + d.green, 1),
                              blue: min(s.blue + d.blue, 1), alpha: min(sa + da, 1))
        case .plusDarker:
            return PixelColor(red: max(0, 1 - ((1 - d.red) + (1 - s.red))), green: max(0, 1 - ((1 - d.green) + (1 - s.green))),
                              blue: max(0, 1 - ((1 - d.blue) + (1 - s.blue))), alpha: max(0, 1 - ((1 - da) + (1 - sa))))
        default:
            return colorBlend(s, d, mode: mode)
        }
    }

    private static func add(_ a: PixelColor, _ b: PixelColor) -> PixelColor {
        PixelColor(red: a.red + b.red, green: a.green + b.green, blue: a.blue + b.blue, alpha: a.alpha + b.alpha)
    }

    /// The W3C compositing blend of unpremultiplied colors, then composited over the backdrop.
    private static func colorBlend(_ s: PixelColor, _ d: PixelColor, mode: BlendMode) -> PixelColor {
        let sa = s.alpha, da = d.alpha
        guard sa > 0 else { return d }
        guard da > 0 else { return s }
        let cs = (s.red / sa, s.green / sa, s.blue / sa)
        let cb = (d.red / da, d.green / da, d.blue / da)
        let mixed: (Float, Float, Float)
        switch mode {
        case .hue, .saturation, .color, .luminosity:
            mixed = nonSeparable(cb, cs, mode: mode)
        default:
            mixed = (separable(cb.0, cs.0, mode), separable(cb.1, cs.1, mode), separable(cb.2, cs.2, mode))
        }
        func channel(_ source: Float, _ backdrop: Float, _ blended: Float) -> Float {
            source * sa * (1 - da) + blended * sa * da + backdrop * da * (1 - sa)
        }
        return PixelColor(red: channel(cs.0, cb.0, mixed.0), green: channel(cs.1, cb.1, mixed.1),
                          blue: channel(cs.2, cb.2, mixed.2), alpha: sa + da - sa * da)
    }

    private static func separable(_ b: Float, _ s: Float, _ mode: BlendMode) -> Float {
        switch mode {
        case .multiply: return b * s
        case .screen: return b + s - b * s
        case .overlay: return separable(s, b, .hardLight)
        case .darken: return min(b, s)
        case .lighten: return max(b, s)
        case .colorDodge: return b == 0 ? 0 : (s >= 1 ? 1 : min(1, b / (1 - s)))
        case .colorBurn: return b >= 1 ? 1 : (s <= 0 ? 0 : 1 - min(1, (1 - b) / s))
        case .hardLight: return s <= 0.5 ? b * 2 * s : b + (2 * s - 1) - b * (2 * s - 1)
        case .softLight:
            if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
            let d: Float = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
            return b + (2 * s - 1) * (d - b)
        case .difference: return abs(b - s)
        case .exclusion: return b + s - 2 * b * s
        default: return s
        }
    }

    private static func luminosity(_ c: (Float, Float, Float)) -> Float { 0.3 * c.0 + 0.59 * c.1 + 0.11 * c.2 }

    private static func clipColor(_ c: (Float, Float, Float)) -> (Float, Float, Float) {
        let l = luminosity(c)
        let n = min(c.0, c.1, c.2), x = max(c.0, c.1, c.2)
        var r = c
        if n < 0 {
            r = (l + (r.0 - l) * l / (l - n), l + (r.1 - l) * l / (l - n), l + (r.2 - l) * l / (l - n))
        }
        if x > 1 {
            r = (l + (r.0 - l) * (1 - l) / (x - l), l + (r.1 - l) * (1 - l) / (x - l), l + (r.2 - l) * (1 - l) / (x - l))
        }
        return r
    }

    private static func setLuminosity(_ c: (Float, Float, Float), _ l: Float) -> (Float, Float, Float) {
        let d = l - luminosity(c)
        return clipColor((c.0 + d, c.1 + d, c.2 + d))
    }

    private static func saturation(_ c: (Float, Float, Float)) -> Float { max(c.0, c.1, c.2) - min(c.0, c.1, c.2) }

    private static func setSaturation(_ c: (Float, Float, Float), _ s: Float) -> (Float, Float, Float) {
        let high = max(c.0, c.1, c.2), low = min(c.0, c.1, c.2)
        guard high > low else { return (0, 0, 0) }
        func scale(_ v: Float) -> Float { (v - low) * s / (high - low) }
        return (scale(c.0), scale(c.1), scale(c.2))
    }

    private static func nonSeparable(_ b: (Float, Float, Float), _ s: (Float, Float, Float), mode: BlendMode) -> (Float, Float, Float) {
        switch mode {
        case .hue: return setLuminosity(setSaturation(s, saturation(b)), luminosity(b))
        case .saturation: return setLuminosity(setSaturation(b, saturation(s)), luminosity(b))
        case .color: return setLuminosity(s, luminosity(b))
        default: return setLuminosity(b, luminosity(s))
        }
    }
}
#endif
