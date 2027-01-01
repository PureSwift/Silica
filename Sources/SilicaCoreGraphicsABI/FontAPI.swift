//
//  FontAPI.swift
//  SilicaCoreGraphicsABI
//
//  Created by Alsey Coleman Miller on 11/25/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

// Apple's CoreGraphics is loaded with Foundation on Darwin, and clashes with
// these headers: libCoreGraphics is for other platforms. Fonts are FreeType's,
// through Silica's Cairo backend, or read by its Onyx2D one.
#if !canImport(Darwin) && (((!SWIFT_PACKAGE || CoreGraphicsCairo) && canImport(Cairo)) || (SWIFT_PACKAGE && Onyx2D))

import CSilicaCoreGraphics
import Silica

// The functions of CGFont.h.

internal func fontObject(_ reference: SilicaCGFontRef?) -> FontObject? {
    object(reference, as: FontObject.self)
}

@c @implementation public func CGFontGetTypeID() -> UInt {
    CoreGraphicsObjects.typeID(of: .font)
}

@c @implementation public func CGFontCreateWithDataProvider(_ provider: SilicaCGDataProviderRef?) -> SilicaCGFontRef? {
    guard let provider = object(provider, as: DataProviderObject.self), let made = FontObject.make(bytes: provider.bytes) else { return nil }
    return makeReference(made)
}

@c @implementation public func CGFontCreateWithFontName(_ name: SilicaCFStringRef?) -> SilicaCGFontRef? {
    guard let name = string(name), let made = FontObject.make(named: name) else { return nil }
    return makeReference(made)
}

@c @implementation public func CGFontRetain(_ font: SilicaCGFontRef?) -> SilicaCGFontRef? {
    retain(font)
    return font
}

@c @implementation public func CGFontRelease(_ font: SilicaCGFontRef?) {
    release(font)
}

@c @implementation public func CGFontCopyPostScriptName(_ font: SilicaCGFontRef?) -> SilicaCFStringRef? {
    makeCFString(fontObject(font)?.postScriptName)
}

@c @implementation public func CGFontCopyFullName(_ font: SilicaCGFontRef?) -> SilicaCFStringRef? {
    makeCFString(fontObject(font)?.fullName)
}

@c @implementation public func CGFontGetUnitsPerEm(_ font: SilicaCGFontRef?) -> Int32 {
    Int32(fontObject(font)?.unitsPerEm ?? 0)
}

@c @implementation public func CGFontGetNumberOfGlyphs(_ font: SilicaCGFontRef?) -> Int {
    fontObject(font)?.glyphCount ?? 0
}

/// The line's ascent, as the font's horizontal header has it.
@c @implementation public func CGFontGetAscent(_ font: SilicaCGFontRef?) -> Int32 {
    Int32(fontObject(font)?.ascent ?? 0)
}

/// The line's descent, negative, as the font's horizontal header has it.
@c @implementation public func CGFontGetDescent(_ font: SilicaCGFontRef?) -> Int32 {
    Int32(fontObject(font)?.descent ?? 0)
}

/// The space between lines: the line height past the ascent and descent.
@c @implementation public func CGFontGetLeading(_ font: SilicaCGFontRef?) -> Int32 {
    Int32(fontObject(font)?.leading ?? 0)
}

/// The cap height the font gives, or else the top of its "H".
@c @implementation public func CGFontGetCapHeight(_ font: SilicaCGFontRef?) -> Int32 {
    Int32(fontObject(font)?.capHeight ?? 0)
}

/// The x-height the font gives, or else the top of its "x".
@c @implementation public func CGFontGetXHeight(_ font: SilicaCGFontRef?) -> Int32 {
    Int32(fontObject(font)?.xHeight ?? 0)
}

@c @implementation public func CGFontGetFontBBox(_ font: SilicaCGFontRef?) -> CGRect {
    fontObject(font).map { CGRect($0.box) } ?? CGRectZero
}

@c @implementation public func CGFontGetItalicAngle(_ font: SilicaCGFontRef?) -> NativeCGFloat {
    NativeCGFloat(fontObject(font)?.italicAngle ?? 0)
}

/// Neither backend has a stem width: zero, as Apple gives for most TrueType fonts.
@c @implementation public func CGFontGetStemV(_ font: SilicaCGFontRef?) -> NativeCGFloat {
    0
}

@c @implementation public func CGFontGetGlyphBBoxes(_ font: SilicaCGFontRef?, _ glyphs: UnsafePointer<CGGlyph>?, _ count: Int,
                                                    _ bboxes: UnsafeMutablePointer<CGRect>?) -> Bool {
    guard let font = fontObject(font), let glyphs, let bboxes, count >= 0 else { return false }
    for (index, box) in font.boxes(of: (0 ..< count).map { glyphs[$0] }).enumerated() {
        bboxes[index] = CGRect(box)
    }
    return true
}

@c @implementation public func CGFontGetGlyphAdvances(_ font: SilicaCGFontRef?, _ glyphs: UnsafePointer<CGGlyph>?, _ count: Int,
                                                      _ advances: UnsafeMutablePointer<Int32>?) -> Bool {
    guard let font = fontObject(font), let glyphs, let advances, count >= 0 else { return false }
    for (index, advance) in font.advances(of: (0 ..< count).map { glyphs[$0] }).enumerated() {
        advances[index] = Int32(advance)
    }
    return true
}

@c @implementation public func CGFontGetGlyphWithGlyphName(_ font: SilicaCGFontRef?, _ name: SilicaCFStringRef?) -> CGGlyph {
    guard let font = fontObject(font), let name = string(name) else { return 0 }
    return font.glyph(named: name)
}

@c @implementation public func CGFontCopyGlyphNameForGlyph(_ font: SilicaCGFontRef?, _ glyph: CGGlyph) -> SilicaCFStringRef? {
    makeCFString(fontObject(font)?.name(of: glyph))
}

@c @implementation public func CGFontCopyTableForTag(_ font: SilicaCGFontRef?, _ tag: UInt32) -> SilicaCFDataRef? {
    makeCFData(fontObject(font)?.table(tag))
}

#endif
