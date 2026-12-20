//
//  Onyx2DPNG.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/19/26.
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

/// A PNG reader and writer in pure Swift: no interlaced images, and the writer stores its data uncompressed.
enum Onyx2DPNG {

    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    // MARK: Encoding

    static func encode(_ image: Image) -> Data? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        let pixels = [UInt8](image.data)
        // Premultiplied pixels become straight, as PNG stores them.
        var raw = [UInt8]()
        raw.reserveCapacity((width * 4 + 1) * height)
        for y in 0 ..< height {
            raw.append(0)
            for x in 0 ..< width {
                let o = y * image.bytesPerRow + x * 4
                let a = Int(pixels[o + 3])
                if a == 0 || a == 255 {
                    raw.append(contentsOf: [pixels[o], pixels[o + 1], pixels[o + 2], pixels[o + 3]])
                } else {
                    func straight(_ v: UInt8) -> UInt8 { UInt8(min(255, (Int(v) * 255 + a / 2) / a)) }
                    raw.append(contentsOf: [straight(pixels[o]), straight(pixels[o + 1]), straight(pixels[o + 2]), pixels[o + 3]])
                }
            }
        }
        var out = signature
        var header = [UInt8]()
        header += be32(UInt32(width)) + be32(UInt32(height)) + [8, 6, 0, 0, 0]
        chunk("IHDR", header, into: &out)
        chunk("IDAT", zlibStored(raw), into: &out)
        chunk("IEND", [], into: &out)
        return Data(out)
    }

    private static func be32(_ v: UInt32) -> [UInt8] {
        [UInt8(v >> 24), UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255)]
    }

    private static func chunk(_ type: String, _ body: [UInt8], into out: inout [UInt8]) {
        let name = Array(type.utf8)
        out += be32(UInt32(body.count))
        out += name
        out += body
        out += be32(crc32(name + body))
    }

    private static let crcTable: [UInt32] = (0 ..< 256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0 ..< 8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = crcTable[Int((c ^ UInt32(b)) & 255)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    private static func zlibStored(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        var offset = 0
        repeat {
            let count = min(65535, data.count - offset)
            let final: UInt8 = offset + count >= data.count ? 1 : 0
            out += [final, UInt8(count & 255), UInt8(count >> 8), UInt8(~count & 255), UInt8((~count >> 8) & 255)]
            out += data[offset ..< offset + count]
            offset += count
        } while offset < data.count
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return out + be32(b << 16 | a)
    }

    // MARK: Decoding

    static func decode(_ data: Data) -> Image? {
        let bytes = [UInt8](data)
        guard bytes.count > 33, Array(bytes[0 ..< 8]) == signature else { return nil }
        var position = 8
        var width = 0, height = 0, depth = 0, colorType = 0, interlace = 0
        var palette: [UInt8] = []
        var transparency: [UInt8] = []
        var compressed: [UInt8] = []
        func u32(_ at: Int) -> Int {
            Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
        }
        while position + 12 <= bytes.count {
            let length = u32(position)
            let type = String(decoding: bytes[position + 4 ..< position + 8], as: UTF8.self)
            let start = position + 8
            guard length >= 0, start + length + 4 <= bytes.count else { return nil }
            switch type {
            case "IHDR":
                guard length == 13 else { return nil }
                width = u32(start)
                height = u32(start + 4)
                depth = Int(bytes[start + 8])
                colorType = Int(bytes[start + 9])
                interlace = Int(bytes[start + 12])
            case "PLTE": palette = Array(bytes[start ..< start + length])
            case "tRNS": transparency = Array(bytes[start ..< start + length])
            case "IDAT": compressed += bytes[start ..< start + length]
            default: break
            }
            if type == "IEND" { break }
            position = start + length + 4
        }
        guard width > 0, height > 0, width < 65536, height < 65536, interlace == 0,
              [1, 2, 4, 8, 16].contains(depth), compressed.count > 6 else { return nil }
        let channels: Int
        switch colorType {
        case 0, 3: channels = 1
        case 2: channels = 3
        case 4: channels = 2
        case 6: channels = 4
        default: return nil
        }
        let bitsPerPixel = channels * depth
        let rowBytes = (width * bitsPerPixel + 7) / 8
        guard let raw = inflate(Array(compressed[2...])), raw.count >= (rowBytes + 1) * height else { return nil }
        let step = max(1, bitsPerPixel / 8)
        var rows = [UInt8](repeating: 0, count: rowBytes * height)
        for y in 0 ..< height {
            let filter = raw[y * (rowBytes + 1)]
            let line = y * (rowBytes + 1) + 1
            for i in 0 ..< rowBytes {
                let x = raw[line + i]
                let a = i >= step ? Int(rows[y * rowBytes + i - step]) : 0
                let b = y > 0 ? Int(rows[(y - 1) * rowBytes + i]) : 0
                let c = i >= step && y > 0 ? Int(rows[(y - 1) * rowBytes + i - step]) : 0
                var value: Int
                switch filter {
                case 0: value = Int(x)
                case 1: value = Int(x) + a
                case 2: value = Int(x) + b
                case 3: value = Int(x) + (a + b) / 2
                case 4:
                    let p = a + b - c
                    let pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
                    value = Int(x) + (pa <= pb && pa <= pc ? a : (pb <= pc ? b : c))
                default: return nil
                }
                rows[y * rowBytes + i] = UInt8(truncatingIfNeeded: value)
            }
        }
        func sample(_ row: Int, _ index: Int) -> Int {
            // The `index`th sample of a row, scaled to 8 bits except for palette indexes.
            let bit = index * depth
            switch depth {
            case 8: return Int(rows[row * rowBytes + index])
            case 16: return Int(rows[row * rowBytes + index * 2])
            default:
                let byte = Int(rows[row * rowBytes + bit / 8])
                let shift = 8 - depth - bit % 8
                return (byte >> shift) & ((1 << depth) - 1)
            }
        }
        func scaled(_ v: Int) -> UInt8 { depth >= 8 ? UInt8(v) : UInt8(v * 255 / ((1 << depth) - 1)) }
        var out = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0 ..< height {
            for x in 0 ..< width {
                var r = 0, g = 0, b = 0, a = 255
                switch colorType {
                case 0:
                    let raw = sample(y, x)
                    r = Int(scaled(raw)); g = r; b = r
                    if transparency.count >= 2, depth <= 8, raw == Int(transparency[1]) { a = 0 }
                case 2:
                    r = sample(y, x * 3); g = sample(y, x * 3 + 1); b = sample(y, x * 3 + 2)
                case 3:
                    let index = sample(y, x)
                    guard index * 3 + 2 < palette.count else { return nil }
                    r = Int(palette[index * 3]); g = Int(palette[index * 3 + 1]); b = Int(palette[index * 3 + 2])
                    if index < transparency.count { a = Int(transparency[index]) }
                case 4:
                    r = sample(y, x * 2); g = r; b = r; a = sample(y, x * 2 + 1)
                default:
                    r = sample(y, x * 4); g = sample(y, x * 4 + 1); b = sample(y, x * 4 + 2); a = sample(y, x * 4 + 3)
                }
                let o = (y * width + x) * 4
                out[o] = UInt8((r * a + 127) / 255)
                out[o + 1] = UInt8((g * a + 127) / 255)
                out[o + 2] = UInt8((b * a + 127) / 255)
                out[o + 3] = UInt8(a)
            }
        }
        return Image(width: width, height: height, bytesPerRow: width * 4, data: Data(out))
    }

    // MARK: Inflate

    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init(lengths: [Int]) {
            symbols = [Int](repeating: 0, count: lengths.count)
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            var offsets = [Int](repeating: 0, count: 16)
            for i in 1 ..< 16 { offsets[i] = offsets[i - 1] + counts[i - 1] }
            for (symbol, length) in lengths.enumerated() where length != 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }
    }

    private struct Bits {
        let bytes: [UInt8]
        var position = 0
        var bit = 0
        var failed = false

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        mutating func read(_ count: Int) -> Int {
            var value = 0
            for i in 0 ..< count {
                guard position < bytes.count else { failed = true; return 0 }
                value |= Int((bytes[position] >> UInt8(bit)) & 1) << i
                bit += 1
                if bit == 8 { bit = 0; position += 1 }
            }
            return value
        }

        mutating func decode(_ h: Huffman) -> Int {
            var code = 0, first = 0, index = 0
            for length in 1 ..< 16 {
                code |= read(1)
                if failed { return -1 }
                let count = h.counts[length]
                if code - count < first { return h.symbols[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            failed = true
            return -1
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    /// Decompresses a raw deflate stream.
    static func inflate(_ input: [UInt8]) -> [UInt8]? {
        var bits = Bits(input)
        var out: [UInt8] = []
        var final = false
        while !final {
            final = bits.read(1) == 1
            let type = bits.read(2)
            if bits.failed { return nil }
            switch type {
            case 0:
                if bits.bit != 0 { bits.bit = 0; bits.position += 1 }
                guard bits.position + 4 <= input.count else { return nil }
                let length = Int(input[bits.position]) | Int(input[bits.position + 1]) << 8
                bits.position += 4
                guard bits.position + length <= input.count else { return nil }
                out += input[bits.position ..< bits.position + length]
                bits.position += length
            case 1, 2:
                var literals: Huffman, distances: Huffman
                if type == 1 {
                    var lengths = [Int](repeating: 8, count: 288)
                    for i in 144 ..< 256 { lengths[i] = 9 }
                    for i in 256 ..< 280 { lengths[i] = 7 }
                    literals = Huffman(lengths: lengths)
                    distances = Huffman(lengths: [Int](repeating: 5, count: 30))
                } else {
                    let nlen = bits.read(5) + 257, ndist = bits.read(5) + 1, ncode = bits.read(4) + 4
                    guard nlen <= 286, ndist <= 30 else { return nil }
                    let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                    var lengths = [Int](repeating: 0, count: 19)
                    for i in 0 ..< ncode { lengths[order[i]] = bits.read(3) }
                    let codeLengths = Huffman(lengths: lengths)
                    var all = [Int]()
                    while all.count < nlen + ndist {
                        let symbol = bits.decode(codeLengths)
                        if bits.failed { return nil }
                        if symbol < 16 {
                            all.append(symbol)
                        } else {
                            var repeatValue = 0, count = 0
                            if symbol == 16 {
                                guard let last = all.last else { return nil }
                                repeatValue = last; count = 3 + bits.read(2)
                            } else if symbol == 17 {
                                count = 3 + bits.read(3)
                            } else {
                                count = 11 + bits.read(7)
                            }
                            guard all.count + count <= nlen + ndist else { return nil }
                            all += [Int](repeating: repeatValue, count: count)
                        }
                    }
                    literals = Huffman(lengths: Array(all[0 ..< nlen]))
                    distances = Huffman(lengths: Array(all[nlen...]))
                }
                while true {
                    let symbol = bits.decode(literals)
                    if bits.failed { return nil }
                    if symbol < 256 {
                        out.append(UInt8(symbol))
                    } else if symbol == 256 {
                        break
                    } else {
                        let index = symbol - 257
                        guard index < 29 else { return nil }
                        let length = lengthBase[index] + bits.read(lengthExtra[index])
                        let d = bits.decode(distances)
                        guard !bits.failed, d >= 0, d < 30 else { return nil }
                        let distance = distanceBase[d] + bits.read(distanceExtra[d])
                        guard !bits.failed, distance <= out.count else { return nil }
                        for _ in 0 ..< length { out.append(out[out.count - distance]) }
                    }
                }
            default:
                return nil
            }
        }
        return out
    }
}
#endif
