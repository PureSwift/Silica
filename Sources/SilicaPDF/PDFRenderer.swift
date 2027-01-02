//
//  PDFRenderer.swift
//  SilicaPDF
//
//  Created by Alsey Coleman Miller on 1/2/27.
//  Copyright © 2027 PureSwift. All rights reserved.
//

#if canImport(Silica)
import Silica
#endif

/// A renderer that writes a PDF document in pure Swift.
///
/// Shapes, gradients, images and layers stay what they are in the document,
/// so a page prints at the printer's resolution. What PDF has no way to say is
/// drawn as near as it can be:
///
/// - Glyphs are drawn as shapes, from faces that give them (`OutlinedFontFace`),
///   so text can't be selected. Glyphs of other faces aren't drawn.
/// - Shadows are sharp: a PDF has no blur. Gradients cast none.
/// - Blend modes past `luminosity`, which Porter and Duff's operators make,
///   draw as `normal`.
/// - `clear(_:)` paints a page white, and does nothing in a layer.
/// - Antialiasing is the viewer's.
public final class PDFRenderer: Renderer {

    /// The size of the page being drawn, or of the next one, in points.
    public private(set) var size: Size

    /// Writes the finished document somewhere; nil to leave it in `data`.
    private let write: (([UInt8]) throws -> Void)?

    private var document = PDFDocument()

    /// What is being drawn into: the page, and a layer over it for each that began.
    private var canvases: [Canvas] = [Canvas()]

    private var isPageOpen = false

    /// The finished document, and nil before.
    public private(set) var data: [UInt8]?

    /// Graphics state objects made so far, by what they set.
    private var graphicsStates: [String: PDFDocument.Reference] = [:]

    /// Images written so far. They are kept so that no other takes their place.
    private var images: [(image: Image, isSmooth: Bool, object: PDFDocument.Reference)] = []

    /// A document `size` points a page. `data` has it once it is finished,
    /// when it is also given to `write`.
    public init(size: Size, write: (([UInt8]) throws -> Void)? = nil) {
        self.size = size
        self.write = write
    }

    // MARK: - Graphics State

    public func saveState() {
        canvas.levels.append(Level(saving: level))
        emit { $0.open("q") }
    }

    public func restoreState() {
        guard canvas.levels.count > 1 else { return }
        let restored = canvas.levels.removeLast()
        // A level that began again from the page's own state left the ones before it closed.
        emit { restored.startsAfresh ? $0.replay() : $0.close() }
    }

    public func concatenate(_ transform: AffineTransform) {
        level.transform = transform.concatenating(level.transform)
        level.operations.append(.concatenate(transform))
        emit { $0.content.concatenate(transform) }
    }

    public func setAlpha(_ alpha: Double) {
        level.state.alpha = min(max(alpha, 0), 1)
    }

    public func setBlendMode(_ mode: BlendMode) {
        level.state.blendMode = mode
    }

    public func setShouldAntialias(_ shouldAntialias: Bool) { }

    public func setFillColor(_ color: Color) {
        level.state.fillColor = color.clamped
    }

    public func setStrokeColor(_ color: Color) {
        level.state.strokeColor = color.clamped
    }

    public func setStrokeStyle(_ style: StrokeStyle) {
        level.state.strokeStyle = style
    }

    public func setShadow(_ shadow: Shadow?) {
        level.state.shadow = shadow
    }

    public func setInterpolationQuality(_ quality: InterpolationQuality) {
        level.state.interpolation = quality
    }

    public func clip(to path: Path, rule: FillRule) {
        level.operations.append(.clip(path, rule))
        emit { $0.content.clip(to: path, rule: rule) }
    }

    public func resetClip() {
        // A PDF only ever narrows its clip, so the state is made again without one.
        level.startsAfresh = true
        level.operations = [.concatenate(level.transform)]
        emit { $0.replay() }
    }

    // MARK: - Painting

    public func fill(_ path: Path, rule: FillRule) {
        guard openPage() else { return }
        let state = level.state
        func paint() {
            if canvas.content.construct(path) { canvas.content.append(rule == .evenOdd ? "f*" : "f") }
        }
        drawShadow(of: state.fillColor) {
            use(fill: $0, alpha: state.alpha * $0.alpha, state.blendMode)
            paint()
        }
        use(fill: state.fillColor, alpha: state.alpha * state.fillColor.alpha, state.blendMode)
        paint()
    }

    public func stroke(_ path: Path) {
        guard openPage(), level.state.strokeStyle.lineWidth > 0 else { return }
        let state = level.state
        func paint() {
            if canvas.content.construct(path) { canvas.content.append("S") }
        }
        drawShadow(of: state.strokeColor) {
            use(stroke: $0, alpha: state.alpha * $0.alpha, state.blendMode)
            paint()
        }
        use(stroke: state.strokeColor, alpha: state.alpha * state.strokeColor.alpha, state.blendMode)
        paint()
    }

    public func clear(_ rect: Rect) {
        guard openPage(), canvases.count == 1 else { return }
        use(fill: .white, alpha: 1, .normal)
        if canvas.content.construct(Path(rect)) { canvas.content.append("f") }
    }

    public func draw(_ image: Image, in rect: Rect) {
        guard openPage(), image.width > 0, image.height > 0, !rect.isEmpty else { return }
        let state = level.state
        let object = self.object(for: image, isSmooth: state.interpolation != .none)
        // An image fills the unit square with its first row at the top, where y points up.
        let box = rect.standardized
        let place = AffineTransform(a: box.size.width, b: 0, c: 0, d: -box.size.height,
                                    tx: box.origin.x, ty: box.origin.y + box.size.height)
        func paint(_ content: inout PDFContent) {
            let name = content.name("XObject", object)
            content.append("q")
            content.concatenate(place)
            content.append("\(name) Do")
            content.append("Q")
        }
        if state.shadow != nil {
            var mask = PDFContent()
            paint(&mask)
            drawShadow(ofForm: form(mask, in: box))
        }
        use(alpha: state.alpha, state.blendMode)
        paint(&canvas.content)
    }

    public func drawLinearGradient(_ gradient: Gradient, start: Point, end: Point, options: GradientOptions) {
        guard start != end else { return }
        drawGradient(gradient, options, type: 2, coordinates: [start.x, start.y, end.x, end.y])
    }

    public func drawRadialGradient(_ gradient: Gradient, startCenter: Point, startRadius: Double,
                                   endCenter: Point, endRadius: Double, options: GradientOptions) {
        guard startCenter != endCenter || startRadius != endRadius else { return }
        drawGradient(gradient, options, type: 3, coordinates: [startCenter.x, startCenter.y, max(startRadius, 0),
                                                               endCenter.x, endCenter.y, max(endRadius, 0)])
    }

    public func draw(_ glyphs: [Glyph], at positions: [Point], font: Font, textMatrix: AffineTransform, mode: TextDrawingMode) {
        guard let face = font.face as? any OutlinedFontFace, font.size > 0, mode != .invisible else { return }
        var elements: [Path.Element] = []
        for (glyph, position) in zip(glyphs, positions) {
            guard let outline = face.path(of: glyph) else { continue }
            let place = AffineTransform(scaleX: font.size, y: font.size).concatenating(textMatrix.linear)
                .concatenating(AffineTransform(translationX: position.x, y: position.y))
            elements += outline.elements.map { $0.applying(place) }
        }
        let path = Path(elements: elements)
        switch mode {
        case .fill, .fillClip, .fillStroke, .fillStrokeClip: fill(path, rule: .winding)
        case .stroke, .strokeClip, .invisible, .clip: break
        }
        switch mode {
        case .stroke, .strokeClip, .fillStroke, .fillStrokeClip: stroke(path)
        case .fill, .fillClip, .invisible, .clip: break
        }
        switch mode {
        case .fillClip, .strokeClip, .fillStrokeClip, .clip: clip(to: path, rule: .winding)
        case .fill, .stroke, .fillStroke, .invisible: break
        }
    }

    // MARK: - Layers

    public func beginTransparencyLayer(in rect: Rect?) {
        guard openPage() else { return }
        var layer = Canvas(inside: level, base: deviceTransform, bounds: rect ?? visibleBounds)
        layer.replay()
        canvases.append(layer)
    }

    public func endTransparencyLayer() {
        guard canvases.count > 1 else { return }
        var layer = canvases.removeLast()
        layer.closeAll()
        let object = form(layer.content, in: layer.bounds)
        let state = level.state
        drawShadow(ofForm: object)
        use(alpha: state.alpha, state.blendMode)
        let name = canvas.content.name("XObject", object)
        canvas.content.append("\(name) Do")
    }

    // MARK: - Document

    public func beginPage() {
        endPage()
        _ = openPage()
    }

    /// Starts a page of a size of its own, which the pages after it have too.
    public func beginPage(size: Size) {
        endPage()
        self.size = size
        _ = openPage()
    }

    public func endPage() {
        guard isPageOpen else { return }
        while canvases.count > 1 { endTransparencyLayer() }
        canvas.closeAll()
        document.addPage(size: (size.width, size.height), content: canvas.content.bytes, resources: canvas.content.resources)
        canvas.content = PDFContent()
        isPageOpen = false
    }

    /// Ends the page and writes the document. One nothing was drawn in has an empty page.
    public func finish() throws(SilicaError) {
        guard data == nil else { return }
        if document.pages.isEmpty { _ = openPage() }
        endPage()
        let bytes = document.bytes()
        data = bytes
        do { try write?(bytes) } catch { throw .writeError }
    }

    public func makeImage() -> Image? { nil }
}

// MARK: - State

private extension PDFRenderer {

    var canvas: Canvas {
        get { canvases[canvases.count - 1] }
        _modify { yield &canvases[canvases.count - 1] }
    }

    var level: Level {
        get { canvases[canvases.count - 1].level }
        _modify { yield &canvases[canvases.count - 1].level }
    }

    /// From user space to the page, in points with y pointing down.
    var deviceTransform: AffineTransform { level.transform.concatenating(canvas.base) }

    /// A rectangle of user space that holds the whole page; empty where the transform flattens everything.
    var visibleBounds: Rect {
        guard let inverse = deviceTransform.invertedIfPossible() else { return .zero }
        return Rect(x: 0, y: 0, width: size.width, height: size.height).applying(inverse)
    }

    /// Writes operators if there is a page to write them in. Without one, the
    /// state is only kept, and a page starts with it.
    func emit(_ write: (inout Canvas) -> Void) {
        if isPageOpen { write(&canvas) }
    }

    /// Starts a page if none is open; false once the document is finished.
    func openPage() -> Bool {
        guard data == nil else { return false }
        guard !isPageOpen else { return true }
        isPageOpen = true
        // PDF's y points up from the bottom of the page.
        canvas.content.concatenate(AffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
        canvas.replay()
        return true
    }

    /// Draws between a save and a restore.
    func scoped(_ body: () -> Void) {
        let written = level.written
        canvas.content.append("q")
        body()
        canvas.content.append("Q")
        level.written = written
    }

    func use(alpha: Double, _ mode: BlendMode) {
        let values = "/ca \(PDFNumber.text(alpha)) /CA \(PDFNumber.text(alpha)) /BM /\(mode.pdfName)"
        guard level.written.graphicsState != values else { return }
        level.written.graphicsState = values
        useGraphicsState(values)
    }

    func use(fill color: Color, alpha: Double, _ mode: BlendMode) {
        use(alpha: alpha, mode)
        guard level.written.fillColor != color.opaque else { return }
        level.written.fillColor = color.opaque
        canvas.content.append(color.pdfComponents + " rg")
    }

    func use(stroke color: Color, alpha: Double, _ mode: BlendMode) {
        use(alpha: alpha, mode)
        if level.written.strokeColor != color.opaque {
            level.written.strokeColor = color.opaque
            canvas.content.append(color.pdfComponents + " RG")
        }
        let style = level.state.strokeStyle
        guard level.written.strokeStyle != style else { return }
        level.written.strokeStyle = style
        // Dashes that are all empty, or one that is less, draw a solid line.
        let isDashed = style.dash.allSatisfy { $0 >= 0 } && style.dash.contains { $0 > 0 }
        canvas.content.append("""
            \(PDFNumber.text(style.lineWidth)) w \(style.lineCap.rawValue) J \(style.lineJoin.rawValue) j \
            \(PDFNumber.text(max(style.miterLimit, 1))) M \
            [\(isDashed ? PDFNumber.text(style.dash) : "")] \(isDashed ? PDFNumber.text(style.dashPhase) : "0") d
            """)
    }

    func useGraphicsState(_ values: String) {
        let object: PDFDocument.Reference
        if let made = graphicsStates[values] {
            object = made
        } else {
            object = document.add("<< /Type /ExtGState \(values) >>")
            graphicsStates[values] = object
        }
        let name = canvas.content.name("ExtGState", object)
        canvas.content.append("\(name) gs")
    }
}

// MARK: - Objects

private extension PDFRenderer {

    /// Content as an object of its own, composited as one.
    func form(_ content: PDFContent, in bounds: Rect, colorSpace: String = "/DeviceRGB") -> PDFDocument.Reference {
        document.addStream("""
            /Type /XObject /Subtype /Form /BBox [\(PDFNumber.text([bounds.minX, bounds.minY, bounds.maxX, bounds.maxY]))] \
            /Group << /S /Transparency /CS \(colorSpace) /I true >> /Resources \(content.resources)
            """, content.bytes)
    }

    /// An image's pixels, with their opacity apart.
    func object(for image: Image, isSmooth: Bool) -> PDFDocument.Reference {
        if let made = images.first(where: { $0.image === image && $0.isSmooth == isSmooth }) { return made.object }
        var colors: [UInt8] = [], opacities: [UInt8] = []
        colors.reserveCapacity(image.width * image.height * 3)
        opacities.reserveCapacity(image.width * image.height)
        let pixels = [UInt8](image.data)
        for row in 0 ..< image.height {
            for column in 0 ..< image.width {
                let offset = row * image.bytesPerRow + column * 4
                let alpha = Int(pixels[offset + 3])
                opacities.append(UInt8(alpha))
                for component in 0 ..< 3 {
                    // The pixels are premultiplied, and PDF's aren't.
                    let value = Int(pixels[offset + component])
                    colors.append(alpha == 0 ? 0 : UInt8(min(255, (value * 255 + alpha / 2) / alpha)))
                }
            }
        }
        let shape = "/Type /XObject /Subtype /Image /Width \(image.width) /Height \(image.height) /BitsPerComponent 8 /Interpolate \(isSmooth)"
        var mask = ""
        if opacities.contains(where: { $0 != 255 }) {
            mask = " /SMask \(document.addStream(shape + " /ColorSpace /DeviceGray", opacities)) 0 R"
        }
        let object = document.addStream(shape + " /ColorSpace /DeviceRGB" + mask, colors)
        images.append((image, isSmooth, object))
        return object
    }

    // MARK: Gradients

    func drawGradient(_ gradient: Gradient, _ options: GradientOptions, type: Int, coordinates: [Double]) {
        guard !gradient.stops.isEmpty, openPage() else { return }
        let state = level.state
        let extend = "[\(options.contains(.drawsBeforeStartLocation)) \(options.contains(.drawsAfterEndLocation))]"
        func shading(_ space: String, _ components: (Color) -> String) -> PDFDocument.Reference {
            document.add("""
                << /ShadingType \(type) /ColorSpace \(space) /Coords [\(PDFNumber.text(coordinates))] /Extend \(extend) \
                /Function \(PDFGradientFunction.text(gradient, components)) >>
                """)
        }
        let colors = shading("/DeviceRGB") { $0.clamped.pdfComponents }
        scoped {
            use(alpha: state.alpha, state.blendMode)
            if gradient.stops.contains(where: { $0.color.alpha < 1 }) {
                // A shading has no opacity, so it is drawn through a mask as bright as it is opaque.
                let opacities = shading("/DeviceGray") { PDFNumber.text($0.clamped.alpha) }
                var mask = PDFContent()
                let name = mask.name("Shading", opacities)
                mask.append("\(name) sh")
                useGraphicsState("/SMask << /S /Luminosity /G \(form(mask, in: visibleBounds, colorSpace: "/DeviceGray")) 0 R >>")
            }
            let name = canvas.content.name("Shading", colors)
            canvas.content.append("\(name) sh")
        }
    }

    // MARK: Shadows

    /// The transform that moves what is drawn by a shadow's offset, which the
    /// transform in effect doesn't change.
    func displacement(of shadow: Shadow) -> AffineTransform? {
        guard let inverse = deviceTransform.linear.invertedIfPossible() else { return nil }
        let offset = shadow.offset.applying(inverse)
        return AffineTransform(translationX: offset.width, y: offset.height)
    }

    /// Draws the shadow of something painted in a color, with `body` painting the same in the shadow's.
    func drawShadow(of color: Color, _ body: (Color) -> Void) {
        guard let shadow = level.state.shadow, shadow.color.alpha > 0, color.alpha > 0,
              let displacement = displacement(of: shadow) else { return }
        scoped {
            canvas.content.concatenate(displacement)
            body(shadow.color.clamped.opacity(color.alpha))
        }
    }

    /// Draws the shadow of a form: the shadow's color through a mask as opaque as the form.
    func drawShadow(ofForm form: PDFDocument.Reference) {
        let state = level.state
        guard let shadow = state.shadow, shadow.color.alpha > 0, let displacement = displacement(of: shadow) else { return }
        let page = Path(visibleBounds.offsetBy(dx: -displacement.tx, dy: -displacement.ty))
        scoped {
            canvas.content.concatenate(displacement)
            let color = shadow.color.clamped
            use(fill: color, alpha: state.alpha * color.alpha, state.blendMode)
            useGraphicsState("/SMask << /S /Alpha /G \(form) 0 R >>")
            if canvas.content.construct(page) { canvas.content.append("f") }
        }
    }
}

// MARK: - Model

/// What a renderer was last told to draw with.
private struct DrawingState {
    var alpha = 1.0
    var blendMode = BlendMode.normal
    var fillColor = Color.black
    var strokeColor = Color.black
    var strokeStyle = StrokeStyle()
    var shadow: Shadow?
    var interpolation = InterpolationQuality.default
}

/// What a content stream last set, so that nothing is set twice; nil where it isn't known.
private struct WrittenState {
    var graphicsState: String?
    var fillColor: Color?
    var strokeColor: Color?
    var strokeStyle: StrokeStyle?
}

/// One saved state, and how to make it again on a new page.
private struct Level {

    enum Operation {
        case concatenate(AffineTransform)
        case clip(Path, FillRule)
    }

    var state = DrawingState()
    var written = WrittenState()

    /// From user space to the canvas's own.
    var transform = AffineTransform.identity

    /// What was done to the transform and the clip since the level began.
    var operations: [Operation] = []

    /// Whether the operations are from the canvas's start and not from the level before.
    var startsAfresh = false

    init() { }

    init(saving level: Level) {
        state = level.state
        written = level.written
        transform = level.transform
    }
}

/// A page or a layer being drawn.
private struct Canvas {

    var content = PDFContent()

    /// From the canvas's space to the page's.
    var base = AffineTransform.identity

    /// What a layer is clipped to, in its own space.
    var bounds = Rect.zero

    /// The state in effect and, before it, the saved ones.
    var levels = [Level()]

    /// How many saves the content has left open.
    private var depth = 0

    init() { }

    /// A layer over a canvas: it starts with the colors in effect, and with
    /// the alpha, the shadow and the blend mode reset.
    init(inside level: Level, base: AffineTransform, bounds: Rect) {
        self.base = base
        self.bounds = bounds
        levels[0].state = level.state
        levels[0].state.alpha = 1
        levels[0].state.shadow = nil
        levels[0].state.blendMode = .normal
    }

    var level: Level {
        get { levels[levels.count - 1] }
        _modify { yield &levels[levels.count - 1] }
    }

    mutating func open(_ save: String) {
        content.append(save)
        depth += 1
    }

    mutating func close() {
        content.append("Q")
        depth -= 1
    }

    mutating func closeAll() {
        while depth > 0 { close() }
    }

    /// Makes the state again from the canvas's start: what each level did, from
    /// the last that began afresh.
    mutating func replay() {
        closeAll()
        let first = levels.lastIndex { $0.startsAfresh } ?? 0
        for index in first ..< levels.count {
            open("q")
            for operation in levels[index].operations {
                switch operation {
                case .concatenate(let transform): content.concatenate(transform)
                case .clip(let path, let rule): content.clip(to: path, rule: rule)
                }
            }
            levels[index].written = WrittenState()
        }
    }
}

// MARK: - PDF's names

private extension Color {

    var opaque: Color { Color(red: red, green: green, blue: blue) }

    var pdfComponents: String { PDFNumber.text([red, green, blue]) }
}

private extension BlendMode {

    var pdfName: String {
        switch self {
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .darken: return "Darken"
        case .lighten: return "Lighten"
        case .colorDodge: return "ColorDodge"
        case .colorBurn: return "ColorBurn"
        case .softLight: return "SoftLight"
        case .hardLight: return "HardLight"
        case .difference: return "Difference"
        case .exclusion: return "Exclusion"
        case .hue: return "Hue"
        case .saturation: return "Saturation"
        case .color: return "Color"
        case .luminosity: return "Luminosity"
        default: return "Normal"
        }
    }
}
