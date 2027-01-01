//
//  Onyx2DTests.swift
//  SilicaOnyx2DTests
//
//  Created by Alsey Coleman Miller on 12/19/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if Onyx2D
import XCTest
import Foundation
import Silica
import SilicaOnyx2D
import SilicaTestSupport

/// Pixel tests for the Onyx2D renderer, which is pure Swift and runs on every host platform.
final class Onyx2DTests: XCTestCase {

    override func setUp() {
        super.setUp()
        Onyx2DBackend.register()
    }

    private func context(_ width: Double, _ height: Double, scale: Double = 1) throws -> GraphicsContext {
        let renderer = try XCTUnwrap(Onyx2DRenderer(size: Size(width: width, height: height), scale: scale))
        return GraphicsContext(renderer)
    }

    /// The premultiplied RGBA of a pixel.
    private func pixel(_ context: GraphicsContext, _ x: Int, _ y: Int) throws -> [UInt8] {
        let image = try XCTUnwrap(context.makeImage())
        let o = y * image.bytesPerRow + x * 4
        return [UInt8](image.data[o ..< o + 4])
    }

    func testReplacePixelsDuringTransparencyLayer() throws {
        let renderer = try XCTUnwrap(Onyx2DRenderer(size: Size(width: 2, height: 1)))
        let context = GraphicsContext(renderer)
        context.beginTransparencyLayer()
        context.fillColor = .black
        context.fill(Rect(x: 0, y: 0, width: 1, height: 1))
        context.concatenate(AffineTransform(scaleX: 0, y: 0))

        let pixels = Data([255, 0, 0, 255, 0, 0, 255, 255])
        XCTAssertTrue(renderer.replacePixels(pixels))
        XCTAssertFalse(renderer.replacePixels(Data([0])))
        XCTAssertEqual(renderer.makeImage()?.data, pixels)

        context.endTransparencyLayer()
        XCTAssertEqual(renderer.makeImage()?.data, Data([0, 0, 0, 255, 0, 0, 255, 255]))
    }

    func testSolidRectangle() throws {
        let c = try context(20, 20)
        c.fillColor = Color(red: 1, green: 0, blue: 0)
        c.fill(Rect(x: 5, y: 5, width: 10, height: 10))
        XCTAssertEqual(try pixel(c, 10, 10), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(c, 4, 10), [0, 0, 0, 0])
        XCTAssertEqual(try pixel(c, 15, 10), [0, 0, 0, 0])
        XCTAssertEqual(try pixel(c, 5, 5), [255, 0, 0, 255])
    }

    func testEdgesAreAntialiased() throws {
        let c = try context(10, 10)
        c.fillColor = .black
        c.fill(Rect(x: 2.5, y: 2, width: 5, height: 5))
        let half = try pixel(c, 2, 4)
        XCTAssertEqual(Int(half[3]), 128, accuracy: 2)
        XCTAssertEqual(try pixel(c, 3, 4)[3], 255)
        // A diagonal edge has partial coverage along it.
        let d = try context(10, 10)
        d.fillColor = .black
        var triangle = Path()
        triangle.move(to: Point(x: 0, y: 0))
        triangle.addLine(to: Point(x: 10, y: 0))
        triangle.addLine(to: Point(x: 0, y: 10))
        triangle.closeSubpath()
        d.fill(triangle, with: .black)
        let edge = try pixel(d, 4, 5)
        XCTAssertGreaterThan(edge[3], 0)
        XCTAssertLessThan(edge[3], 255)
    }

    func testNoAntialiasing() throws {
        let c = try context(10, 10)
        c.shouldAntialias = false
        c.fillColor = .black
        c.fill(Rect(x: 2.5, y: 2, width: 5, height: 5))
        for x in 0 ..< 10 { let a = try pixel(c, x, 4)[3]; XCTAssertTrue(a == 0 || a == 255) }
    }

    func testFillRules() throws {
        var donut = Path(Rect(x: 0, y: 0, width: 20, height: 20))
        donut.addRect(Rect(x: 5, y: 5, width: 10, height: 10))
        let winding = try context(20, 20)
        winding.fill(donut, with: .black, rule: .winding)
        XCTAssertEqual(try pixel(winding, 10, 10)[3], 255)
        let evenOdd = try context(20, 20)
        evenOdd.fill(donut, with: .black, rule: .evenOdd)
        XCTAssertEqual(try pixel(evenOdd, 10, 10)[3], 0)
        XCTAssertEqual(try pixel(evenOdd, 2, 2)[3], 255)
    }

    func testStrokeWidthAndCaps() throws {
        let c = try context(30, 10)
        var line = Path()
        line.move(to: Point(x: 5, y: 5))
        line.addLine(to: Point(x: 25, y: 5))
        c.stroke(line, with: .black, style: StrokeStyle(lineWidth: 4, lineCap: .butt))
        XCTAssertEqual(try pixel(c, 15, 3)[3], 255)
        XCTAssertEqual(try pixel(c, 15, 7)[3], 0)
        XCTAssertEqual(try pixel(c, 3, 5)[3], 0)
        let square = try context(30, 10)
        square.stroke(line, with: .black, style: StrokeStyle(lineWidth: 4, lineCap: .square))
        XCTAssertEqual(try pixel(square, 3, 5)[3], 255)
    }

    func testDashes() throws {
        let c = try context(40, 10)
        var line = Path()
        line.move(to: Point(x: 0, y: 5))
        line.addLine(to: Point(x: 40, y: 5))
        c.stroke(line, with: .black, style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
        XCTAssertEqual(try pixel(c, 2, 5)[3], 255)
        XCTAssertEqual(try pixel(c, 7, 5)[3], 0)
        XCTAssertEqual(try pixel(c, 12, 5)[3], 255)
    }

    func testClipAndAlpha() throws {
        let c = try context(20, 20)
        c.clip(to: Rect(x: 0, y: 0, width: 10, height: 20))
        c.alpha = 0.5
        c.fillColor = .black
        c.fill(Rect(x: 0, y: 0, width: 20, height: 20))
        XCTAssertEqual(Int(try pixel(c, 5, 5)[3]), 128, accuracy: 1)
        XCTAssertEqual(try pixel(c, 15, 5)[3], 0)
    }

    func testBlendModes() throws {
        let c = try context(10, 10)
        c.fillColor = Color(red: 1, green: 0.5, blue: 0)
        c.fill(Rect(x: 0, y: 0, width: 10, height: 10))
        c.blendMode = .multiply
        c.fillColor = Color(red: 0.5, green: 0.5, blue: 1)
        c.fill(Rect(x: 0, y: 0, width: 10, height: 10))
        let p = try pixel(c, 5, 5)
        XCTAssertEqual(Int(p[0]), 128, accuracy: 2)
        XCTAssertEqual(Int(p[1]), 64, accuracy: 2)
        XCTAssertEqual(p[2], 0)
        let out = try context(10, 10)
        out.fillColor = .black
        out.fill(Rect(x: 0, y: 0, width: 10, height: 10))
        out.blendMode = .clear
        out.fill(Rect(x: 0, y: 0, width: 5, height: 10))
        XCTAssertEqual(try pixel(out, 2, 5)[3], 0)
        XCTAssertEqual(try pixel(out, 7, 5)[3], 255)
    }

    func testGradient() throws {
        let c = try context(100, 10)
        let gradient = Gradient(colors: [.black, .white])
        c.drawLinearGradient(gradient, start: Point(x: 0, y: 0), end: Point(x: 100, y: 0), options: [])
        XCTAssertEqual(Int(try pixel(c, 50, 5)[0]), 128, accuracy: 4)
        XCTAssertLessThan(try pixel(c, 5, 5)[0], 30)
        XCTAssertGreaterThan(try pixel(c, 95, 5)[0], 225)
    }

    func testTransparencyLayerAndShadow() throws {
        let layered = try context(40, 40)
        layered.alpha = 0.5
        layered.beginTransparencyLayer()
        layered.fillColor = .black
        layered.fill(Rect(x: 0, y: 0, width: 20, height: 20))
        layered.fill(Rect(x: 10, y: 10, width: 20, height: 20))
        layered.endTransparencyLayer()
        // Overlapping shapes in a layer composite once.
        XCTAssertEqual(Int(try pixel(layered, 15, 15)[3]), 128, accuracy: 2)
        let shadowed = try context(40, 40)
        shadowed.setShadow(offset: Size(width: 6, height: 6), blur: 0, color: Color(white: 0, alpha: 1))
        shadowed.fillColor = .white
        shadowed.fill(Rect(x: 5, y: 5, width: 10, height: 10))
        XCTAssertEqual(try pixel(shadowed, 18, 18)[3], 255)
        XCTAssertEqual(try pixel(shadowed, 30, 30)[3], 0)
    }

    /// A tile a pixel red and a pixel blue, repeated, is where its transform puts it whatever the context's is.
    func testPatterns() throws {
        let renderer = try XCTUnwrap(Onyx2DRenderer(size: Size(width: 8, height: 4), scale: 1))
        let tile = Image(width: 2, height: 1, data: Data([255, 0, 0, 255, 0, 0, 255, 255]))
        let pattern = try XCTUnwrap(Onyx2DPattern(tile, tileToBase: AffineTransform(translationX: 1, y: 0)))
        let c = GraphicsContext(renderer)
        c.translateBy(x: 0, y: 1)
        renderer.setFillPattern(pattern)
        c.fill(Rect(x: 0, y: 0, width: 8, height: 1))
        XCTAssertEqual(try pixel(c, 0, 1), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(c, 1, 1), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(c, 4, 1), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(c, 1, 0), [0, 0, 0, 0])
        // A color takes the pattern's place.
        renderer.setFillColor(.black)
        c.fill(Rect(x: 0, y: 0, width: 8, height: 1))
        XCTAssertEqual(try pixel(c, 1, 1), [0, 0, 0, 255])
        // All over, within the clip.
        c.clip(to: Path(Rect(x: 0, y: 1, width: 2, height: 1)))
        renderer.paint(pattern)
        XCTAssertEqual(try pixel(c, 1, 2), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(c, 2, 2), [0, 0, 0, 0])
        XCTAssertNil(Onyx2DPattern(tile, tileToBase: AffineTransform(scaleX: 0, y: 1)))
    }

    /// A mask lets through what its bytes say, and nothing outside its rectangle.
    func testClipToMask() throws {
        let renderer = try XCTUnwrap(Onyx2DRenderer(size: Size(width: 6, height: 4), scale: 1))
        let c = GraphicsContext(renderer)
        renderer.saveState()
        renderer.clip(toMask: [255, 0, 128, 255], width: 2, height: 2, in: Rect(x: 0, y: 0, width: 4, height: 4))
        renderer.setFillColor(.black)
        renderer.fill(Path(Rect(x: 0, y: 0, width: 6, height: 4)), rule: .winding)
        XCTAssertEqual(try pixel(c, 1, 1)[3], 255)
        XCTAssertEqual(try pixel(c, 2, 1)[3], 0)
        XCTAssertEqual(try pixel(c, 1, 2)[3], 128)
        XCTAssertEqual(try pixel(c, 3, 3)[3], 255)
        XCTAssertEqual(try pixel(c, 5, 3)[3], 0)
        renderer.restoreState()
        renderer.fill(Path(Rect(x: 5, y: 3, width: 1, height: 1)), rule: .winding)
        XCTAssertEqual(try pixel(c, 5, 3)[3], 255)
    }

    /// The renderer says which rows were painted, and its pixels can be changed in place.
    func testChangedRows() throws {
        let renderer = try XCTUnwrap(Onyx2DRenderer(size: Size(width: 4, height: 8), scale: 1))
        XCTAssertNil(renderer.takeChangedRows())
        renderer.fill(Path(Rect(x: 0, y: 2, width: 4, height: 1)), rule: .winding)
        renderer.fill(Path(Rect(x: 0, y: 4, width: 4, height: 1)), rule: .winding)
        // All the rows painted, and maybe one beside them the painting just reaches.
        let rows = try XCTUnwrap(renderer.takeChangedRows())
        XCTAssertEqual(rows.clamped(to: 2 ..< 5), 2 ..< 5)
        XCTAssertEqual(rows.clamped(to: 1 ..< 6), rows)
        XCTAssertNil(renderer.takeChangedRows())
        renderer.withUnsafeMutablePixels { $0[0] = 9; $0[3] = 9 }
        XCTAssertNil(renderer.takeChangedRows())
        XCTAssertEqual(renderer.makeImage()?.data.first, 9)
        // A transparency layer's painting reaches the bitmap as the layer ends.
        renderer.beginTransparencyLayer(in: nil)
        renderer.fill(Path(Rect(x: 0, y: 0, width: 4, height: 1)), rule: .winding)
        XCTAssertNil(renderer.takeChangedRows())
        renderer.endTransparencyLayer()
        XCTAssertNotNil(renderer.takeChangedRows())
    }

    /// Names, boxes and tables of the font the C API's conformance programs use.
    func testFontTables() throws {
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Conformance/CoreGraphics/fonts")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: fonts.path).first { $0.hasSuffix(".ttf") })
        let face = try XCTUnwrap(Onyx2DBackend.fontFace(file: fonts.appendingPathComponent(file).path, index: 0) as? Onyx2DFontFace)
        let letter = face.glyph(for: "A")
        XCTAssertEqual(face.glyphName(of: letter), "A")
        XCTAssertEqual(face.glyph(named: "A"), letter)
        XCTAssertEqual(face.glyph(named: "no such glyph"), 0)
        XCTAssertNil(face.glyphName(of: .max))
        let box = face.boundingBox(of: letter)
        XCTAssertGreaterThan(box.height, 0)
        XCTAssertGreaterThanOrEqual(face.boundingBox.height, box.height)
        XCTAssertEqual(face.boundingBox(of: face.glyph(for: " ")), .zero)
        XCTAssertGreaterThan(face.capitalTop, face.smallTop)
        XCTAssertEqual(face.table(0x6865_6164)?.count, 54) // 'head'
        XCTAssertNil(face.table(0))
    }

    func testPNGRoundTrip() throws {
        let c = try context(16, 16)
        c.fillColor = Color(red: 0.2, green: 0.4, blue: 0.9)
        c.fill(Rect(x: 2, y: 2, width: 8, height: 8))
        let image = try XCTUnwrap(c.makeImage())
        let png = try XCTUnwrap(image.pngData())
        let decoded = try XCTUnwrap(Image(png: png))
        XCTAssertEqual(decoded.width, 16)
        XCTAssertEqual([UInt8](decoded.data), [UInt8](image.data))
    }

    func testSharedDrawings() throws {
        let directory = TestPath.testData
        let drawings: [(String, (GraphicsContext) -> Void, Double, Double)] = [
            ("simple", { TestStyleKit.drawSimpleShapes(in: $0) }, 240, 120),
            ("advanced", { TestStyleKit.drawAdvancedShapes(in: $0) }, 240, 240),
            ("logo", { TestStyleKit.drawSwiftLogo(in: $0) }, 100, 100),
        ]
        for (name, draw, width, height) in drawings {
            let c = try context(width, height, scale: 2)
            draw(c)
            let image = try XCTUnwrap(c.makeImage())
            let png = try XCTUnwrap(image.pngData())
            try png.write(to: URL(fileURLWithPath: directory + "onyx2d-\(name).png"))
            XCTAssertTrue([UInt8](image.data).contains { $0 != 0 }, name)
        }
    }

    func testTextFromSystemFont() throws {
        let path = "/System/Library/Fonts/Supplemental/Arial.ttf"
        guard FileManager.default.fileExists(atPath: path),
              let font = Font(file: path, index: 0, size: 24) else { throw XCTSkip("no system font") }
        XCTAssertGreaterThan(font.ascent, 15)
        let c = try context(120, 40)
        c.fillColor = .black
        c.font = font
        c.draw("Hello", at: Point(x: 4, y: 4))
        let image = try XCTUnwrap(c.makeImage())
        XCTAssertTrue([UInt8](image.data).enumerated().contains { $0.offset % 4 == 3 && $0.element > 0 })
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: TestPath.testData + "onyx2d-text.png"))
    }
}
#endif
