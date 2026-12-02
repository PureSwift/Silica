// A C program drawing with CoreGraphics: Apple's on macOS, and on Linux
// Silica's libCoreGraphics, which draws with cairo. The same source builds
// against either, and writes the same picture.
//
//   coregraphics-demo [output.ppm]
//
// It draws into an RGBA bitmap context and writes the pixels as a binary PPM,
// which needs nothing beyond CoreGraphics to produce or to view.

#include <CoreGraphics/CoreGraphics.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

enum { width = 480, height = 320 };

// A vertical gradient filling the whole picture.
static void drawBackground(CGContextRef context, CGColorSpaceRef space) {
    const CGFloat components[] = {
        0.12, 0.16, 0.32, 1.0, // top
        0.36, 0.20, 0.42, 1.0, // bottom
    };
    const CGFloat locations[] = { 0.0, 1.0 };
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, locations, 2);
    // A bitmap context's origin is at the bottom left, with y up.
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, height), CGPointMake(0, 0), 0);
    CGGradientRelease(gradient);
}

// A rounded card, filled and outlined.
static void drawCard(CGContextRef context) {
    CGMutablePathRef card = CGPathCreateMutable();
    CGPathAddRoundedRect(card, NULL, CGRectMake(40, 40, 400, 240), 24, 24);
    CGContextAddPath(context, card);
    CGContextSetRGBFillColor(context, 0.96, 0.95, 0.92, 1.0);
    CGContextFillPath(context);
    CGContextAddPath(context, card);
    CGContextSetRGBStrokeColor(context, 0.85, 0.55, 0.20, 1.0);
    CGContextSetLineWidth(context, 4);
    CGContextStrokePath(context);
    CGPathRelease(card);
}

// Overlapping translucent circles.
static void drawCircles(CGContextRef context) {
    const CGFloat colors[3][3] = {
        { 0.90, 0.30, 0.35 },
        { 0.20, 0.65, 0.55 },
        { 0.25, 0.45, 0.90 },
    };
    for (int index = 0; index < 3; index++) {
        CGContextSetRGBFillColor(context, colors[index][0], colors[index][1], colors[index][2], 0.75);
        CGContextFillEllipseInRect(context, CGRectMake(80 + index * 50, 120, 110, 110));
    }
}

// A fan of rotated squares, drawn about one point with the transform.
static void drawFan(CGContextRef context) {
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, 340, 160);
    for (int index = 0; index < 12; index++) {
        CGFloat shade = (CGFloat)index / 12;
        CGContextSetRGBStrokeColor(context, 0.20 + shade * 0.6, 0.30, 0.60 - shade * 0.4, 1.0);
        CGContextSetLineWidth(context, 2);
        CGContextStrokeRect(context, CGRectMake(-45, -45, 90, 90));
        CGContextRotateCTM(context, 3.14159265358979323846 / 24);
    }
    CGContextRestoreGState(context);
}

// A zigzag stroked with round caps, clipped to a band of the card.
static void drawZigzag(CGContextRef context) {
    CGContextSaveGState(context);
    CGContextClipToRect(context, CGRectMake(60, 60, 360, 40));
    CGContextMoveToPoint(context, 60, 70);
    for (int index = 1; index <= 12; index++) {
        CGContextAddLineToPoint(context, 60 + index * 30, index % 2 ? 95 : 70);
    }
    CGContextSetRGBStrokeColor(context, 0.30, 0.30, 0.35, 1.0);
    CGContextSetLineWidth(context, 6);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextStrokePath(context);
    CGContextRestoreGState(context);
}

// Writes the bitmap's pixels as a binary PPM, top row first.
static int writePPM(const char *path, CGContextRef context) {
    const uint8_t *pixels = CGBitmapContextGetData(context);
    size_t bytesPerRow = CGBitmapContextGetBytesPerRow(context);
    FILE *file = fopen(path, "wb");
    if (file == NULL || pixels == NULL) {
        perror(path);
        return 1;
    }
    fprintf(file, "P6\n%d %d\n255\n", width, height);
    for (size_t y = 0; y < height; y++) {
        const uint8_t *row = pixels + y * bytesPerRow;
        for (size_t x = 0; x < width; x++) {
            // Premultiplied RGBA over an opaque background: the colors as they are.
            fwrite(row + x * 4, 1, 3, file);
        }
    }
    return fclose(file) == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "coregraphics-demo.ppm";

    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
                                                 kCGImageAlphaPremultipliedLast);
    if (context == NULL) {
        fprintf(stderr, "coregraphics-demo: could not create a bitmap context\n");
        return 1;
    }

    drawBackground(context, space);
    drawCard(context);
    drawCircles(context);
    drawFan(context);
    drawZigzag(context);
    CGContextFlush(context);

    int status = writePPM(path, context);
    if (status == 0) {
        printf("Wrote %s (%dx%d)\n", path, width, height);
    }
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return status;
}
