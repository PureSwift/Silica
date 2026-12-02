//
//  AffineTransformAPI.swift
//  SilicaCoreGraphicsABI
//
//  Created by Alsey Coleman Miller on 11/25/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

// Apple's CoreGraphics is loaded with Foundation on Darwin, and clashes with
// these headers: libCoreGraphics is for other platforms.
#if !canImport(Darwin)

import CSilicaCoreGraphics
import Silica

#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#elseif canImport(WASILibc)
import WASILibc
#endif

// The functions of CGAffineTransform.h, in its order.

@c @implementation public func CGAffineTransformMake(_ a: NativeCGFloat, _ b: NativeCGFloat, _ c: NativeCGFloat, _ d: NativeCGFloat,
                                                     _ tx: NativeCGFloat, _ ty: NativeCGFloat) -> CGAffineTransform {
    CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
}

@c @implementation public func CGAffineTransformMakeTranslation(_ tx: NativeCGFloat, _ ty: NativeCGFloat) -> CGAffineTransform {
    CGAffineTransform(Silica.AffineTransform(translationX: Double(tx), y: Double(ty)))
}

@c @implementation public func CGAffineTransformMakeScale(_ sx: NativeCGFloat, _ sy: NativeCGFloat) -> CGAffineTransform {
    CGAffineTransform(Silica.AffineTransform(scaleX: Double(sx), y: Double(sy)))
}

@c @implementation public func CGAffineTransformMakeRotation(_ angle: NativeCGFloat) -> CGAffineTransform {
    CGAffineTransform(Silica.AffineTransform(rotationAngle: Double(angle)))
}

@c @implementation public func CGAffineTransformIsIdentity(_ t: CGAffineTransform) -> Bool {
    t.silica.isIdentity
}

@c @implementation public func CGAffineTransformEqualToTransform(_ t1: CGAffineTransform, _ t2: CGAffineTransform) -> Bool {
    t1.silica == t2.silica
}

@c @implementation public func CGAffineTransformTranslate(_ t: CGAffineTransform, _ tx: NativeCGFloat, _ ty: NativeCGFloat) -> CGAffineTransform {
    CGAffineTransform(t.silica.translatedBy(x: Double(tx), y: Double(ty)))
}

@c @implementation public func CGAffineTransformScale(_ t: CGAffineTransform, _ sx: NativeCGFloat, _ sy: NativeCGFloat) -> CGAffineTransform {
    CGAffineTransform(t.silica.scaledBy(x: Double(sx), y: Double(sy)))
}

@c @implementation public func CGAffineTransformRotate(_ t: CGAffineTransform, _ angle: NativeCGFloat) -> CGAffineTransform {
    CGAffineTransform(t.silica.rotated(by: Double(angle)))
}

@c @implementation public func CGAffineTransformInvert(_ t: CGAffineTransform) -> CGAffineTransform {
    CGAffineTransform(t.silica.inverted())
}

@c @implementation public func CGAffineTransformConcat(_ t1: CGAffineTransform, _ t2: CGAffineTransform) -> CGAffineTransform {
    CGAffineTransform(t1.silica.concatenating(t2.silica))
}

/// The transform as a scale, then a horizontal shear, a rotation and a
/// translation: a = sx·cos θ, b = sx·sin θ, c = sy·(k·cos θ − sin θ),
/// d = sy·(k·sin θ + cos θ). A transform that mirrors has a negative sx, as
/// Apple's decomposes it.
@c @implementation public func CGAffineTransformDecompose(_ transform: CGAffineTransform) -> CGAffineTransformComponents {
    let mirrors = transform.a * transform.d - transform.b * transform.c < 0
    let length = (transform.a * transform.a + transform.b * transform.b).squareRoot()
    let scaleX = mirrors ? -length : length
    let rotation = length > 0 ? (mirrors ? atan2(-transform.b, -transform.a) : atan2(transform.b, transform.a)) : 0
    let cosine = cos(rotation), sine = sin(rotation)
    // the second row turned back by the rotation: sy·k, sy
    let shearScaled = transform.c * cosine + transform.d * sine
    let scaleY = -transform.c * sine + transform.d * cosine
    return CGAffineTransformComponents(scale: CGSize(width: scaleX, height: scaleY),
                                       horizontalShear: scaleY != 0 ? shearScaled / scaleY : 0,
                                       rotation: rotation,
                                       translation: CGVector(dx: transform.tx, dy: transform.ty))
}

@c @implementation public func CGAffineTransformMakeWithComponents(_ components: CGAffineTransformComponents) -> CGAffineTransform {
    let scaleX = components.scale.width, scaleY = components.scale.height
    let shear = components.horizontalShear
    let cosine = cos(components.rotation), sine = sin(components.rotation)
    return CGAffineTransform(a: scaleX * cosine, b: scaleX * sine,
                             c: scaleY * (shear * cosine - sine), d: scaleY * (shear * sine + cosine),
                             tx: components.translation.dx, ty: components.translation.dy)
}

@c @implementation public func CGPointApplyAffineTransform(_ point: CGPoint, _ t: CGAffineTransform) -> CGPoint {
    CGPoint(point.silica.applying(t.silica))
}

@c @implementation public func CGSizeApplyAffineTransform(_ size: CGSize, _ t: CGAffineTransform) -> CGSize {
    CGSize(size.silica.applying(t.silica))
}

@c @implementation public func CGRectApplyAffineTransform(_ rect: CGRect, _ t: CGAffineTransform) -> CGRect {
    if CGRectIsNull(rect) || CGRectIsInfinite(rect) { return rect }
    return CGRect(rect.silica.applying(t.silica))
}

#endif
