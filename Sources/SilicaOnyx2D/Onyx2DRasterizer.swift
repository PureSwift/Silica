//
//  Onyx2DRasterizer.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/19/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if !SWIFT_PACKAGE || Onyx2D
#if canImport(Silica)
import Silica
#endif

/// Coverage of a region of a surface: one byte per pixel, 255 for fully covered.
struct CoverageMask {

    /// The region's top left pixel and size.
    var originX: Int
    var originY: Int
    var width: Int
    var height: Int
    var values: [UInt8]

    static let empty = CoverageMask(originX: 0, originY: 0, width: 0, height: 0, values: [])

    var isEmpty: Bool { width == 0 || height == 0 }

    @inline(__always)
    func value(x: Int, y: Int) -> UInt8 {
        let column = x - originX, row = y - originY
        guard column >= 0, column < width, row >= 0, row < height else { return 0 }
        return values[row * width + column]
    }
}

/// An antialiasing scanline rasterizer.
///
/// Each pixel row is sampled at several heights; at each, the spans the fill
/// rule leaves inside are added to the row's coverage by their exact horizontal
/// extent, so vertical edges are exact and slanted ones smooth.
enum Onyx2DRasterizer {

    /// Samples per pixel row, when antialiasing.
    static let samplesPerRow = 16

    private struct Edge {
        var top: Double
        var bottom: Double
        var x: Double
        var slope: Double
        var winding: Int8
    }

    private static func edges(of polygons: [[Point]]) -> [Edge] {
        var edges: [Edge] = []
        for polygon in polygons where polygon.count > 1 {
            var previous = polygon[polygon.count - 1]
            for point in polygon {
                defer { previous = point }
                guard previous.y != point.y, previous.x.isFinite, previous.y.isFinite,
                      point.x.isFinite, point.y.isFinite else { continue }
                if previous.y < point.y {
                    edges.append(Edge(top: previous.y, bottom: point.y, x: previous.x,
                                      slope: (point.x - previous.x) / (point.y - previous.y), winding: 1))
                } else {
                    edges.append(Edge(top: point.y, bottom: previous.y, x: point.x,
                                      slope: (previous.x - point.x) / (previous.y - point.y), winding: -1))
                }
            }
        }
        return edges
    }

    /// The coverage of polygons within a surface of `width` by `height` pixels.
    static func rasterize(_ polygons: [[Point]], evenOdd: Bool, antialias: Bool, width: Int, height: Int) -> CoverageMask {
        guard width > 0, height > 0 else { return .empty }
        var all = edges(of: polygons)
        guard !all.isEmpty else { return .empty }
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for polygon in polygons {
            for p in polygon where p.x.isFinite && p.y.isFinite {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
        }
        let x0 = max(0, Int(minX.rounded(.down))), x1 = min(width, Int(maxX.rounded(.up)) + 1)
        let y0 = max(0, Int(minY.rounded(.down))), y1 = min(height, Int(maxY.rounded(.up)) + 1)
        guard x0 < x1, y0 < y1 else { return .empty }
        all.sort { $0.top < $1.top }

        let maskWidth = x1 - x0, maskHeight = y1 - y0
        var values = [UInt8](repeating: 0, count: maskWidth * maskHeight)
        let samples = antialias ? samplesPerRow : 1
        var next = 0
        var active: [Int] = []
        var crossings: [(x: Double, winding: Int8)] = []
        var cover = [Float](repeating: 0, count: maskWidth + 2)
        var delta = [Float](repeating: 0, count: maskWidth + 2)

        for row in y0 ..< y1 {
            var touched = false
            for sample in 0 ..< samples {
                let y = Double(row) + (Double(sample) + 0.5) / Double(samples)
                while next < all.count, all[next].top <= y {
                    active.append(next)
                    next += 1
                }
                active.removeAll { all[$0].bottom <= y }
                guard active.count > 1 else { continue }
                crossings.removeAll(keepingCapacity: true)
                for index in active {
                    let edge = all[index]
                    crossings.append((edge.x + (y - edge.top) * edge.slope, edge.winding))
                }
                crossings.sort { $0.x < $1.x }
                var winding = 0
                var start = 0.0
                var index = 0
                while index < crossings.count {
                    let crossing = crossings[index]
                    let before = winding
                    if evenOdd {
                        winding = winding == 0 ? 1 : 0
                    } else {
                        winding += Int(crossing.winding)
                    }
                    if before == 0 && winding != 0 {
                        start = crossing.x
                    } else if before != 0 && winding == 0 {
                        addSpan(start - Double(x0), crossing.x - Double(x0), width: maskWidth, cover: &cover, delta: &delta,
                                snap: !antialias)
                        touched = true
                    }
                    index += 1
                }
            }
            guard touched else { continue }
            var running: Float = 0
            let scale = 255 / Float(samples)
            for column in 0 ..< maskWidth {
                running += delta[column]
                let coverage = (cover[column] + running) * scale
                values[(row - y0) * maskWidth + column] = UInt8(min(max(coverage, 0), 255) + 0.5)
                cover[column] = 0
                delta[column] = 0
            }
            cover[maskWidth] = 0
            delta[maskWidth] = 0
            cover[maskWidth + 1] = 0
            delta[maskWidth + 1] = 0
        }
        return CoverageMask(originX: x0, originY: y0, width: maskWidth, height: maskHeight, values: values)
    }

    /// Adds a span's coverage to a row: exact at its two end pixels, a run between.
    @inline(__always)
    private static func addSpan(_ a: Double, _ b: Double, width: Int, cover: inout [Float], delta: inout [Float], snap: Bool) {
        var start = a, end = b
        if snap {
            // Without antialiasing, a pixel is in when its center is.
            start = (a - 0.5).rounded(.up)
            end = (b - 0.5).rounded(.up)
        }
        start = min(max(start, 0), Double(width))
        end = min(max(end, 0), Double(width))
        guard end > start else { return }
        let first = Int(start), last = Int(end)
        if first == last {
            cover[first] += Float(end - start)
            return
        }
        cover[first] += Float(Double(first + 1) - start)
        if last < width { cover[last] += Float(end - Double(last)) }
        if first + 1 < last {
            delta[first + 1] += 1
            delta[last] -= 1
        }
    }
}
#endif
