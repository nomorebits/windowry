// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Darwin
import Foundation
import WindowryKit

enum WindowryBuild {
    static let version = windowryVersion
    static let bundleIdentifier = windowryBundleIdentifier
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
    }
}

@main
@MainActor
struct WindowryMain {
    private static var appDelegate: AppDelegate?
    private static var instanceLockFD: Int32 = -1

    /// Returns false when another Windowry process already holds the single-instance lock.
    private static func acquireInstanceLock() -> Bool {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = base.appendingPathComponent("Windowry", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("instance.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        instanceLockFD = fd
        return true
    }

    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--version") {
            print("Windowry \(WindowryBuild.version)")
            return
        }
        if arguments.contains("--help") {
            print("""
            Windowry \(WindowryBuild.version) — a free, open-source, local-first window manager for macOS.

            Usage: Windowry [--version] [--help] [--settings]

            Windowry lives in the menu bar. Grant Accessibility access in System Settings,
            then use the menu or the global shortcuts to snap and tile windows.
            """)
            return
        }
        guard acquireInstanceLock() else { return }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        appDelegate = delegate
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}
