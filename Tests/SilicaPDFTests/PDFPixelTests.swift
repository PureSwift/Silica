//
//  PDFPixelTests.swift
//  SilicaPDFTests
//
//  Created by Alsey Coleman Miller on 1/2/27.
//  Copyright © 2027 PureSwift. All rights reserved.
//

#if canImport(CoreGraphics) && Onyx2D
import XCTest
import CoreGraphics
import Foundation
import Silica
import SilicaOnyx2D
import SilicaPDF
import SilicaTestSupport

/// Documents drawn by Core Graphics' PDF reader, which shares nothing with the
/// writer, and compared with the same drawing in an Onyx2D bitmap.
final class PDFPixelTests: XCTestCase {

    override func setUp() {
        super.setUp()
        Onyx2DBackend.register()
    }

    private struct Bitmap {
        let width: Int
        let bytes: [UInt8]
        subscript(x: Int, y: Int) -> [Int] { (0 ..< 3).map { Int(bytes[(y * width + x) * 4 + $0]) } }
    }

    /// A page of a finished document on white.
    private func page(_ number: Int = 1, of renderer: PDFRenderer) throws -> Bitmap {
        let data = Foundation.Data(try XCTUnwrap(renderer.data)) as CFData
        let document = try XCTUnwrap(CGDataProvider(data: data).flatMap { CGPDFDocument($0) })
        let page = try XCTUnwrap(document.page(at: number))
        let box = page.getBoxRect(.mediaBox)
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8,
                                              bytesPerRow: Int(box.width) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(box)
        context.drawPDFPage(page)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Bitmap(width: context.width, bytes: Array(UnsafeBufferPointer(start: pixels, count: context.bytesPerRow * context.height)))
    }

    private func drawn(_ size: Size, _ draw: (GraphicsContext) -> Void) throws -> Bitmap {
        let renderer = PDFRenderer(size: size)
        draw(GraphicsContext(renderer))
        try renderer.finish()
        return try page(of: renderer)
    }

    /// Draws the same into a PDF and a bitmap. Edges differ by how each
    /// antialiases, so what is compared is the share of pixels far apart.
    private func compare(_ name: String, _ size: Size, tolerance: Double = 0.01, _ draw: (GraphicsContext) -> Void) throws {
        let pdf = try drawn(size, draw)
        let renderer = try XCTUnwrap(Onyx2DRenderer(size: size, scale: 1))
        let context = GraphicsContext(renderer)
        context.fillColor = .white
        context.fill(Rect(x: 0, y: 0, width: size.width, height: size.height))
        context.fillColor = .black
        draw(context)
        let image = try XCTUnwrap(context.makeImage())
        let bitmap = Bitmap(width: image.width, bytes: [UInt8](image.data))
        XCTAssertEqual(pdf.bytes.count, bitmap.bytes.count)
        var different = 0, marked = 0
        for y in 0 ..< Int(size.height) {
            for x in 0 ..< Int(size.width) {
                if zip(pdf[x, y], bitmap[x, y]).contains(where: { abs($0 - $1) > 64 }) { different += 1 }
                if bitmap[x, y] != [255, 255, 255] { marked += 1 }
            }
        }
        XCTAssertGreaterThan(marked, 0, "\(name) draws nothing")
        XCTAssertLessThan(Double(different) / (size.width * size.height), tolerance, name)
    }

    private func assertColor(_ found: [Int], _ expected: [Int], _ message: String = "", line: UInt = #line) {
        XCTAssertTrue(zip(found, expected).allSatisfy { abs($0 - $1) <= 4 }, "\(found) is not \(expected) \(message)", line: line)
    }

    func testStyleKit() throws {
        try compare("simple shapes", Size(width: 240, height: 120)) { TestStyleKit.drawSimpleShapes(in: $0) }
        try compare("advanced shapes", Size(width: 240, height: 120), tolerance: 0.03) { TestStyleKit.drawAdvancedShapes(in: $0) }
        try compare("logo", Size(width: 200, height: 200)) {
            TestStyleKit.drawSwiftLogo(in: $0, frame: Rect(x: 0, y: 0, width: 200, height: 200))
        }
    }

    func testText() throws {
        let font = try XCTUnwrap(Font(name: "Helvetica", size: 32) ?? Font(name: "Arial", size: 32))
        let layout = font.layout("PDF gq")
        try compare("text", Size(width: 160, height: 60), tolerance: 0.02) { context in
            for run in layout.runs {
                context.renderer.draw(run.glyphs, at: run.positions.map { Point(x: $0.x + 10, y: $0.y + 40) },
                                      font: run.font, textMatrix: .identity, mode: .fill)
            }
        }
    }

    /// The origin is at the top left, and transforms apply in order.
    func testPlacement() throws {
        let bitmap = try drawn(Size(width: 40, height: 20)) {
            $0.fillColor = .red
            $0.fill(Rect(x: 0, y: 0, width: 5, height: 5))
            $0.translateBy(x: 20, y: 10)
            $0.scaleBy(x: 2, y: 2)
            $0.fillColor = .blue
            $0.fill(Rect(x: 0, y: 0, width: 5, height: 5))
        }
        assertColor(bitmap[2, 2], [255, 0, 0])
        assertColor(bitmap[2, 17], [255, 255, 255])
        assertColor(bitmap[21, 11], [0, 0, 255])
        assertColor(bitmap[29, 19], [0, 0, 255])
        assertColor(bitmap[31, 11], [255, 255, 255])
    }

    /// An image's first row is at the top, and its pixels' opacity counts.
    func testImage() throws {
        let image = Image(width: 1, height: 2, data: Foundation.Data([255, 0, 0, 255, 0, 0, 128, 128]))
        let bitmap = try drawn(Size(width: 20, height: 20)) {
            $0.interpolationQuality = .none
            $0.draw(image, in: Rect(x: 0, y: 0, width: 20, height: 20))
        }
        assertColor(bitmap[10, 3], [255, 0, 0])
        assertColor(bitmap[10, 16], [127, 127, 255])
    }

    /// A layer's alpha applies to what it holds as one.
    func testLayerAlpha() throws {
        let bitmap = try drawn(Size(width: 30, height: 10)) {
            $0.setAlpha(0.5)
            $0.beginTransparencyLayer()
            $0.fillColor = .red
            $0.fill(Rect(x: 0, y: 0, width: 20, height: 10))
            $0.fillColor = .blue
            $0.fill(Rect(x: 10, y: 0, width: 20, height: 10))
            $0.endTransparencyLayer()
        }
        assertColor(bitmap[5, 5], [255, 127, 127])
        assertColor(bitmap[15, 5], [127, 127, 255], "the red under the blue shows")
        assertColor(bitmap[25, 5], [127, 127, 255])
    }

    /// A shadow's offset is down the page, whatever the transform.
    func testShadow() throws {
        for isLayer in [false, true] {
            let bitmap = try drawn(Size(width: 40, height: 40)) {
                $0.renderer.concatenate(AffineTransform(a: 2, b: 0, c: 0, d: -2, tx: 0, ty: 40))
                $0.renderer.setShadow(Shadow(offset: Size(width: 10, height: 10), blur: 0, color: .green))
                if isLayer { $0.beginTransparencyLayer() }
                $0.fillColor = .red
                $0.fill(Rect(x: 2, y: 10, width: 5, height: 5))
                if isLayer { $0.endTransparencyLayer() }
            }
            assertColor(bitmap[6, 12], [255, 0, 0], "layer: \(isLayer)")
            assertColor(bitmap[21, 27], [0, 255, 0], "layer: \(isLayer)")
            assertColor(bitmap[21, 12], [255, 255, 255], "layer: \(isLayer)")
        }
    }

    /// A gradient fades where its colors do.
    func testGradientOpacity() throws {
        let gradient = Gradient(colors: [.red, Color(red: 1, green: 0, blue: 0, alpha: 0)])
        let bitmap = try drawn(Size(width: 100, height: 10)) {
            $0.renderer.drawLinearGradient(gradient, start: Point(x: 0, y: 0), end: Point(x: 100, y: 0), options: [])
        }
        XCTAssertLessThan(bitmap[2, 5][1], 20)
        XCTAssertEqual(Double(bitmap[50, 5][1]), 128, accuracy: 12)
        XCTAssertGreaterThan(bitmap[97, 5][1], 235)
    }

    func testRadialGradient() throws {
        try compare("radial gradient", Size(width: 60, height: 60)) {
            $0.renderer.drawRadialGradient(Gradient(colors: [.red, .blue]), startCenter: Point(x: 30, y: 30), startRadius: 0,
                                           endCenter: Point(x: 30, y: 30), endRadius: 25, options: [])
        }
    }

    /// Taking the clip off keeps the transform, and lasts until the state is restored.
    func testResetClip() throws {
        let bitmap = try drawn(Size(width: 40, height: 10)) {
            $0.renderer.clip(to: Path(Rect(x: 0, y: 0, width: 10, height: 10)), rule: .winding)
            $0.renderer.saveState()
            $0.renderer.concatenate(AffineTransform(translationX: 20, y: 0))
            $0.renderer.resetClip()
            $0.fillColor = .red
            $0.fill(Rect(x: 0, y: 0, width: 10, height: 10))
            $0.renderer.restoreState()
            $0.fillColor = .blue
            $0.fill(Rect(x: 0, y: 0, width: 20, height: 10))
        }
        assertColor(bitmap[25, 5], [255, 0, 0])
        assertColor(bitmap[5, 5], [0, 0, 255])
        assertColor(bitmap[15, 5], [255, 255, 255])
    }

    /// The state in effect carries on to the next page.
    func testStateAcrossPages() throws {
        let renderer = PDFRenderer(size: Size(width: 20, height: 10))
        renderer.saveState()
        renderer.concatenate(AffineTransform(translationX: 10, y: 0))
        renderer.setFillColor(.red)
        renderer.fill(Path(Rect(x: 0, y: 0, width: 5, height: 10)), rule: .winding)
        renderer.beginPage()
        renderer.fill(Path(Rect(x: 0, y: 0, width: 5, height: 10)), rule: .winding)
        try renderer.finish()
        for number in 1 ... 2 {
            let bitmap = try page(number, of: renderer)
            assertColor(bitmap[12, 5], [255, 0, 0], "page \(number)")
            assertColor(bitmap[2, 5], [255, 255, 255], "page \(number)")
        }
    }
}
#endif
