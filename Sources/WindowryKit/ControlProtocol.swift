// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Darwin
import Foundation

/// Single source of truth for the version reported by the app and CLI.
public let windowryVersion = "1.1.0"
public let windowryBundleIdentifier = "io.github.nomorebits.windowry"

/// Public project links. Windowry never fetches these itself — links open in the user's browser.
public enum WindowryProject {
    public static let websiteURL = URL(string: "https://nomorebits.github.io/windowry-site/")!
    public static let buyMeACoffeeURL = URL(string: "https://buymeacoffee.com/nomorebits")!
    public static let repositoryURL = URL(string: "https://github.com/nomorebits/windowry")!
    public static let releasesURL = URL(string: "https://github.com/nomorebits/windowry/releases")!
    public static let privacyURL = repositoryURL.appending(path: "blob/main/PRIVACY.md")
    public static let issuesURL = URL(string: "https://github.com/nomorebits/windowry/issues")!
}

/// Where the app listens and the CLI connects. Purely local (AF_UNIX).
public enum ControlSocket {
    /// Each connection carries one newline-delimited JSON message in each direction.
    public static func readMessage(from fd: Int32, limit: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < limit {
            let count = read(fd, &buffer, min(buffer.count, limit - data.count))
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            let chunk = buffer.prefix(count)
            if let newline = chunk.firstIndex(of: 0x0A) {
                data.append(contentsOf: chunk[..<newline])
                return data
            }
            data.append(contentsOf: chunk)
        }
        return nil
    }

    public static func writeMessage(_ payload: Data, to fd: Int32) -> Bool {
        // A CLI process can exit while the app is still preparing its response.
        var enabled: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else { return false }
        var message = payload
        message.append(0x0A)
        return message.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return false }
            var offset = 0
            while offset < bytes.count {
                let count = write(fd, base.advanced(by: offset), bytes.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
    }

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
