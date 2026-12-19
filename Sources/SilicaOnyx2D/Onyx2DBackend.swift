//
//  Onyx2DBackend.swift
//  SilicaOnyx2D
//
//  Created by Alsey Coleman Miller on 12/19/26.
//  Copyright © 2026 PureSwift. All rights reserved.
//

#if !SWIFT_PACKAGE || Onyx2D
#if !canImport(Darwin) && canImport(FoundationEssentials)
import FoundationEssentials
#elseif canImport(Foundation)
import Foundation
#endif
#if canImport(Silica)
import Silica
#endif

/// The default rendering backend: bitmaps drawn in pure Swift by ``Onyx2DRenderer``,
/// fonts read from TrueType and OpenType files, and PNG encoding and decoding.
public enum Onyx2DBackend: SilicaBackendProtocol {

    /// Makes this the default rendering backend.
    public static func register() {
        SilicaBackend.register(Onyx2DBackend.self, name: "Onyx2D")
    }

    static func registerIfNeeded() {
        SilicaBackend.registerIfNeeded(Onyx2DBackend.self, name: "Onyx2D")
    }

    // MARK: - SilicaBackendProtocol

    /// A font installed in a system font folder, by PostScript, full or family name.
    public static func fontFace(named name: String) -> (any FontFace)? {
        #if canImport(Foundation) || canImport(FoundationEssentials)
        let wanted = normalized(name)
        var family: (any FontFace)?
        for path in fontFiles() {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { continue }
            let bytes = [UInt8](data)
            var index = 0
            while let face = Onyx2DFontFace(bytes: bytes, index: index) {
                if normalized(face.font.postScriptName ?? "") == wanted || normalized(face.fullName) == wanted {
                    return face
                }
                if family == nil, normalized(face.familyName) == wanted { family = face }
                index += 1
                if index > 64 { break }
            }
        }
        return family
        #else
        return nil
        #endif
    }

    /// A face of a font file.
    public static func fontFace(file path: String, index: Int) -> (any FontFace)? {
        #if canImport(Foundation) || canImport(FoundationEssentials)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return Onyx2DFontFace(bytes: [UInt8](data), index: index)
        #else
        return nil
        #endif
    }

    public static func decodePNG(_ data: Data) -> Image? {
        Onyx2DPNG.decode(data)
    }

    public static func encodePNG(_ image: Image) -> Data? {
        Onyx2DPNG.encode(image)
    }

    public static func makeBitmapRenderer(size: Size, scale: Double) -> (any Renderer)? {
        Onyx2DRenderer(size: size, scale: scale)
    }

    // MARK: - Fonts

    private static func normalized(_ name: String) -> String {
        String(name.lowercased().filter { $0 != " " && $0 != "-" })
    }

    #if canImport(Foundation) || canImport(FoundationEssentials)
    private static func fontFiles() -> [String] {
        let folders = ["/System/Library/Fonts", "/System/Library/Fonts/Supplemental", "/Library/Fonts",
                       NSHomeDirectory() + "/Library/Fonts", "/usr/share/fonts", "/usr/local/share/fonts",
                       "/system/fonts", "/usr/share/fonts/truetype"]
        var files: [String] = []
        let manager = FileManager.default
        for folder in folders {
            guard let enumerator = manager.enumerator(atPath: folder) else { continue }
            for case let name as String in enumerator {
                let lower = name.lowercased()
                if lower.hasSuffix(".ttf") || lower.hasSuffix(".otf") || lower.hasSuffix(".ttc") {
                    files.append(folder + "/" + name)
                }
            }
        }
        return files
    }
    #endif
}
#endif
