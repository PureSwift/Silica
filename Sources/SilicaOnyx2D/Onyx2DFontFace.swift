//
//  Onyx2DFontFace.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/19/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if !SWIFT_PACKAGE || Onyx2D
#if canImport(Silica)
import Silica
#endif
#if canImport(SwiftTextFont)
import SwiftTextFont
#endif

/// A TrueType or OpenType face the Onyx2D backend reads itself, and draws from its outlines.
public final class Onyx2DFontFace: FontFace {

    /// The font file's reader.
    public let font: SfntFont

    public let fullName: String

    public let familyName: String

    public let unitsPerEm: Int

    public let ascent: Double

    public let descent: Double

    public let leading: Double

    public let capHeight: Double

    public let xHeight: Double

    /// The font file, and where the face's tables lie in it.
    let bytes: [UInt8]

    let tables: [UInt32: Range<Int>]

    /// The face at `index` of font file bytes, or nil if they aren't a font.
    public init?(bytes: [UInt8], index: Int = 0) {
        guard let font = try? SfntFont(bytes: bytes, index: index) else { return nil }
        self.font = font
        self.bytes = bytes
        self.tables = Self.tables(of: bytes, index: index)
        let em = Double(font.unitsPerEm)
        self.unitsPerEm = font.unitsPerEm
        self.ascent = Double(font.ascent) / em
        self.descent = Double(font.descent) / em
        self.leading = Double(font.lineGap) / em
        self.familyName = font.familyName ?? font.postScriptName ?? "Unknown"
        self.fullName = font.fullName ?? font.postScriptName ?? familyName
        func height(of scalar: Unicode.Scalar) -> Double? {
            guard let outline = try? font.outline(of: font.glyph(for: scalar)) else { return nil }
            var top = -Double.infinity
            for element in outline.elements {
                switch element {
                case .move(let p), .line(let p), .quadCurve(let p, _), .curve(let p, _, _): top = max(top, p.y)
                case .close: break
                }
            }
            return top.isFinite ? top / em : nil
        }
        self.capHeight = height(of: "H") ?? Double(font.ascent) * 0.7 / em
        self.xHeight = height(of: "x") ?? Double(font.ascent) * 0.5 / em
    }

    public func glyph(for scalar: Unicode.Scalar) -> Glyph {
        font.glyph(for: scalar)
    }

    public func advances(for glyphs: [Glyph]) -> [Double] {
        let em = Double(unitsPerEm)
        return glyphs.map { Double(font.advance(of: $0) ?? 0) / em }
    }

    /// A glyph's outline in font units with y up, or nil if there's none to draw.
    public func outline(of glyph: Glyph) -> GlyphOutline? {
        (try? font.outline(of: glyph)) ?? nil
    }
}

extension Onyx2DFontFace: OutlinedFontFace {

    public func path(of glyph: Glyph) -> Path? {
        guard let outline = outline(of: glyph), !outline.isEmpty else { return nil }
        let em = Double(unitsPerEm)
        func map(_ p: GlyphOutline.Point) -> Point { Point(x: p.x / em, y: -p.y / em) }
        return Path(elements: outline.elements.map { element in
            switch element {
            case .move(let p): return .move(to: map(p))
            case .line(let p): return .line(to: map(p))
            case .quadCurve(let p, let c): return .quadCurve(to: map(p), control: map(c))
            case .curve(let p, let c1, let c2): return .curve(to: map(p), control1: map(c1), control2: map(c2))
            case .close: return .closeSubpath
            }
        })
    }
}
#endif
