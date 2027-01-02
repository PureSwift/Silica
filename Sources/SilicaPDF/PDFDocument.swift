//
//  PDFDocument.swift
//  SilicaPDF
//
//  Created by Alsey Coleman Miller on 1/2/27.
//  Copyright © 2027 PureSwift. All rights reserved.
//

/// The objects of a PDF file being made, as ISO 32000-1 lays them out: numbered
/// objects, a table of where each starts, and a trailer naming the first.
struct PDFDocument {

    /// An object's number.
    typealias Reference = Int

    /// The objects' bytes, by number less one; nil for one not written yet.
    private var objects: [[UInt8]?] = []

    /// The pages, in order.
    private(set) var pages: [Reference] = []

    private let catalog: Reference

    private let pageTree: Reference

    init() {
        catalog = 1
        pageTree = 2
        objects = [nil, nil]
    }

    /// Adds an object.
    mutating func add(_ body: String) -> Reference {
        objects.append(Array(body.utf8))
        return objects.count
    }

    /// Adds a stream with the entries of its dictionary other than its length.
    mutating func addStream(_ entries: String, _ content: [UInt8]) -> Reference {
        var bytes = Array("<< \(entries) /Length \(content.count) >>\nstream\n".utf8)
        bytes += content
        bytes += Array("\nendstream".utf8)
        objects.append(bytes)
        return objects.count
    }

    /// Adds a page of a size with its content and resources.
    mutating func addPage(size: (width: Double, height: Double), content: [UInt8], resources: String) {
        let stream = addStream("", content)
        pages.append(add("""
            << /Type /Page /Parent \(pageTree) 0 R /MediaBox [0 0 \(PDFNumber.text(size.width)) \(PDFNumber.text(size.height))] \
            /Group << /S /Transparency /CS /DeviceRGB >> /Resources \(resources) /Contents \(stream) 0 R >>
            """))
    }

    /// The whole file.
    func bytes() -> [UInt8] {
        var objects = self.objects
        objects[catalog - 1] = Array("<< /Type /Catalog /Pages \(pageTree) 0 R >>".utf8)
        let kids = pages.map { "\($0) 0 R" }.joined(separator: " ")
        objects[pageTree - 1] = Array("<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) >>".utf8)

        // The comment of bytes past ASCII tells programs the file is binary.
        var file = Array("%PDF-1.7\n%".utf8) + [0xE2, 0xE3, 0xCF, 0xD3, 0x0A]
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(file.count)
            file += Array("\(index + 1) 0 obj\n".utf8)
            file += object ?? Array("null".utf8)
            file += Array("\nendobj\n".utf8)
        }
        let table = file.count
        // Each entry of the table is 20 bytes, with the two that end it.
        file += Array("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8)
        for offset in offsets {
            let digits = String(offset)
            file += Array((String(repeating: "0", count: max(0, 10 - digits.count)) + digits + " 00000 n \n").utf8)
        }
        file += Array("trailer\n<< /Size \(objects.count + 1) /Root \(catalog) 0 R >>\nstartxref\n\(table)\n%%EOF\n".utf8)
        return file
    }
}

/// Numbers as PDF writes them: decimal, with no exponent.
enum PDFNumber {

    /// The number to six decimal places, without trailing zeros. What isn't
    /// finite is 0, and what is too large for a page is cut to a billion.
    static func text(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        let limited = min(max(value, -1e9), 1e9)
        let scaled = Int64((limited * 1_000_000).rounded())
        guard scaled != 0 else { return "0" }
        let whole = scaled.magnitude / 1_000_000, part = scaled.magnitude % 1_000_000
        var text = (scaled < 0 ? "-" : "") + String(whole)
        if part != 0 {
            var digits = String(part)
            digits = String(repeating: "0", count: 6 - digits.count) + digits
            while digits.hasSuffix("0") { digits.removeLast() }
            text += "." + digits
        }
        return text
    }

    static func text(_ values: [Double]) -> String {
        values.map { text($0) }.joined(separator: " ")
    }
}
