// swift-tools-version: 6.2
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import PackageDescription

let package = Package(
    name: "Windowry",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Windowry", targets: ["WindowryApp"]),
        .executable(name: "windowry-cli", targets: ["WindowryCLI"]),
        .library(name: "WindowryKit", targets: ["WindowryKit"]),
        .library(name: "WindowryMac", targets: ["WindowryMac"]),
    ],
    targets: [
        .target(
            name: "WindowryKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "WindowryMac",
            dependencies: ["WindowryKit"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
            ]
        ),
        .executableTarget(
            name: "WindowryApp",
            dependencies: ["WindowryKit", "WindowryMac"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .executableTarget(
            name: "WindowryCLI",
            dependencies: ["WindowryKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "WindowryKitTests",
            dependencies: ["WindowryKit", "WindowryMac"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
