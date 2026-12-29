// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation

/// Single source of truth for the version reported by the app and CLI.
public let windowryVersion = "1.0.0"
public let windowryBundleIdentifier = "io.github.nomorebits.windowry"

/// Public project links. Windowry never fetches these itself — links open in the user's browser.
public enum WindowryProject {
    public static let repositoryURL = URL(string: "https://github.com/nomorebits/windowry")!
    public static let releasesURL = URL(string: "https://github.com/nomorebits/windowry/releases")!
    public static let privacyURL = repositoryURL.appending(path: "blob/main/PRIVACY.md")
    public static let issuesURL = URL(string: "https://github.com/nomorebits/windowry/issues")!
}

/// Where the app listens and the CLI connects. Purely local (AF_UNIX).
public enum ControlSocket {
    public static var directory: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Windowry", isDirectory: true)
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Windowry", isDirectory: true)
        return base.path
    }

    public static var path: String {
        (directory as NSString).appendingPathComponent("control.sock")
    }
}

/// Newline-delimited JSON request sent from `windowry` to the running app.
public struct ControlRequest: Codable, Sendable {
    public var command: String
    public var arguments: [String]
    public var json: Bool

    public init(command: String, arguments: [String] = [], json: Bool = false) {
        self.command = command
        self.arguments = arguments
        self.json = json
    }
}

/// Response from the app. `output` is already human text or pretty-printed JSON.
public struct ControlResponse: Codable, Sendable {
    public var ok: Bool
    public var output: String?
    public var error: String?

    public init(ok: Bool, output: String? = nil, error: String? = nil) {
        self.ok = ok
        self.output = output
        self.error = error
    }
}
