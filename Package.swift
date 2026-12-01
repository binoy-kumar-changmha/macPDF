// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacPDF",
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "MacPDF", targets: ["MacPDF"])
    ],
    targets: [
        .executableTarget(
            name: "MacPDF",
            path: "Sources/MacPDF",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Vision")
            ]
        )
    ]
)
