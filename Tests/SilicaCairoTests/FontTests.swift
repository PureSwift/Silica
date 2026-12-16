//
//  FontTests.swift
//  SilicaCairoTests
//
//  Created by Alsey Coleman Miller on 6/6/17.
//
//

#if Cairo && canImport(Cairo)

import XCTest
@testable import SilicaCairo
import FontConfig

final class FontTests: XCTestCase {

    override func setUp() {
        super.setUp()
        CairoBackend.register()
    }

    func testCreateFont() {

        #if os(Linux)
        var fontNames = [
            ("LiberationSerif", "Liberation Serif", FontWeight.regular),
            ("LiberationSerif-Bold", "Liberation Serif", .bold)
        ]
        #else
        var fontNames = [
            ("TimesNewRoman", "Times New Roman", FontWeight.regular),
            ("TimesNewRoman-Bold", "Times New Roman", .bold)
        ]
        #endif

        #if os(macOS)
        fontNames += [("MicrosoftSansSerif", "Microsoft Sans Serif", .regular),
                      ("MicrosoftSansSerif-Bold", "Microsoft Sans Serif", .bold)]
        #endif

        for (fontName, expectedFullName, weight) in fontNames {

            guard let font = Silica.Font(name: fontName, size: 12),
                let face = font.face as? CairoFontHandle,
                let pattern = FontConfig.Pattern(cgFont: fontName)
                else { XCTFail("Could not create font \(fontName)"); return }

            XCTAssertEqual(expectedFullName, face.scaledFont.fullName)
            XCTAssertEqual(pattern.family, font.familyName)
            XCTAssertEqual(pattern.weight, weight)
        }
    }

    func testMetricsScaleWithSize() throws {
        let font = try XCTUnwrap(["LiberationSerif", "TimesNewRoman", "DejaVuSerif"]
            .lazy.compactMap { Silica.Font(name: $0, size: 10) }.first)
        let double = font.withSize(20)
        XCTAssertEqual(double.ascent, font.ascent * 2, accuracy: 1e-9)
        XCTAssertGreaterThan(font.descent, 0)
        XCTAssertEqual(double.width(of: "Silica"), font.width(of: "Silica") * 2, accuracy: 1e-6)
    }

    func testLinesBreakAtSpaces() throws {
        let font = try XCTUnwrap(["LiberationSerif", "TimesNewRoman", "DejaVuSerif"]
            .lazy.compactMap { Silica.Font(name: $0, size: 12) }.first)
        let lines = font.lines(of: "one two three four", maxWidth: font.width(of: "three four") + 1)
        XCTAssertEqual(lines, ["one two", "three four"])
        XCTAssertEqual(font.lines(of: "a\nb", maxWidth: 0), ["a", "b"])
    }

    /// A TrueType file with one face that the system has.
    static let trueTypeFile = [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
    ].first { FileManager.default.fileExists(atPath: $0) }

    func testFontFromFile() throws {
        let path = try XCTUnwrap(Self.trueTypeFile, "No TrueType font file")
        let font = try XCTUnwrap(Silica.Font(file: path, index: 0, size: 12))
        let face = try XCTUnwrap(font.face as? CairoFontHandle)
        XCTAssertEqual(face.file?.path, path)
        XCTAssertEqual(face.file?.index, 0)
        XCTAssertGreaterThan(font.ascent, 0)
        XCTAssertNotEqual(font.glyph(for: "A"), 0)
        // Loaded once.
        XCTAssertTrue(SilicaBackend.fontFace(file: path) === font.face)
    }

    func testNoFontFromAMissingFaceOrFile() throws {
        let path = try XCTUnwrap(Self.trueTypeFile, "No TrueType font file")
        XCTAssertNil(Silica.Font(file: path, index: 1, size: 12))
        XCTAssertNil(Silica.Font(file: path, index: -1, size: 12))
        XCTAssertNil(Silica.Font(file: "/nonexistent/font.ttf", index: 0, size: 12))
        XCTAssertNil(Silica.Font(file: #filePath, index: 0, size: 12))
    }

    func testFaceOfACollection() throws {
        let path = "/System/Library/Fonts/Helvetica.ttc"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "No font collection")
        let first = try XCTUnwrap(CairoFontHandle(file: path, index: 0))
        let second = try XCTUnwrap(CairoFontHandle(file: path, index: 1))
        XCTAssertEqual(second.file?.index, 1)
        // The collection's second face is Helvetica Bold, whose letters
        // are wider than the first's. (Cairo names both "Helvetica".)
        let letters = "Wide".unicodeScalars
        let width = { (face: CairoFontHandle) in
            face.advances(for: letters.map(face.glyph(for:))).reduce(0, +)
        }
        XCTAssertGreaterThan(width(second), width(first))
    }

    /// Fonts/Variable.ttf's "A" is 700 units wide of 1000, and 100 more at
    /// its heaviest, 900.
    func testVariations() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fonts/Variable.ttf").path
        func width(_ variations: [String: Double]) throws -> Double {
            let face = try XCTUnwrap(CairoFontHandle(file: path, variations: variations))
            return face.advances(for: [face.glyph(for: "A")])[0]
        }
        XCTAssertEqual(try width([:]), 0.7, accuracy: 0.001)
        XCTAssertEqual(try width(["wght": 900]), 0.8, accuracy: 0.001)
        XCTAssertEqual(try width(["wght": 650, "TEST": 3]), 0.75, accuracy: 0.001)
        // Past the end of the axis, and an axis it doesn't have.
        XCTAssertEqual(try width(["wght": 2000]), 0.8, accuracy: 0.001)
        XCTAssertEqual(try width(["wdth": 50]), 0.7, accuracy: 0.001)
    }
}

#endif // canImport(Cairo)
