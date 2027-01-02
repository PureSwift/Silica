//
//  PDFGradientFunction.swift
//  SilicaPDF
//
//  Created by Alsey Coleman Miller on 1/2/27.
//  Copyright © 2027 PureSwift. All rights reserved.
//

#if canImport(Silica)
import Silica
#endif

/// A gradient's stops as a PDF function from 0...1 to color components: one
/// that interpolates between two colors, or several stitched together.
enum PDFGradientFunction {

    /// The function of a gradient with at least one stop.
    static func text(_ gradient: Gradient, _ components: (Color) -> String) -> String {
        // The first and last colors carry on to the ends.
        var stops = gradient.stops.map { (location: min(max($0.location, 0), 1), color: $0.color) }
        if let first = stops.first, first.location > 0 { stops.insert((0, first.color), at: 0) }
        if let last = stops.last, last.location < 1 { stops.append((1, last.color)) }
        // Two stops at one place are a sharp edge: nothing lies between them.
        let pieces = zip(stops, stops.dropFirst()).filter { PDFNumber.text($0.location) != PDFNumber.text($1.location) }
        func piece(_ start: Color, _ end: Color) -> String {
            "<< /FunctionType 2 /Domain [0 1] /C0 [\(components(start))] /C1 [\(components(end))] /N 1 >>"
        }
        guard pieces.count > 1 else {
            let only = pieces.first ?? (stops[0], stops[stops.count - 1])
            return piece(only.0.color, only.1.color)
        }
        return """
            << /FunctionType 3 /Domain [0 1] /Functions [\(pieces.map { piece($0.color, $1.color) }.joined(separator: " "))] \
            /Bounds [\(PDFNumber.text(pieces.dropFirst().map { $0.0.location }))] \
            /Encode [\(pieces.map { _ in "0 1" }.joined(separator: " "))] >>
            """
    }
}
