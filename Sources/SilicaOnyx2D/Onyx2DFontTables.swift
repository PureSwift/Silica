//
//  Onyx2DFontTables.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/31/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if !SWIFT_PACKAGE || Onyx2D
#if canImport(Silica)
import Silica
#endif
#if canImport(SwiftTextFont)
import SwiftTextFont
#endif

// What a font's tables say that drawing doesn't need: boxes, names, and the tables themselves.

public extension Onyx2DFontFace {

    /// The bytes of a table, by its four-character tag, or nil without it.
    func table(_ tag: UInt32) -> [UInt8]? {
        tables[tag].map { Array(bytes[$0]) }
    }

    /// The bytes of a table, by its name.
    internal func table(named name: String) -> FontBytes? {
        tables[name.utf8.reduce(0) { $0 << 8 | UInt32($1) }].map { FontBytes(Array(bytes[$0])) }
    }

    /// How far upright strokes lean, in degrees counterclockwise.
    var italicAngle: Double {
        table(named: "post")?.u32(4).map { Double(Int32(truncatingIfNeeded: $0)) / 65536 } ?? 0
    }

    /// A box every glyph fits in, in font units with y up.
    var boundingBox: Rect {
        table(named: "head").flatMap { $0.box(36) } ?? .zero
    }

    /// The box around a glyph, in font units with y up: empty for one that draws nothing.
    func boundingBox(of glyph: Glyph) -> Rect {
        guard let outline = outline(of: glyph), outline.elements.isEmpty == false else { return .zero }
        let path = Path(elements: outline.elements.map { element -> Path.Element in
            switch element {
            case .move(let p): return .move(to: Point(x: p.x, y: p.y))
            case .line(let p): return .line(to: Point(x: p.x, y: p.y))
            case .quadCurve(let p, let c): return .quadCurve(to: Point(x: p.x, y: p.y), control: Point(x: c.x, y: c.y))
            case .curve(let p, let a, let b):
                return .curve(to: Point(x: p.x, y: p.y), control1: Point(x: a.x, y: a.y), control2: Point(x: b.x, y: b.y))
            case .close: return .closeSubpath
            }
        })
        return path.boundingRect
    }

    /// The cap height the font gives, in font units, or else the top of its "H".
    var capitalTop: Int { letterHeight(88, "H") }

    /// The x-height the font gives, in font units, or else the top of its "x".
    var smallTop: Int { letterHeight(86, "x") }

    private func letterHeight(_ offset: Int, _ letter: Unicode.Scalar) -> Int {
        // the heights came with the table's second version
        if let sizes = table(named: "OS/2"), (sizes.u16(0) ?? 0) >= 2, let height = sizes.i16(offset), height != 0 { return height }
        let glyph = glyph(for: letter)
        return glyph == 0 ? 0 : Int(boundingBox(of: glyph).maxY)
    }

    /// The glyph with a PostScript name, or 0 without one.
    func glyph(named name: String) -> Glyph {
        glyphNames.firstIndex(of: name).map { Glyph(truncatingIfNeeded: $0) } ?? 0
    }

    /// A glyph's PostScript name, or nil where the font has none for it.
    func glyphName(of glyph: Glyph) -> String? {
        let names = glyphNames
        guard names.indices.contains(Int(glyph)), names[Int(glyph)].isEmpty == false else { return nil }
        return names[Int(glyph)]
    }

    /// The names by glyph, from the `post` table or the `CFF ` one.
    private var glyphNames: [String] {
        table(named: "post").flatMap(GlyphNames.post) ?? table(named: "CFF ").flatMap(GlyphNames.compact) ?? []
    }

    /// Where the tables of a face lie in a font file, by their tags.
    internal static func tables(of bytes: [UInt8], index: Int) -> [UInt32: Range<Int>] {
        let file = FontBytes(bytes)
        var start = 0
        if file.u32(0) == 0x7474_6366 { // 'ttcf', a collection
            guard let offset = file.u32(12 + index * 4) else { return [:] }
            start = offset
        }
        guard let count = file.u16(start + 4) else { return [:] }
        var tables: [UInt32: Range<Int>] = [:]
        for entry in 0 ..< count {
            let record = start + 12 + entry * 16
            guard let tag = file.u32(record), let offset = file.u32(record + 8), let length = file.u32(record + 12),
                  length <= bytes.count, offset <= bytes.count - length else { continue }
            tables[UInt32(truncatingIfNeeded: tag)] = offset ..< offset + length
        }
        return tables
    }
}

/// Big-endian values at offsets into font data; nil past its end.
internal struct FontBytes {

    let bytes: [UInt8]

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    func u8(_ offset: Int) -> Int? { bytes.indices.contains(offset) ? Int(bytes[offset]) : nil }

    func u16(_ offset: Int) -> Int? {
        guard let high = u8(offset), let low = u8(offset + 1) else { return nil }
        return high << 8 | low
    }

    func i16(_ offset: Int) -> Int? { u16(offset).map { Int(Int16(truncatingIfNeeded: $0)) } }

    /// Nil as well for a value too large for an offset.
    func u32(_ offset: Int) -> Int? {
        guard let high = u16(offset), let low = u16(offset + 2) else { return nil }
        #if _pointerBitWidth(_32)
        return Int(truncatingIfNeeded: UInt32(high) << 16 | UInt32(low))
        #else
        return high << 16 | low
        #endif
    }

    func text(_ offset: Int, _ length: Int) -> String? {
        guard offset >= 0, length >= 0, length <= bytes.count, offset <= bytes.count - length else { return nil }
        return String(decoding: bytes[offset ..< offset + length], as: UTF8.self)
    }

    func box(_ offset: Int) -> Rect? {
        guard let left = i16(offset), let bottom = i16(offset + 2), let right = i16(offset + 4), let top = i16(offset + 6) else { return nil }
        return Rect(x: Double(left), y: Double(bottom), width: Double(right - left), height: Double(top - bottom))
    }
}

/// The PostScript names of glyphs, as fonts keep them.
internal enum GlyphNames {

    /// The names in a `post` table, as the OpenType specification has it, or nil if it has none.
    static func post(_ table: FontBytes) -> [String]? {
        guard let version = table.u32(0) else { return nil }
        if version == 0x10000 { return macintosh }
        guard version == 0x20000, let count = table.u16(32) else { return nil }
        var added: [String] = []
        var place = 34 + count * 2
        while let length = table.u8(place), let name = table.text(place + 1, length) {
            added.append(name)
            place += length + 1
        }
        return (0 ..< count).map { glyph in
            let index = table.u16(34 + glyph * 2) ?? 0
            if index < macintosh.count { return macintosh[index] }
            return added.indices.contains(index - macintosh.count) ? added[index - macintosh.count] : ""
        }
    }

    /// The names in a `CFF ` table, as Adobe Technical Note 5176 has it. None
    /// in a font whose glyphs have numbers instead.
    static func compact(_ table: FontBytes) -> [String]? {
        guard let header = table.u8(2), let names = index(table, header), let tops = index(table, names.end), let top = tops.items.first,
              let strings = index(table, tops.end) else { return nil }
        let values = dictionary(table, top)
        guard values[12 << 8 | 30] == nil, let outlines = values[17], let count = table.u16(outlines) else { return nil }
        return order(table, values[15] ?? 0, count).map { number in
            if number < standard.count { return standard[number] }
            guard strings.items.indices.contains(number - standard.count) else { return "" }
            let item = strings.items[number - standard.count]
            return table.text(item.lowerBound, item.count) ?? ""
        }
    }

    /// The number of each glyph's name.
    private static func order(_ table: FontBytes, _ place: Int, _ count: Int) -> [Int] {
        // The first of the ready-made orders is that of the standard names; the other two are for sets of small capitals.
        guard place > 2 else { return place == 0 ? Array(0 ..< min(count, 229)) : [] }
        guard let format = table.u8(place), format <= 2 else { return [] }
        var numbers = [0], at = place + 1
        while numbers.count < count, let first = table.u16(at) {
            var more = 0
            if format > 0 { more = (format == 1 ? table.u8(at + 2) : table.u16(at + 2)) ?? 0 }
            numbers += first ... first + min(more, count - numbers.count - 1)
            at += 2 + format
        }
        return numbers
    }

    /// Where the items of an index lie, and its end.
    private static func index(_ table: FontBytes, _ start: Int) -> (items: [Range<Int>], end: Int)? {
        guard let count = table.u16(start) else { return nil }
        guard count > 0 else { return ([], start + 2) }
        guard let size = table.u8(start + 2), (1 ... 4).contains(size) else { return nil }
        let base = start + 2 + (count + 1) * size
        func offset(_ index: Int) -> Int? {
            var value = 0
            for byte in 0 ..< size {
                guard let next = table.u8(start + 3 + index * size + byte) else { return nil }
                value = value << 8 | next
            }
            return value >= 1 && value <= table.bytes.count - base ? value : nil
        }
        var items: [Range<Int>] = []
        guard var from = offset(0) else { return nil }
        for index in 1 ... count {
            guard let to = offset(index), to >= from else { return nil }
            items.append(base + from ..< base + to)
            from = to
        }
        return (items, base + from)
    }

    /// The last number of each operator; those of two bytes are 12 and the second.
    private static func dictionary(_ table: FontBytes, _ range: Range<Int>) -> [Int: Int] {
        var found: [Int: Int] = [:], number = 0, at = range.lowerBound
        while at < range.upperBound, let first = table.u8(at) {
            at += 1
            switch first {
            case 12:
                found[12 << 8 | (table.u8(at) ?? 0)] = number
                at += 1
            case 0 ... 21: found[first] = number
            case 28:
                number = table.i16(at) ?? 0
                at += 2
            case 29:
                number = table.u32(at).map { Int(Int32(truncatingIfNeeded: $0)) } ?? 0
                at += 4
            case 30:
                // a real number, to its last digit: none says where anything lies
                while let pair = table.u8(at) {
                    at += 1
                    if pair >> 4 == 15 || pair & 15 == 15 { break }
                }
                number = 0
            case 32 ... 246: number = first - 139
            case 247 ... 250:
                number = (first - 247) * 256 + (table.u8(at) ?? 0) + 108
                at += 1
            case 251 ... 254:
                number = -(first - 251) * 256 - (table.u8(at) ?? 0) - 108
                at += 1
            default: break
            }
        }
        return found
    }

    /// The names that need no text in a `post` table: those of the Mac's own order of glyphs.
    static let macintosh: [String] = names("""
        .notdef .null nonmarkingreturn space exclam quotedbl numbersign dollar percent ampersand quotesingle parenleft parenright asterisk plus comma hyphen \
        period slash zero one two three four five six seven eight nine colon semicolon less equal greater question at A B C D E F G H I J K L M N O P Q R S T U V \
        W X Y Z bracketleft backslash bracketright asciicircum underscore grave a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar braceright \
        asciitilde Adieresis Aring Ccedilla Eacute Ntilde Odieresis Udieresis aacute agrave acircumflex adieresis atilde aring ccedilla eacute egrave \
        ecircumflex edieresis iacute igrave icircumflex idieresis ntilde oacute ograve ocircumflex odieresis otilde uacute ugrave ucircumflex udieresis dagger \
        degree cent sterling section bullet paragraph germandbls registered copyright trademark acute dieresis notequal AE Oslash infinity plusminus lessequal \
        greaterequal yen mu partialdiff summation product pi integral ordfeminine ordmasculine Omega ae oslash questiondown exclamdown logicalnot radical florin \
        approxequal Delta guillemotleft guillemotright ellipsis nonbreakingspace Agrave Atilde Otilde OE oe endash emdash quotedblleft quotedblright quoteleft \
        quoteright divide lozenge ydieresis Ydieresis fraction currency guilsinglleft guilsinglright fi fl daggerdbl periodcentered quotesinglbase quotedblbase \
        perthousand Acircumflex Ecircumflex Aacute Edieresis Egrave Iacute Icircumflex Idieresis Igrave Oacute Ocircumflex apple Ograve Uacute Ucircumflex Ugrave \
        dotlessi circumflex tilde macron breve dotaccent ring cedilla hungarumlaut ogonek caron Lslash lslash Scaron scaron Zcaron zcaron brokenbar Eth eth \
        Yacute yacute Thorn thorn minus multiply onesuperior twosuperior threesuperior onehalf onequarter threequarters franc Gbreve gbreve Idotaccent Scedilla \
        scedilla Cacute cacute Ccaron ccaron dcroat
        """)

    /// The names that need no text in a `CFF ` table.
    static let standard: [String] = names("""
        .notdef space exclam quotedbl numbersign dollar percent ampersand quoteright parenleft parenright asterisk plus comma hyphen period slash zero one two three \
        four five six seven eight nine colon semicolon less equal greater question at A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft backslash \
        bracketright asciicircum underscore quoteleft a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar braceright asciitilde exclamdown cent \
        sterling fraction yen florin section currency quotesingle quotedblleft guillemotleft guilsinglleft guilsinglright fi fl endash dagger daggerdbl \
        periodcentered paragraph bullet quotesinglbase quotedblbase quotedblright guillemotright ellipsis perthousand questiondown grave acute circumflex tilde \
        macron breve dotaccent dieresis ring cedilla hungarumlaut ogonek caron emdash AE ordfeminine Lslash Oslash OE ordmasculine ae dotlessi lslash oslash oe \
        germandbls onesuperior logicalnot mu trademark Eth onehalf plusminus Thorn onequarter divide brokenbar degree thorn threequarters twosuperior registered \
        minus eth multiply threesuperior copyright Aacute Acircumflex Adieresis Agrave Aring Atilde Ccedilla Eacute Ecircumflex Edieresis Egrave Iacute \
        Icircumflex Idieresis Igrave Ntilde Oacute Ocircumflex Odieresis Ograve Otilde Scaron Uacute Ucircumflex Udieresis Ugrave Yacute Ydieresis Zcaron aacute \
        acircumflex adieresis agrave aring atilde ccedilla eacute ecircumflex edieresis egrave iacute icircumflex idieresis igrave ntilde oacute ocircumflex \
        odieresis ograve otilde scaron uacute ucircumflex udieresis ugrave yacute ydieresis zcaron exclamsmall Hungarumlautsmall dollaroldstyle dollarsuperior \
        ampersandsmall Acutesmall parenleftsuperior parenrightsuperior twodotenleader onedotenleader zerooldstyle oneoldstyle twooldstyle threeoldstyle \
        fouroldstyle fiveoldstyle sixoldstyle sevenoldstyle eightoldstyle nineoldstyle commasuperior threequartersemdash periodsuperior questionsmall asuperior \
        bsuperior centsuperior dsuperior esuperior isuperior lsuperior msuperior nsuperior osuperior rsuperior ssuperior tsuperior ff ffi ffl parenleftinferior \
        parenrightinferior Circumflexsmall hyphensuperior Gravesmall Asmall Bsmall Csmall Dsmall Esmall Fsmall Gsmall Hsmall Ismall Jsmall Ksmall Lsmall Msmall \
        Nsmall Osmall Psmall Qsmall Rsmall Ssmall Tsmall Usmall Vsmall Wsmall Xsmall Ysmall Zsmall colonmonetary onefitted rupiah Tildesmall exclamdownsmall \
        centoldstyle Lslashsmall Scaronsmall Zcaronsmall Dieresissmall Brevesmall Caronsmall Dotaccentsmall Macronsmall figuredash hypheninferior Ogoneksmall \
        Ringsmall Cedillasmall questiondownsmall oneeighth threeeighths fiveeighths seveneighths onethird twothirds zerosuperior foursuperior fivesuperior \
        sixsuperior sevensuperior eightsuperior ninesuperior zeroinferior oneinferior twoinferior threeinferior fourinferior fiveinferior sixinferior \
        seveninferior eightinferior nineinferior centinferior dollarinferior periodinferior commainferior Agravesmall Aacutesmall Acircumflexsmall Atildesmall \
        Adieresissmall Aringsmall AEsmall Ccedillasmall Egravesmall Eacutesmall Ecircumflexsmall Edieresissmall Igravesmall Iacutesmall Icircumflexsmall \
        Idieresissmall Ethsmall Ntildesmall Ogravesmall Oacutesmall Ocircumflexsmall Otildesmall Odieresissmall OEsmall Oslashsmall Ugravesmall Uacutesmall \
        Ucircumflexsmall Udieresissmall Yacutesmall Thornsmall Ydieresissmall 001.000 001.001 001.002 001.003 Black Bold Book Light Medium Regular Roman Semibold
        """)

    private static func names(_ text: String) -> [String] { text.split(separator: " ").map { String($0) } }
}
#endif
