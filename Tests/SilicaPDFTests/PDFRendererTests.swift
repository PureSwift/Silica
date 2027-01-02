//
//  PDFRendererTests.swift
//  SilicaPDFTests
//
//  Created by Alsey Coleman Miller on 1/2/27.
//  Copyright © 2027 PureSwift. All rights reserved.
//

import XCTest
import Foundation
import Silica
import SilicaPDF

/// The files the PDF renderer writes, read as ISO 32000-1 says they are laid out.
final class PDFRendererTests: XCTestCase {

    private func document(_ size: Size = Size(width: 100, height: 50), _ draw: (PDFRenderer) -> Void) throws -> String {
        let renderer = PDFRenderer(size: size)
        draw(renderer)
        XCTAssertNil(renderer.data)
        try renderer.finish()
        return String(decoding: try XCTUnwrap(renderer.data), as: Unicode.ASCII.self)
    }

    private func count(_ part: String, in text: String) -> Int {
        text.components(separatedBy: part).count - 1
    }

    /// Every entry of the cross-reference table is where its object starts.
    func testCrossReferences() throws {
        let renderer = PDFRenderer(size: Size(width: 100, height: 50))
        renderer.fill(Path(Rect(x: 0, y: 0, width: 10, height: 10)), rule: .winding)
        renderer.beginPage()
        renderer.setAlpha(0.5)
        renderer.fill(Path(Rect(x: 0, y: 0, width: 10, height: 10)), rule: .winding)
        try renderer.finish()
        let bytes = try XCTUnwrap(renderer.data)
        let text = String(decoding: bytes, as: Unicode.ASCII.self)
        XCTAssertTrue(text.hasPrefix("%PDF-1.7\n"))
        XCTAssertTrue(text.hasSuffix("%%EOF\n"))
        let start = try XCTUnwrap(Int(text.components(separatedBy: "startxref\n")[1].components(separatedBy: "\n")[0]))
        let table = String(decoding: bytes[start...], as: Unicode.ASCII.self).components(separatedBy: "\n")
        XCTAssertEqual(table[0], "xref")
        let size = try XCTUnwrap(Int(table[1].dropFirst(2)))
        XCTAssertGreaterThan(size, 6)
        for number in 1 ..< size {
            let entry = table[2 + number]
            XCTAssertEqual(entry.count, 19)
            let offset = try XCTUnwrap(Int(entry.prefix(10)))
            let header = Array("\(number) 0 obj\n".utf8)
            XCTAssertEqual(Array(bytes[offset ..< offset + header.count]), header)
        }
    }

    func testPages() throws {
        let text = try document {
            $0.beginPage()
            $0.endPage()
            $0.beginPage(size: Size(width: 612, height: 792))
            $0.beginPage()
        }
        XCTAssertTrue(text.contains("/Count 3"))
        XCTAssertEqual(count("/MediaBox [0 0 100 50]", in: text), 1)
        XCTAssertEqual(count("/MediaBox [0 0 612 792]", in: text), 2)
    }

    /// A document has at least one page.
    func testEmptyDocument() throws {
        XCTAssertTrue(try document { _ in }.contains("/Count 1"))
    }

    /// Nothing is drawn, and nothing is written again, once it is finished.
    func testFinishedOnce() throws {
        var writes = 0
        let renderer = PDFRenderer(size: Size(width: 10, height: 10)) { _ in writes += 1 }
        try renderer.finish()
        let data = renderer.data
        renderer.fill(Path(Rect(x: 0, y: 0, width: 10, height: 10)), rule: .winding)
        renderer.beginPage()
        try renderer.finish()
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(renderer.data, data)
    }

    func testWriteError() {
        struct Full: Error { }
        let renderer = PDFRenderer(size: Size(width: 10, height: 10)) { _ in throw Full() }
        XCTAssertThrowsError(try renderer.finish()) { error in
            guard case SilicaError.writeError = error else { return XCTFail("\(error)") }
        }
    }

    /// Saves are balanced by restores on every page, whatever is left open.
    func testBalancedStates() throws {
        let text = try document {
            $0.restoreState()
            $0.saveState()
            $0.saveState()
            $0.clip(to: Path(Rect(x: 0, y: 0, width: 5, height: 5)), rule: .winding)
            $0.beginTransparencyLayer(in: nil)
            $0.saveState()
            $0.fill(Path(Rect(x: 0, y: 0, width: 10, height: 10)), rule: .winding)
            $0.beginPage()
            $0.resetClip()
            $0.restoreState()
            $0.fill(Path(Rect(x: 0, y: 0, width: 10, height: 10)), rule: .winding)
        }
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.filter { $0 == "q" }.count, lines.filter { $0 == "Q" }.count)
    }

    /// Numbers have no exponent, which PDF doesn't read.
    func testNumbers() throws {
        let text = try document {
            $0.fill(Path(Rect(x: 1e-9, y: -0.5, width: 1e20, height: 2.25)), rule: .evenOdd)
        }
        XCTAssertTrue(text.contains("0 -0.5 m\n1000000000 -0.5 l\n1000000000 1.75 l\n0 1.75 l\nh\nf*"), text)
    }

    /// An image used twice is in the document once, with its opacity apart.
    func testImageWrittenOnce() throws {
        let image = Image(width: 1, height: 1, data: Data([128, 0, 0, 128]))
        let text = try document {
            $0.draw(image, in: Rect(x: 0, y: 0, width: 10, height: 10))
            $0.draw(image, in: Rect(x: 20, y: 0, width: 10, height: 10))
        }
        XCTAssertEqual(count("/Subtype /Image", in: text), 2)
        XCTAssertEqual(count("/SMask", in: text), 1)
        XCTAssertEqual(count(" Do\n", in: text), 2)
    }

    /// Stops at one place are a sharp edge, and the end colors reach the ends.
    func testGradientStops() throws {
        let text = try document {
            $0.drawLinearGradient(Gradient(stops: [.init(color: .red, location: 0.25), .init(color: .blue, location: 0.5),
                                                   .init(color: .green, location: 0.5)]),
                                  start: Point(x: 0, y: 0), end: Point(x: 100, y: 0), options: .drawsAfterEndLocation)
        }
        XCTAssertTrue(text.contains("/Bounds [0.25 0.5]"), text)
        XCTAssertTrue(text.contains("/Extend [false true]"))
    }
}
