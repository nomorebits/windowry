// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import CoreGraphics
import Foundation

/// Optional session event tap for "click Dock icon to minimize".
///
/// The main actor publishes a tiny lock-protected snapshot (Dock item frames → pids and the
/// window each pid should minimize). The tap makes its swallow/pass decision synchronously on its
/// own run-loop thread; everything else passes through untouched. Disabled unless the user picks
/// Minimize current window or Single-window apps in Settings.
/// UI callbacks belong to the main actor. The lock protects the tap thread’s shared state.
final class DockInteractionTap: @unchecked Sendable {
    struct Entry {
        let frame: CGRect
        let pid: pid_t
    }

    @MainActor var onMinimize: ((UUID) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private let lock = NSLock()
    private var entries: [Entry] = []
    private var plans: [pid_t: UUID] = [:]
    private var enabled = false
    @MainActor private var started = false

    @MainActor init() {}

    deinit {
        invalidateTap()
    }

    @discardableResult
    @MainActor func start() -> Bool {
        guard !started else { return true }
        let mask: CGEventMask = 1 << CGEventType.leftMouseDown.rawValue
        guard let created = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                              place: .headInsertEventTap,
                                              options: .defaultTap,
                                              eventsOfInterest: mask,
                                              callback: dockInteractionCallback,
                                              userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            return false
        }
        guard let createdSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else {
            CFMachPortInvalidate(created)
            return false
        }
        lock.withLock {
            tap = created
            source = createdSource
        }
        let identity = ObjectIdentifier(created)
        let thread = Thread { [weak self] in
            guard let self else { return }
            lock.lock()
            guard let source, let tap, ObjectIdentifier(tap) == identity else {
                lock.unlock()
                return
            }
            runLoop = CFRunLoopGetCurrent()
            lock.unlock()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "Windowry.DockInteractionTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        started = true
        return true
    }

    @MainActor func stop() {
        guard started else { return }
        started = false
        invalidateTap()
    }

    private func invalidateTap() {
        lock.lock()
        let tap = tap
        let runLoop = runLoop
        self.tap = nil
        source = nil
        self.runLoop = nil
        lock.unlock()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
            CFRunLoopWakeUp(runLoop)
        }
        lock.lock()
        enabled = false
        entries = []
        plans = [:]
        lock.unlock()
    }

    /// Called by the controller on the main actor after Dock geometry or window state changes.
    func update(entries: [Entry], plans: [pid_t: UUID], enabled: Bool) {
        lock.lock()
        self.entries = entries
        self.plans = plans
        self.enabled = enabled
        lock.unlock()
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = tap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .leftMouseDown else { return Unmanaged.passUnretained(event) }
        // Modified clicks (⌘-click, ⌥-click, control-click…) keep their macOS meaning.
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskAlternate) || flags.contains(.maskControl) || flags.contains(.maskShift) {
            return Unmanaged.passUnretained(event)
        }
        let point = event.location
        lock.lock()
        let active = enabled
        var target: UUID?
        if active, let entry = entries.first(where: { $0.frame.contains(point) }) {
            target = plans[entry.pid]
        }
        lock.unlock()
        guard let target else { return Unmanaged.passUnretained(event) }
        DispatchQueue.main.async { [weak self] in self?.onMinimize?(target) }
        return nil
    }
}

private let dockInteractionCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<DockInteractionTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
