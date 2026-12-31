// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import OSLog
import WindowryKit

private let windowryAXCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let registry = Unmanaged<WindowRegistry>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    // AX observers are installed exclusively on the main run loop.
    nonisolated(unsafe) let observedElement = element
    MainActor.assumeIsolated {
        registry.handleAXNotification(name: name, element: observedElement)
    }
}

/// Event-driven catalogue of standard windows across regular apps.
///
/// AX calls are cross-process IPC: this registry refreshes in batches, preserves stable
/// window IDs across refreshes, and coalesces AX / NSWorkspace notifications into a single
/// debounced pass (60 ms). It never polls on a timer.
@MainActor
final class WindowRegistry {
    struct WindowRecord: Identifiable {
        let id: UUID
        let pid: pid_t
        let bundleIdentifier: String
        let appName: String
        let title: String
        var frame: CGRect
        var isMinimized: Bool
        let element: AXUIElement

        var displayTitle: String { title.isEmpty ? appName : title }
        var isOnScreen: Bool { !isMinimized && frame.width > 1 && frame.height > 1 }
    }

    private(set) var windows: [WindowRecord] = []
    private(set) var focusedWindowID: UUID?
    var onCreated: ((WindowRecord) -> Void)?
    private var createdElements: [AXUIElement] = []
    private var launching: [pid_t: TimeInterval] = [:]
    var onChange: (() -> Void)?

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "registry")
    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []
    /// Avoid synchronous, cross-process window scans during a burst of picker input.
    var deferAutomaticRefresh: (() -> Bool)?
    private var pendingRefresh: Task<Void, Never>?
    private var observerRetries: [pid_t: Task<Void, Never>] = [:]
    private var windowWaiters: [UUID: (bundle: String, continuation: CheckedContinuation<Bool, Never>)] = [:]
    /// Most-recently-focused first; drives Window Switcher ordering.
    private var recentWindowIDs: [UUID] = []
    private var started = false
    /// Ignore our own move/resize notifications for a moment after writing a frame.
    private var suppressMovementRefreshUntil = Date.distantPast

    var isRunning: Bool { started }

    // MARK: - Lifecycle

    func start() {
        if !started {
            started = true
            installWorkspaceObservers()
        }
        refresh()
    }

    /// Stops event delivery and empties the catalogue (used when Accessibility is revoked or mode is off).
    func stop() {
        guard started else { return }
        started = false
        createdElements.removeAll()
        launching.removeAll()
        pendingRefresh?.cancel()
        pendingRefresh = nil
        for pid in Array(observers.keys) {
            removeObserver(for: pid)
        }
        for token in workspaceTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceTokens.removeAll()
        for id in Array(windowWaiters.keys) { resumeWaiter(id: id, success: false) }
        let hadWindows = !windows.isEmpty || focusedWindowID != nil
        windows = []
        focusedWindowID = nil
        recentWindowIDs.removeAll()
        if hadWindows { onChange?() }
    }

    private func installWorkspaceObservers() {
        guard workspaceTokens.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                let isTermination = name == NSWorkspace.didTerminateApplicationNotification
                let isLaunch = name == NSWorkspace.didLaunchApplicationNotification
                Task { @MainActor in
                    if isLaunch, let pid { self?.launching[pid] = ProcessInfo.processInfo.systemUptime + 5 }
                    self?.handleWorkspaceChange(terminatedPID: isTermination ? pid : nil)
                }
            }
            workspaceTokens.append(token)
        }
    }

    private func handleWorkspaceChange(terminatedPID: pid_t?) {
        guard started else { return }
        if let terminatedPID {
            removeObserver(for: terminatedPID)
        } else if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            installObserverIfNeeded(for: pid)
        }
        scheduleRefresh()
    }

    // MARK: - Refresh

    private func scheduleRefresh(after nanoseconds: UInt64 = 60_000_000) {
        pendingRefresh?.cancel()
        pendingRefresh = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            while !Task.isCancelled, self?.deferAutomaticRefresh?() == true {
                try? await Task.sleep(for: .milliseconds(80))
            }
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    func handleAXNotification(name: String, element: AXUIElement) {
        guard started else { return }
        if name == kAXWindowCreatedNotification { createdElements.append(element) }
        let isMovement = name == kAXWindowMovedNotification || name == kAXWindowResizedNotification
        if isMovement, Date() < suppressMovementRefreshUntil {
            return
        }
        log.debug("AX notification \(name, privacy: .public)")
        // Manual moves/resizes get a slightly longer debounce so dragging stays smooth and the border follows.
        scheduleRefresh(after: isMovement ? 45_000_000 : 60_000_000)
    }

    /// Enumerates all standard windows of regular apps and publishes a new snapshot if anything changed.
    func refresh() {
        guard started else { return }
        pendingRefresh?.cancel()
        pendingRefresh = nil
        guard AXIsProcessTrusted() else {
            if !windows.isEmpty || focusedWindowID != nil {
                windows = []
                focusedWindowID = nil
                onChange?()
            }
            return
        }

        let running = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && !app.isTerminated && !app.isHidden && app.processIdentifier != ownPID
        }

        struct Fresh {
            let record: WindowRecord
            let isFocused: Bool
        }
        var fresh: [Fresh] = []

        let now = ProcessInfo.processInfo.systemUptime
        launching = launching.filter { $0.value > now }
        var created: [WindowRecord] = []
        let previousByApp = Dictionary(grouping: windows, by: \.pid)
        for app in running {
            let pid = app.processIdentifier
            installObserverIfNeeded(for: pid)
            let appElement = AXUIElementCreateApplication(pid)
            AXUI.setMessagingTimeout(for: appElement, seconds: 0.25)
            let bundleID = app.bundleIdentifier ?? "pid:\(pid)"
            let appName = app.localizedName ?? bundleID

            for element in AXUI.windows(of: appElement) {
                // These notifications are only delivered for observers registered on the window element itself.
                AXUI.setMessagingTimeout(for: element)
                let existingID = previousByApp[pid]?.first { CFEqual($0.element, element) }?.id
                if existingID == nil { observeWindowElement(element, pid: pid) }
                guard let role = AXUI.string(element, kAXRoleAttribute), role == kAXWindowRole else { continue }
                let subrole = AXUI.string(element, kAXSubroleAttribute) ?? ""
                let minimized = AXUI.bool(element, kAXMinimizedAttribute)
                // Some apps (TextEdit, for example) re-tag a minimized standard window as AXDialog.
                // Keep those in the catalogue so the switcher and Dock previews can show them.
                let isWindow = subrole == kAXStandardWindowSubrole || subrole.isEmpty || (minimized && subrole == "AXDialog")
                guard isWindow else { continue }
                // Full-screen windows live on their own Space; leave them alone instead of fighting macOS.
                guard !AXUI.bool(element, "AXFullScreen") else { continue }
                let rawFrame = AXUI.frame(of: element)
                if !minimized {
                    guard let frame = rawFrame, frame.width >= 120, frame.height >= 80 else { continue }
                }
                // Minimized windows often report no AX frame while in the Dock. Keep them in the
                // catalogue with a zero frame: the Window Switcher and Dock Preview list them, while
                // Auto Flow and snap actions already filter minimized records out.
                let frame = rawFrame ?? .zero
                let title = AXUI.string(element, kAXTitleAttribute) ?? ""
                let focused = AXUI.bool(element, kAXFocusedAttribute)
                let record = WindowRecord(id: existingID ?? UUID(), pid: pid, bundleIdentifier: bundleID,
                                          appName: appName, title: title, frame: frame,
                                          isMinimized: minimized, element: element)
                if existingID == nil, !minimized,
                   launching[pid] != nil || createdElements.contains(where: { CFEqual($0, element) })
                {
                    created.append(record)
                }
                fresh.append(Fresh(record: record, isFocused: focused))
            }
        }

        fresh.sort { lhs, rhs in
            let left = lhs.record
            let right = rhs.record
            if left.appName != right.appName {
                return left.appName.localizedCaseInsensitiveCompare(right.appName) == .orderedAscending
            }
            if left.title != right.title {
                return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
            }
            return left.id.uuidString < right.id.uuidString
        }

        var newFocused: UUID?
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            let frontElement = AXUIElementCreateApplication(front.processIdentifier)
            AXUI.setMessagingTimeout(for: frontElement)
            if let focusedElement = AXUI.focusedWindow(of: frontElement),
               let match = fresh.first(where: { $0.record.pid == front.processIdentifier && CFEqual($0.record.element, focusedElement) })
            {
                newFocused = match.record.id
            } else if let focusedRecord = fresh.first(where: { $0.isFocused }) {
                newFocused = focusedRecord.record.id
            }
        } else if let previous = focusedWindowID, fresh.contains(where: { $0.record.id == previous }) {
            // Our own settings window is frontmost: keep the last external focus.
            newFocused = previous
        }
        if newFocused == nil {
            newFocused = fresh.first(where: { $0.isFocused })?.record.id
        }

        let newWindows = fresh.map(\.record)
        // Maintain recency: focused first, then previous recency order, then newly seen windows.
        if let focused = newFocused {
            recentWindowIDs.removeAll { $0 == focused }
            recentWindowIDs.insert(focused, at: 0)
        }
        let validIDs = Set(newWindows.map(\.id))
        recentWindowIDs.removeAll { !validIDs.contains($0) }
        let recent = Set(recentWindowIDs)
        for window in newWindows where !recent.contains(window.id) {
            recentWindowIDs.append(window.id)
        }
        let changed = !Self.snapshotsEqual(windows, newWindows) || newFocused != focusedWindowID
        if changed {
            windows = newWindows
            focusedWindowID = newFocused
        }
        createdElements.removeAll()
        for record in created {
            launching[record.pid] = nil
            onCreated?(record)
        }
        resumeWindowWaiters()
        if changed {
            onChange?()
        }
    }

    /// Awaits a non-minimized standard window for `bundleIdentifier`, waking on registry refreshes.
    /// The timeout uses one cancellable Task rather than a polling timer.
    func waitForWindow(bundleIdentifier: String, timeout: TimeInterval = 5) async -> Bool {
        if windows.contains(where: { $0.bundleIdentifier == bundleIdentifier && !$0.isMinimized }) { return true }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            windowWaiters[id] = (bundleIdentifier, continuation)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self else { return }
                resumeWaiter(id: id, success: false)
            }
        }
    }

    private func resumeWindowWaiters() {
        for (id, waiter) in windowWaiters where windows.contains(where: { $0.bundleIdentifier == waiter.bundle && !$0.isMinimized }) {
            resumeWaiter(id: id, success: true)
        }
    }

    private func resumeWaiter(id: UUID, success: Bool) {
        guard let waiter = windowWaiters.removeValue(forKey: id) else { return }
        waiter.continuation.resume(returning: success)
    }

    /// All windows, most recently focused first (ties keep the registry order).
    var windowsInMRUOrder: [WindowRecord] {
        let byID = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
        var ordered = recentWindowIDs.compactMap { byID[$0] }
        let included = Set(ordered.map(\.id))
        ordered.append(contentsOf: windows.filter { !included.contains($0.id) })
        return ordered
    }

    func noteFocused(_ id: UUID) {
        recentWindowIDs.removeAll { $0 == id }
        recentWindowIDs.insert(id, at: 0)
    }

    private static func snapshotsEqual(_ lhs: [WindowRecord], _ rhs: [WindowRecord]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (a, b) in zip(lhs, rhs) {
            guard a.id == b.id, a.title == b.title, a.isMinimized == b.isMinimized,
                  Rect(a.frame).isApproximatelyEqual(to: Rect(b.frame)) else { return false }
        }
        return true
    }

    // MARK: - AX observers

    /// Window-scoped notifications (close, minimize, restore, move and resize) must be added to the
    /// window element, not just the application element. Adding an already-registered notification
    /// simply returns an error we ignore.
    private func observeWindowElement(_ element: AXUIElement, pid: pid_t) {
        guard let observer = observers[pid] else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let windowNotifications: [String] = [
            kAXUIElementDestroyedNotification,
            kAXWindowMiniaturizedNotification,
            kAXWindowDeminiaturizedNotification,
            kAXWindowMovedNotification,
            kAXWindowResizedNotification
        ]
        for name in windowNotifications {
            AXObserverAddNotification(observer, element, name as CFString, refcon)
        }
    }

    private func installObserverIfNeeded(for pid: pid_t) {
        guard started, pid != ownPID, observers[pid] == nil else { return }
        var observer: AXObserver?
        let status = AXObserverCreate(pid, windowryAXCallback, &observer)
        guard status == .success, let observer else { return }
        let appElement = AXUIElementCreateApplication(pid)
        AXUI.setMessagingTimeout(for: appElement, seconds: 0.25)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [String] = [
            kAXWindowCreatedNotification,
            kAXUIElementDestroyedNotification,
            kAXWindowMiniaturizedNotification,
            kAXWindowDeminiaturizedNotification,
            kAXFocusedWindowChangedNotification,
            kAXMainWindowChangedNotification,
            kAXTitleChangedNotification,
            kAXWindowMovedNotification,
            kAXWindowResizedNotification
        ]
        let retry = notifications.filter { name in
            AXObserverAddNotification(observer, appElement, name as CFString, refcon) == .cannotComplete
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), CFRunLoopMode.commonModes)
        observers[pid] = observer

        // An app may still be launching when it first accepts AX requests. Retry
        // transient registration failures once so a missing observer cannot silently
        // leave later window changes undiscovered.
        if !retry.isEmpty {
            observerRetries[pid] = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, let observer = observers[pid] else { return }
                observerRetries[pid] = nil
                let refcon = Unmanaged.passUnretained(self).toOpaque()
                for name in retry {
                    AXObserverAddNotification(observer, appElement, name as CFString, refcon)
                }
                scheduleRefresh()
            }
        }
    }

    private func removeObserver(for pid: pid_t) {
        observerRetries.removeValue(forKey: pid)?.cancel()
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), CFRunLoopMode.commonModes)
    }

    // MARK: - Queries & actions

    func window(_ id: UUID) -> WindowRecord? {
        windows.first { $0.id == id }
    }

    /// Read the current frame directly from Accessibility.
    func liveFrame(_ id: UUID) -> CGRect? {
        guard let record = window(id) else { return nil }
        return AXUI.frame(of: record.element)
    }

    /// Replace the optimistic cached frame with the geometry the app actually accepted.
    func measuredFrame(_ id: UUID) -> CGRect? {
        guard let index = windows.firstIndex(where: { $0.id == id }),
              let frame = AXUI.frame(of: windows[index].element) else { return nil }
        windows[index].frame = frame
        return frame
    }

    @discardableResult
    func move(_ id: UUID, to point: CGPoint) -> Bool {
        guard let index = windows.firstIndex(where: { $0.id == id }),
              AXUI.setPosition(point, of: windows[index].element) else { return false }
        windows[index].frame.origin = point
        suppressMovementRefreshUntil = Date().addingTimeInterval(0.28)
        return true
    }

    @discardableResult
    func setFrame(_ frame: CGRect, for id: UUID) -> Bool {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return false }
        let record = windows[index]
        let success = AXUI.setFrame(frame, of: record.element)
        if success {
            windows[index].frame = frame
            // Suppress the AX moved/resized echoes caused by this write (and the animation that follows it).
            suppressMovementRefreshUntil = Date().addingTimeInterval(0.28)
        }
        return success
    }

    /// Raises a window above its tab-group siblings without activating its app.
    @discardableResult
    func raise(_ id: UUID) -> Bool {
        guard let record = window(id) else { return false }
        return AXUIElementPerformAction(record.element, kAXRaiseAction as CFString) == .success
    }

    @discardableResult
    func focus(_ id: UUID, switchingTab: Bool = false) -> Bool {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return false }
        let record = windows[index]
        if record.isMinimized {
            _ = AXUI.setMinimized(false, of: record.element)
            windows[index].isMinimized = false
        }
        // Only a same-process tab switch can skip application activation. Confirm
        // the cached focus still belongs to the foreground app before skipping it.
        let sameAppTab = switchingTab && focusedWindowID.flatMap { window($0)?.pid } == record.pid
        if let app = NSRunningApplication(processIdentifier: record.pid), !sameAppTab || !app.isActive {
            app.activate()
        }
        let success = AXUI.focus(record.element)
        focusedWindowID = id
        noteFocused(id)
        return success
    }
}
