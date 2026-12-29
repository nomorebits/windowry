// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Combine
import Foundation
import OSLog

/// Reads and toggles macOS's built-in drag tiling through `com.apple.WindowManager`.
///
/// macOS 15+ (Sequoia / Tahoe) tiles windows by itself when they are dragged to screen edges,
/// corners, or the menu bar, drawing its own light-gray preview. That competes with Windowry's
/// drag snapping. This controller lets Windowry switch the three native drag behaviours off or
/// back on. It only touches these three boolean keys; all other window-manager settings stay
/// under the user's control. Everything stays local: reads and writes go through CFPreferences
/// on the user's own domain (the same store `/usr/bin/defaults` uses), with no subprocesses.
@MainActor
public final class MacOSTilingManager: ObservableObject {
    public static let domain = "com.apple.WindowManager"

    /// The three native behaviours exposed under System Settings → Desktop & Dock → Windows.
    public static let keys = [
        "EnableTilingByEdgeDrag", // Drag windows to left or right edge of screen to tile
        "EnableTopTilingByEdgeDrag", // Drag windows to menu bar to fill screen
        "EnableTilingOptionAccelerator" // Hold ⌥ key while dragging windows to tile
    ]

    /// True when any of the built-in drag tiling behaviours is active. macOS defaults absent keys to ON.
    @Published public private(set) var isEnabled: Bool
    @Published public private(set) var lastError: String?

    private let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "macos-tiling")

    public init() {
        isEnabled = Self.readEnabled()
    }

    /// Reads the current system state. Publishes asynchronously so it is safe to call from view lifecycle events.
    public func refresh() {
        let enabled = Self.readEnabled()
        guard enabled != isEnabled else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, isEnabled != enabled else { return }
            isEnabled = enabled
        }
    }

    /// Synchronous reread for command-line responses.
    func reloadNow() {
        isEnabled = Self.readEnabled()
        lastError = nil
    }

    /// Writes all three native drag-tiling behaviours on or off and verifies the result.
    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Bool {
        for key in Self.keys {
            CFPreferencesSetValue(
                key as CFString,
                enabled ? kCFBooleanTrue : kCFBooleanFalse,
                Self.domain as CFString,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
        }
        CFPreferencesAppSynchronize(Self.domain as CFString)
        let readBack = Self.readEnabled()
        isEnabled = readBack
        if readBack == enabled {
            lastError = nil
            log.notice("macOS built-in drag tiling set to \(enabled ? "on" : "off", privacy: .public)")
            return true
        }
        lastError = "macOS did not accept the change. You can adjust it in System Settings → Desktop & Dock → Windows."
        return false
    }

    @discardableResult
    public func enable() -> Bool { setEnabled(true) }

    @discardableResult
    public func disable() -> Bool { setEnabled(false) }

    public func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Reading / writing the system domain

    /// Reads the three keys through CFPreferences — the same store `/usr/bin/defaults` uses —
    /// without spawning a subprocess on the main thread. A missing key means macOS's default (on).
    static func readEnabled() -> Bool {
        for key in keys {
            guard let raw = CFPreferencesCopyAppValue(key as CFString, domain as CFString),
                  let number = raw as? NSNumber
            else { return true }
            if number.boolValue { return true }
        }
        return false
    }
}
