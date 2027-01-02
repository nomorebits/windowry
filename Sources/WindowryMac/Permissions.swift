// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import ApplicationServices
import Combine
import ScreenCaptureKit

/// Tracks the system permissions Windowry uses:
/// - Accessibility: moving/resizing/focusing windows (core feature).
/// - Screen Recording: optional, only for live window thumbnails in Snap Suggestions, Window Switcher and Dock Preview.
@MainActor
public final class PermissionsManager: ObservableObject {
    @Published public private(set) var accessibilityTrusted: Bool
    @Published public private(set) var screenRecordingTrusted: Bool

    @Published public private(set) var resettingAccessibility = false
    @Published public private(set) var accessibilityIssue: String?
    @Published public private(set) var checkingScreenRecording = false
    @Published public private(set) var screenRecordingIssue: String?

    // ScreenCaptureKit can authorize the request while Core Graphics still reports false.
    // Keep this evidence in memory only, until preflight catches up or capture is refused.
    private var verifiedByCaptureKit = false
    private var deniedDespitePreflight = false
    private let checkAccessibility: () -> Bool
    private let checkScreenRecording: () -> Bool
    private var pendingChecks: Task<Void, Never>?
    private var settingsObserver: AnyCancellable?
    var onAccessibilityChange: (() -> Void)?
    var onScreenRecordingChange: (() -> Void)?

    public convenience init() {
        self.init(checkAccessibility: { AXIsProcessTrusted() }, checkScreenRecording: { CGPreflightScreenCaptureAccess() })
        let center = NSWorkspace.shared.notificationCenter
        settingsObserver = center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didDeactivateApplicationNotification))
            .filter { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.systempreferences" }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                // Menu-bar apps may never become active again after a trip to System Settings.
                self?.watchForChanges(attempts: note.name == NSWorkspace.didActivateApplicationNotification ? 120 : 5)
            }
    }

    init(checkAccessibility: @escaping () -> Bool, checkScreenRecording: @escaping () -> Bool) {
        self.checkAccessibility = checkAccessibility
        self.checkScreenRecording = checkScreenRecording
        accessibilityTrusted = checkAccessibility()
        screenRecordingTrusted = checkScreenRecording()
    }

    deinit {
        pendingChecks?.cancel()
    }

    /// Tab selection only needs window control. Avoid a capture preflight on each switch.
    func refreshAccessibility() {
        let trusted = checkAccessibility()
        guard trusted != accessibilityTrusted else { return }
        accessibilityTrusted = trusted
        onAccessibilityChange?()
    }

    /// Menu and CLI callers read the new values immediately. Publish only real changes.
    public func refresh() {
        let accessibility = checkAccessibility()
        let preflight = checkScreenRecording()
        if preflight { verifiedByCaptureKit = false }
        if !preflight { deniedDespitePreflight = false }
        let screen = (preflight && !deniedDespitePreflight) || verifiedByCaptureKit
        if screen, screenRecordingIssue != nil { screenRecordingIssue = nil }
        let changedAccess = accessibility != accessibilityTrusted
        let changedScreen = screen != screenRecordingTrusted
        if accessibility { accessibilityIssue = nil }
        if changedAccess { accessibilityTrusted = accessibility }
        if changedScreen { screenRecordingTrusted = screen }
        if changedAccess { onAccessibilityChange?() }
        if changedScreen { onScreenRecordingChange?() }
    }

    /// A request returns before the user acts. Check briefly without prompting again.
    /// Keep a single bounded task and allow a few retries after leaving System Settings.
    func watchForChanges(attempts: Int = 120, interval: Duration = .seconds(1)) {
        pendingChecks?.cancel()
        refresh()
        pendingChecks = Task { @MainActor [weak self] in
            for _ in 0 ..< attempts {
                do {
                    try await Task.sleep(for: interval)
                } catch { return }
                guard let self, !Task.isCancelled else { return }
                refresh()
            }
        }
    }

    /// Shows the system Accessibility prompt. The user still has to flip the switch in System Settings.
    public func requestAccessibility() {
        // The SDK exposes kAXTrustedCheckOptionPrompt as a mutable C global.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        watchForChanges()
    }

    /// Only a user action may trigger the ScreenCaptureKit prompt. Enumerating shareable
    /// content checks the API used by previews without capturing any pixels or audio.
    public func requestScreenRecording() {
        Task { @MainActor in
            await verifyScreenRecording {
                _ = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            }
            if !screenRecordingTrusted { watchForChanges() }
        }
    }

    func verifyScreenRecording(using probe: () async throws -> Void) async {
        guard !checkingScreenRecording else { return }
        checkingScreenRecording = true
        defer { checkingScreenRecording = false }
        do {
            try await probe()
            verifiedByCaptureKit = true
            deniedDespitePreflight = false
        } catch {
            verifiedByCaptureKit = false
            if Self.isAccessDenied(error) { deniedDespitePreflight = true }
            screenRecordingIssue = Self.isAccessDenied(error)
                ? "macOS denied access. Reopen Windowry. If needed, use Reset Permission… under Screen Recording in Settings → General."
                : "ScreenCaptureKit could not check access. Try again in a moment."
        }
        refresh()
    }

    static func isAccessDenied(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == SCStreamErrorDomain && error.code == SCStreamError.Code.userDeclined.rawValue
    }

    func screenRecordingDenied() {
        deniedDespitePreflight = true
        verifiedByCaptureKit = false
        refresh()
    }

    public func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
        watchForChanges()
    }

    public func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        NSWorkspace.shared.open(url)
        watchForChanges()
    }

    public func resetAndRequestScreenRecording() {
        Task {
            await resetScreenRecording(using: { await self.resetPermission($0) }) {
                self.requestScreenRecording()
            }
        }
    }

    func resetScreenRecording(using reset: (String) async -> Bool, request: () -> Void) async {
        refresh()
        guard !screenRecordingTrusted, !checkingScreenRecording else { return }
        checkingScreenRecording = true
        defer { checkingScreenRecording = false }
        guard await reset("ScreenCapture") else {
            screenRecordingIssue = "Reset failed. Remove Windowry from Screen & System Audio Recording in System Settings, then choose Check Access…"
            return
        }
        screenRecordingIssue = nil
        deniedDespitePreflight = false
        verifiedByCaptureKit = false
        request()
    }

    @discardableResult
    public func resetAccessibilityPermission() async -> Bool {
        let success = await resetPermission("Accessibility")
        refresh()
        return success
    }

    /// Limit tccutil to the requested service for this app and keep it off the main thread.
    private func resetPermission(_ service: String) async -> Bool {
        let bundleID = Bundle.main.bundleIdentifier ?? "io.github.nomorebits.windowry"
        let status: Int32 = await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", service, bundleID]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                return -1
            }
            return process.terminationStatus
        }.value
        return status == 0
    }

    /// Resets a stale grant and immediately asks macOS to add Windowry back to the list.
    public func resetAndRequestAccessibility() {
        refresh()
        guard !accessibilityTrusted, !resettingAccessibility else { return }
        resettingAccessibility = true
        accessibilityIssue = nil
        Task {
            defer { resettingAccessibility = false }
            guard await resetAccessibilityPermission() else {
                if !accessibilityTrusted {
                    accessibilityIssue = "Reset failed. Remove Windowry from Accessibility in System Settings and request access again."
                }
                return
            }
            // Give tccd a moment to drop its cached requirement before prompting again.
            try? await Task.sleep(nanoseconds: 200_000_000)
            requestAccessibility()
        }
    }
}
