//
//  PDFContent.swift
//  SilicaPDF
//
//  Created by Alsey Coleman Miller on 1/2/27.
//  Copyright © 2027 PureSwift. All rights reserved.
//

#if canImport(Silica)
import Silica
#endif

/// A stream of drawing operators, with the names of the objects they use: a
/// page's, or a form's (a transparency layer or a mask).
struct PDFContent {

    private(set) var bytes: [UInt8] = []

    /// The objects used, by the resource category they are named in.
    private var used: [String: Set<PDFDocument.Reference>] = [:]

    mutating func append(_ operators: String) {
        bytes += Array(operators.utf8)
        bytes.append(0x0A)
    }

    /// The name of an object in a resource category. Names are the objects'
    /// numbers, so a name means the same in every stream.
    mutating func name(_ category: String, _ object: PDFDocument.Reference) -> String {
        used[category, default: []].insert(object)
        return "/R\(object)"
    }

    /// The resource dictionary of what was named.
    var resources: String {
        let categories = used.keys.sorted().map { category in
            let names = used[category, default: []].sorted().map { "/R\($0) \($0) 0 R" }.joined(separator: " ")
            return "/\(category) << \(names) >>"
        }
        return "<< " + categories.joined(separator: " ") + " >>"
    }

    /// Applies a transform before the current one.
    mutating func concatenate(_ t: AffineTransform) {
        append(PDFNumber.text([t.a, t.b, t.c, t.d, t.tx, t.ty]) + " cm")
    }

    /// The path, without what paints it. False for one that draws nothing.
    @discardableResult
    mutating func construct(_ path: Path) -> Bool {
        var current = Point.zero, start = Point.zero
        var isOpen = false
        var text = ""
        func pair(_ p: Point) -> String { PDFNumber.text([p.x, p.y]) }
        // A line or a curve with nothing before it starts where it would have come from.
        func open(at point: Point) {
            guard !isOpen else { return }
            text += pair(point) + " m\n"
            current = point
            start = point
            isOpen = true
        }
        for element in path.elements {
            switch element {
            case .move(let point):
                text += pair(point) + " m\n"
                current = point
                start = point
                isOpen = true
            case .line(let point):
                open(at: point)
                text += pair(point) + " l\n"
                current = point
            case .quadCurve(let point, let control):
                open(at: control)
                // The cubic curve that is the same as the quadratic one.
                let first = Point(x: current.x + (control.x - current.x) * 2 / 3, y: current.y + (control.y - current.y) * 2 / 3)
                let second = Point(x: point.x + (control.x - point.x) * 2 / 3, y: point.y + (control.y - point.y) * 2 / 3)
                text += [first, second, point].map(pair).joined(separator: " ") + " c\n"
                current = point
            case .curve(let point, let control1, let control2):
                open(at: control1)
                text += [control1, control2, point].map(pair).joined(separator: " ") + " c\n"
                current = point
            case .closeSubpath:
                guard isOpen else { continue }
                text += "h\n"
                current = start
            }
        }
        guard !text.isEmpty else { return false }
        bytes += Array(text.utf8)
        return true
    }

    /// Intersects the clip with a path; an empty one leaves nothing to draw in.
    mutating func clip(to path: Path, rule: FillRule) {
        if !construct(path) { append("0 0 m") }
        append(rule == .evenOdd ? "W* n" : "W n")
    }
}
