// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import CoreGraphics
import Foundation
import WindowryKit

/// Temporary session event tap used only while recording a shortcut in Settings.
///
/// It intercepts the next key-down before Carbon hotkeys (Windowry's own or another app's) can
/// consume it, so a chord that is already taken can still be recorded, reported as a conflict or
/// registration failure, and replaced/cleared. The tap returns everything else untouched.
final class ShortcutCaptureTap {
    var onKeyDown: ((UInt16, ShortcutModifiers) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private let lock = NSLock()
    private var started = false

    deinit {
        stop()
    }

    @discardableResult
    func start() -> Bool {
        guard !started else { return true }
        let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue
        guard let created = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                              place: .headInsertEventTap,
                                              options: .defaultTap,
                                              eventsOfInterest: mask,
                                              callback: shortcutCaptureCallback,
                                              userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            return false
        }
        tap = created
        guard let createdSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else {
            CFMachPortInvalidate(created)
            tap = nil
            return false
        }
        source = createdSource
        let thread = Thread { [weak self] in
            guard let self else { return }
            lock.lock()
            guard tap === created else {
                lock.unlock()
                return
            }
            runLoop = CFRunLoopGetCurrent()
            lock.unlock()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), createdSource, .commonModes)
            CGEvent.tapEnable(tap: created, enable: true)
            CFRunLoopRun()
        }
        thread.name = "Windowry.ShortcutCaptureTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        started = true
        return true
    }

    func stop() {
        guard started else { return }
        started = false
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
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = tap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        var modifiers: ShortcutModifiers = []
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        let handler = onKeyDown
        DispatchQueue.main.async {
            handler?(keyCode, modifiers)
        }
        return nil
    }
}

private let shortcutCaptureCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<ShortcutCaptureTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
