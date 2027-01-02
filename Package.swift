// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "Silica",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
        .macCatalyst(.v16),
        .watchOS(.v9),
        .tvOS(.v16),
        .visionOS(.v1)
    ],
    products: [
        .library(
            name: "Silica",
            targets: ["Silica"]
        ),
        .library(
            name: "SilicaOnyx2D",
            targets: ["SilicaOnyx2D"]
        ),
        .library(
            name: "SilicaCairo",
            targets: ["SilicaCairo"]
        ),
        .library(
            name: "SilicaPDF",
            targets: ["SilicaPDF"]
        ),
        .library(
            name: "SilicaQuartz",
            targets: ["SilicaQuartz"]
        ),
        .library(
            name: "Silica3DS",
            targets: ["Silica3DS"]
        ),
        .library(
            name: "SilicaWeb",
            targets: ["SilicaWeb"]
        ),
        // For trying the C API locally: the installed library is CMake's
        // libCoreGraphics, built from the same targets.
        .library(
            name: "SilicaCoreGraphicsABI",
            type: .dynamic,
            targets: ["SilicaCoreGraphicsABI"]
        ),
        // The drawings every backend's tests render, for backends in other
        // packages (AndroidSilica, in PureSwift/Android).
        .library(
            name: "SilicaTestSupport",
            targets: ["SilicaTestSupport"]
        )
    ],
    traits: [
        // Builds SilicaOnyx2D's renderer, which draws in pure Swift, with SwiftTextFont for fonts.
        // The default backend.
        .trait(name: "Onyx2D"),
        // Builds SilicaCairo's renderer, with the Cairo and FontConfig packages.
        .trait(name: "Cairo"),
        // Draws the CoreGraphics C API (SilicaCoreGraphicsABI) with Cairo on Linux, instead of Onyx2D.
        // Apart from `Cairo`, which another package of a program may enable for SilicaCairo alone.
        .trait(name: "CoreGraphicsCairo", enabledTraits: ["Cairo"]),
        // Builds SilicaWeb's renderer, with JavaScriptKit.
        .trait(name: "Web"),
        .trait(name: "Quartz"),
        .trait(name: "Nintendo3DS"),
        .default(enabledTraits: ["Onyx2D"])
    ],
    dependencies: [
        // Fonts for the Onyx2D backend: TrueType and OpenType files read in pure Swift.
        .package(
            url: "https://github.com/PureSwift/swift-text.git",
            from: "0.1.2",
            traits: []
        ),
        .package(
            url: "https://github.com/PureSwift/Cairo.git",
            from: "1.4.0"
        ),
        .package(
            url: "https://github.com/PureSwift/FontConfig.git",
            from: "2.0.0"
        ),
        .package(
            url: "https://github.com/swiftwasm/JavaScriptKit.git",
            from: "0.56.1"
        )
    ],
    targets: [
        .target(
            name: "Silica",
            exclude: ["CMakeLists.txt"]
        ),
        .target(
            name: "SilicaOnyx2D",
            dependencies: [
                "Silica",
                .product(
                    name: "SwiftTextFont",
                    package: "swift-text",
                    condition: .when(traits: ["Onyx2D"])
                )
            ]
        ),
        .target(
            name: "SilicaCairo",
            dependencies: [
                "Silica",
                .product(
                    name: "Cairo",
                    package: "Cairo",
                    condition: .when(platforms: [.macOS, .linux], traits: ["Cairo"])
                ),
                .product(
                    name: "FontConfig",
                    package: "FontConfig",
                    condition: .when(platforms: [.macOS, .linux], traits: ["Cairo"])
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        // Writes PDF documents in pure Swift, with nothing but Silica.
        .target(
            name: "SilicaPDF",
            dependencies: ["Silica"]
        ),
        .target(
            name: "SilicaQuartz",
            dependencies: ["Silica"],
            exclude: ["CMakeLists.txt"]
        ),
        .target(
            name: "Silica3DS",
            dependencies: ["Silica"]
        ),
        .target(
            name: "SilicaWeb",
            dependencies: [
                "Silica",
                .product(
                    name: "JavaScriptKit",
                    package: "JavaScriptKit",
                    condition: .when(platforms: [.wasi], traits: ["Web"])
                )
            ]
        ),
        // CoreGraphics' C API, drawn by Silica: the headers, constants and stubs
        // in C, the functions in Swift. CMake builds it as libCoreGraphics.
        .target(
            name: "CSilicaCoreGraphics",
            exclude: ["CMakeLists.txt", "CoreGraphics.modulemap"]
        ),
        .target(
            name: "SilicaCoreGraphicsABI",
            dependencies: [
                "Silica",
                "CSilicaCoreGraphics",
                // contexts draw with Cairo where it's asked for, and with Onyx2D elsewhere
                .target(name: "SilicaOnyx2D", condition: .when(traits: ["Onyx2D"])),
                .target(name: "SilicaCairo", condition: .when(platforms: [.linux], traits: ["CoreGraphicsCairo"])),
                .product(
                    name: "Cairo",
                    package: "Cairo",
                    condition: .when(platforms: [.linux], traits: ["CoreGraphicsCairo"])
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        .target(
            name: "SilicaTestSupport",
            dependencies: ["Silica"],
            path: "Tests/SilicaTestSupport"
        ),
        .testTarget(
            name: "SilicaTests",
            dependencies: ["Silica"]
        ),
        .testTarget(
            name: "SilicaOnyx2DTests",
            dependencies: [
                .target(name: "SilicaOnyx2D", condition: .when(traits: ["Onyx2D"])),
                "SilicaTestSupport"
            ]
        ),
        .testTarget(
            name: "SilicaPDFTests",
            dependencies: [
                "SilicaPDF",
                .target(name: "SilicaOnyx2D", condition: .when(traits: ["Onyx2D"])),
                "SilicaTestSupport"
            ]
        ),
        .testTarget(
            name: "SilicaCairoTests",
            dependencies: [
                .target(name: "SilicaCairo", condition: .when(traits: ["Cairo"])),
                "SilicaTestSupport"
            ],
            exclude: ["Fonts"]
        ),
        .testTarget(
            name: "SilicaQuartzTests",
            dependencies: [
                .target(name: "SilicaQuartz", condition: .when(traits: ["Quartz"])),
                .target(name: "SilicaCairo", condition: .when(traits: ["Cairo"])),
                "SilicaTestSupport"
            ]
        ),
        .testTarget(
            name: "Silica3DSTests",
            dependencies: [
                .target(name: "Silica3DS", condition: .when(traits: ["Nintendo3DS"])),
                "SilicaTestSupport"
            ]
        ),
        .testTarget(
            name: "SilicaCoreGraphicsABITests",
            dependencies: [
                "SilicaCoreGraphicsABI",
                "CSilicaCoreGraphics"
            ]
        )
    ]
)
