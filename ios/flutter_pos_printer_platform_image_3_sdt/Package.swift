// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "flutter_pos_printer_platform_image_3_sdt",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "flutter-pos-printer-platform-image-3-sdt", targets: ["flutter_pos_printer_platform_image_3_sdt"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "flutter_pos_printer_platform_image_3_sdt",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ],
            linkerSettings: [
                .linkedFramework("CoreBluetooth")
            ]
        )
    ]
)
