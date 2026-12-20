//
//  Onyx2DGeometry.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/19/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if !SWIFT_PACKAGE || Onyx2D
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#elseif canImport(WASILibc)
import WASILibc
#endif
#if canImport(Silica)
import Silica
#endif

/// Path flattening, stroking and dashing: paths become polygons the rasterizer fills.
enum Onyx2DGeometry {

    // MARK: Flattening

    static let defaultTolerance: Double = 0.2

    /// Flattens path elements into polylines (one per subpath).
    static func flatten(_ elements: [Path.Element], tolerance: Double = defaultTolerance) -> [(points: [Point], closed: Bool)] {

        var subpaths = [(points: [Point], closed: Bool)]()
        var current = [Point]()
        var start = Point()

        func endSubpath(closed: Bool) {
            if current.count > 1 {
                subpaths.append((current, closed))
            }
            current.removeAll(keepingCapacity: true)
        }

        for element in elements {

            switch element {

            case let .move(point):
                endSubpath(closed: false)
                start = point
                current = [point]

            case let .line(point):
                if current.isEmpty { current = [start] }
                current.append(point)

            case let .quadCurve(end, control):
                if current.isEmpty { current = [start] }
                let origin = current[current.count - 1]
                // promote to cubic
                let control1 = Point(x: (origin.x / 3.0) + (2.0 * control.x / 3.0),
                                       y: (origin.y / 3.0) + (2.0 * control.y / 3.0))
                let control2 = Point(x: (2.0 * control.x / 3.0) + (end.x / 3.0),
                                       y: (2.0 * control.y / 3.0) + (end.y / 3.0))
                flattenCubic(origin, control1, control2, end, tolerance, 0, into: &current)

            case let .curve(end, control1, control2):
                if current.isEmpty { current = [start] }
                let origin = current[current.count - 1]
                flattenCubic(origin, control1, control2, end, tolerance, 0, into: &current)

            case .closeSubpath:
                if current.count > 1 {
                    current.append(start)
                    endSubpath(closed: true)
                } else {
                    current.removeAll(keepingCapacity: true)
                }
                current = [start]
            }
        }

        endSubpath(closed: false)

        return subpaths
    }

    private static func flattenCubic(_ p0: Point, _ c1: Point, _ c2: Point, _ p1: Point,
                                     _ tolerance: Double, _ depth: Int, into points: inout [Point]) {

        if depth > 16 || cubicFlatness(p0, c1, c2, p1) <= tolerance {
            points.append(p1)
            return
        }

        // subdivide at t = 0.5 (de Casteljau)
        func mid(_ a: Point, _ b: Point) -> Point {
            Point(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }

        let ab = mid(p0, c1), bc = mid(c1, c2), cd = mid(c2, p1)
        let abc = mid(ab, bc), bcd = mid(bc, cd)
        let split = mid(abc, bcd)

        flattenCubic(p0, ab, abc, split, tolerance, depth + 1, into: &points)
        flattenCubic(split, bcd, cd, p1, tolerance, depth + 1, into: &points)
    }

    /// Maximum distance of the control points from the chord.
    private static func cubicFlatness(_ p0: Point, _ c1: Point, _ c2: Point, _ p1: Point) -> Double {

        func distance(_ point: Point) -> Double {
            let dx = p1.x - p0.x
            let dy = p1.y - p0.y
            let lengthSquared = dx * dx + dy * dy
            guard lengthSquared > 0 else {
                let px = point.x - p0.x, py = point.y - p0.y
                return (px * px + py * py).squareRoot()
            }
            // distance from the infinite line through p0-p1
            return abs(dy * (point.x - p0.x) - dx * (point.y - p0.y)) / lengthSquared.squareRoot()
        }

        return max(distance(c1), distance(c2))
    }

    // MARK: Stroking

    /// Converts subpaths (already flattened) into stroke outline polygons.
    ///
    /// Every polygon is normalized to a consistent orientation so that filling
    /// their union with the nonzero winding rule yields the stroked region.
    static func strokePolygons(_ subpaths: [(points: [Point], closed: Bool)],
                               width: Double,
                               cap: LineCap,
                               join: LineJoin,
                               miterLimit: Double,
                               dash: (phase: Double, lengths: [Double])) -> [[Point]] {

        let halfWidth = max(width, 0) / 2

        guard halfWidth > 0 else { return [] }

        var polygons = [[Point]]()

        for subpath in subpaths {

            let polylines: [[Point]]

            if dash.lengths.isEmpty || dash.lengths.allSatisfy({ $0 <= 0 }) {
                polylines = [subpath.points]
            } else {
                polylines = dashed(subpath.points, phase: dash.phase, lengths: dash.lengths)
            }

            let isClosed = subpath.closed && polylines.count == 1

            for polyline in polylines {

                guard polyline.count > 1 else { continue }

                // segment quads
                for index in 0 ..< polyline.count - 1 {

                    let p0 = polyline[index]
                    let p1 = polyline[index + 1]

                    guard let normal = normal(from: p0, to: p1, length: halfWidth) else { continue }

                    polygons.append(normalized([
                        Point(x: p0.x + normal.dx, y: p0.y + normal.dy),
                        Point(x: p1.x + normal.dx, y: p1.y + normal.dy),
                        Point(x: p1.x - normal.dx, y: p1.y - normal.dy),
                        Point(x: p0.x - normal.dx, y: p0.y - normal.dy)
                    ]))
                }

                // joins at interior vertices (and the seam vertex of closed subpaths)
                var jointIndices = Array(1 ..< polyline.count - 1)
                if isClosed { jointIndices.append(0) }

                for index in jointIndices {

                    let vertex = polyline[index]
                    let before = index == 0 ? polyline[polyline.count - 2] : polyline[index - 1]
                    let after = index == 0 ? polyline[1] : polyline[index + 1]

                    polygons.append(contentsOf: joinPolygons(at: vertex, from: before, to: after,
                                                             halfWidth: halfWidth, join: join, miterLimit: miterLimit))
                }

                // caps at open ends
                if isClosed == false {

                    let start = polyline[0]
                    let end = polyline[polyline.count - 1]

                    if let capPolygon = capPolygon(at: start, towards: polyline[1], halfWidth: halfWidth, cap: cap) {
                        polygons.append(capPolygon)
                    }

                    if let capPolygon = capPolygon(at: end, towards: polyline[polyline.count - 2], halfWidth: halfWidth, cap: cap) {
                        polygons.append(capPolygon)
                    }
                }
            }
        }

        return polygons
    }

    private static func normal(from p0: Point, to p1: Point, length: Double) -> (dx: Double, dy: Double)? {

        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        let magnitude = (dx * dx + dy * dy).squareRoot()

        guard magnitude > 0 else { return nil }

        return (dx: -dy / magnitude * length, dy: dx / magnitude * length)
    }

    private static func joinPolygons(at vertex: Point, from before: Point, to after: Point,
                                     halfWidth: Double, join: LineJoin, miterLimit: Double) -> [[Point]] {

        switch join {

        case .round:
            return [circle(at: vertex, radius: halfWidth)]

        case .bevel:
            return bevelPolygons(at: vertex, from: before, to: after, halfWidth: halfWidth)

        case .miter:

            guard let normal1 = normal(from: before, to: vertex, length: halfWidth),
                let normal2 = normal(from: vertex, to: after, length: halfWidth)
                else { return [] }

            // outer side of the turn: the side where the two offset lines diverge
            let direction1 = Point(x: vertex.x - before.x, y: vertex.y - before.y)
            let direction2 = Point(x: after.x - vertex.x, y: after.y - vertex.y)
            let cross = direction1.x * direction2.y - direction1.y * direction2.x

            guard cross != 0 else { return [] }  // collinear: no join needed

            // normals point to the left of travel; the outer side is the
            // right side when turning left, and vice versa
            let side: Double = cross > 0 ? -1 : 1

            let outer1 = Point(x: vertex.x + normal1.dx * side, y: vertex.y + normal1.dy * side)
            let outer2 = Point(x: vertex.x + normal2.dx * side, y: vertex.y + normal2.dy * side)

            // miter length check: 1 / sin(θ/2) vs miter limit
            let bisectorX = normal1.dx * side + normal2.dx * side
            let bisectorY = normal1.dy * side + normal2.dy * side
            let bisectorLength = (bisectorX * bisectorX + bisectorY * bisectorY).squareRoot()

            guard bisectorLength > 0 else { return [] }

            // half-angle between the offset directions
            let cosineHalf = bisectorLength / (2 * halfWidth)

            guard cosineHalf > 0 else { return [] }

            let miterLength = halfWidth / cosineHalf

            guard miterLength <= miterLimit * halfWidth else {
                return bevelPolygons(at: vertex, from: before, to: after, halfWidth: halfWidth)
            }

            let miterPoint = Point(x: vertex.x + bisectorX / bisectorLength * miterLength,
                                     y: vertex.y + bisectorY / bisectorLength * miterLength)

            return [normalized([vertex, outer1, miterPoint, outer2])]
        }
    }

    private static func bevelPolygons(at vertex: Point, from before: Point, to after: Point, halfWidth: Double) -> [[Point]] {

        guard let normal1 = normal(from: before, to: vertex, length: halfWidth),
            let normal2 = normal(from: vertex, to: after, length: halfWidth)
            else { return [] }

        // triangles on both sides; the inner one is covered by the segment
        // quads already, and normalized orientation keeps the union correct
        return [
            normalized([
                vertex,
                Point(x: vertex.x + normal1.dx, y: vertex.y + normal1.dy),
                Point(x: vertex.x + normal2.dx, y: vertex.y + normal2.dy)
            ]),
            normalized([
                vertex,
                Point(x: vertex.x - normal1.dx, y: vertex.y - normal1.dy),
                Point(x: vertex.x - normal2.dx, y: vertex.y - normal2.dy)
            ])
        ]
    }

    private static func capPolygon(at end: Point, towards neighbor: Point, halfWidth: Double, cap: LineCap) -> [Point]? {

        switch cap {

        case .butt:
            return nil

        case .round:
            return circle(at: end, radius: halfWidth)

        case .square:

            guard let normal = normal(from: neighbor, to: end, length: halfWidth) else { return nil }

            // outward direction of the cap
            let dx = end.x - neighbor.x
            let dy = end.y - neighbor.y
            let magnitude = (dx * dx + dy * dy).squareRoot()

            guard magnitude > 0 else { return nil }

            let outX = dx / magnitude * halfWidth
            let outY = dy / magnitude * halfWidth

            return normalized([
                Point(x: end.x + normal.dx, y: end.y + normal.dy),
                Point(x: end.x + normal.dx + outX, y: end.y + normal.dy + outY),
                Point(x: end.x - normal.dx + outX, y: end.y - normal.dy + outY),
                Point(x: end.x - normal.dx, y: end.y - normal.dy)
            ])
        }
    }

    private static func circle(at center: Point, radius: Double, segments: Int = 32) -> [Point] {

        var points = [Point]()
        points.reserveCapacity(segments)

        for index in 0 ..< segments {
            let angle = 2 * Double.pi * Double(index) / Double(segments)
            points.append(Point(x: center.x + radius * Double(cos(Double(angle))),
                                  y: center.y + radius * Double(sin(Double(angle)))))
        }

        return points
    }

    /// Normalizes polygon orientation (positive signed area) so overlapping
    /// stroke pieces never cancel under the nonzero winding rule.
    private static func normalized(_ polygon: [Point]) -> [Point] {

        var area: Double = 0
        var previous = polygon[polygon.count - 1]

        for point in polygon {
            area += (previous.x * point.y) - (point.x * previous.y)
            previous = point
        }

        return area >= 0 ? polygon : polygon.reversed()
    }

    // MARK: Dashing

    /// Splits a polyline into "on" polylines according to a dash pattern.
    private static func dashed(_ points: [Point], phase: Double, lengths: [Double]) -> [[Point]] {

        let pattern = lengths.map { max(0, $0) }
        let patternLength = pattern.reduce(0, +)

        guard patternLength > 0, points.count > 1 else { return [points] }

        var result = [[Point]]()
        var current = [Point]()

        // position within the pattern
        var patternIndex = 0
        var remaining = pattern[0]
        var isOn = true

        var offset = phase.truncatingRemainder(dividingBy: patternLength)
        if offset < 0 { offset += patternLength }

        while offset > 0 {
            let consumed = min(offset, remaining)
            offset -= consumed
            remaining -= consumed
            if remaining <= 0 {
                patternIndex = (patternIndex + 1) % pattern.count
                remaining = pattern[patternIndex]
                isOn.toggle()
            }
        }

        if isOn { current.append(points[0]) }

        for index in 0 ..< points.count - 1 {

            var p0 = points[index]
            let p1 = points[index + 1]

            var segmentLength = ((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y)).squareRoot()

            while segmentLength > 0 {

                if remaining >= segmentLength {
                    remaining -= segmentLength
                    segmentLength = 0
                    if isOn { current.append(p1) }
                } else {
                    let t = remaining / segmentLength
                    let split = Point(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t)
                    if isOn { current.append(split) }
                    segmentLength -= remaining
                    p0 = split
                    remaining = 0
                }

                if remaining <= 0 {
                    if isOn, current.count > 1 { result.append(current) }
                    current.removeAll(keepingCapacity: true)
                    patternIndex = (patternIndex + 1) % pattern.count
                    remaining = pattern[patternIndex]
                    isOn.toggle()
                    if isOn, segmentLength > 0 { current.append(p0) }
                }
            }
        }

        if isOn, current.count > 1 { result.append(current) }

        return result
    }
}
#endif
