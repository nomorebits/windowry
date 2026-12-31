// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Carbon.HIToolbox
import CoreGraphics
import Foundation

enum SwitcherDirection {
    case next, previous, left, right, up, down
}

enum SwitcherWindowAction {
    case closeWindow, minimizeWindow, hideApp, quitApp
}

/// Owns a CGEventTap that takes over ⌘Tab / ⌘` while Windowry is trusted.
///
/// The tap callback runs on a dedicated run-loop thread. It makes the swallow/navigate decision
/// synchronously, then hops to the main actor for UI work. Tab key events are consumed only while
/// a switcher session is active (or when they are the opening chord); everything else passes through.
/// UI callbacks belong to the main actor. The lock protects the tap thread’s shared state.
final class SwitcherEventTap: @unchecked Sendable {
    @MainActor var onOpen: ((_ allApps: Bool, _ backward: Bool) -> Void)?
    @MainActor var onMove: ((SwitcherDirection) -> Void)?
    @MainActor var onCommit: (() -> Void)?
    @MainActor var onCancel: (() -> Void)?
    @MainActor var onAction: ((SwitcherWindowAction) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private let lock = NSLock()
    private var sessionActive = false
    private var allKey = CGEventFlags.maskCommand, localKey = CGEventFlags.maskCommand, held = CGEventFlags.maskCommand
    private var sticky = false
    private var verticalMode = false
    private var opensVertical = false
    private var modifierWasDown = false
    @MainActor private var started = false

    @MainActor init() {}

    deinit {
        invalidateTap()
    }

    @discardableResult
    @MainActor func start() -> Bool {
        guard !started else { return true }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let created = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                              place: .headInsertEventTap,
                                              options: .defaultTap,
                                              eventsOfInterest: mask,
                                              callback: switcherTapCallback,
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
        thread.name = "Windowry.SwitcherEventTap"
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
        sessionActive = false
        lock.unlock()
    }

    /// The opening modifier can be released before the main thread has presented the panel.
    func setOpeningStyle(vertical: Bool, workspace: WorkspaceOptions = WorkspaceOptions()) {
        lock.lock()
        opensVertical = vertical; allKey = workspace.switchKey.flag; localKey = workspace.appKey.flag; sticky = workspace.sticky
        lock.unlock()
    }

    /// Called by the controller on the main actor whenever the overlay opens or closes.
    func setSession(active: Bool, vertical: Bool) {
        lock.lock()
        sessionActive = active
        verticalMode = vertical
        modifierWasDown = active
        lock.unlock()
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = tap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let flags = event.flags
        let command = flags.contains(.maskCommand)
        let shift = flags.contains(.maskShift)
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        lock.lock()
        let active = sessionActive
        let vertical = verticalMode
        let opening = keyCode == Int64(kVK_Tab) ? allKey : localKey
        let pressed = flags.contains(held)
        let persist = sticky
        lock.unlock()

        switch type {
        case .keyDown:
            if !active {
                guard flags.intersection([.maskCommand, .maskAlternate, .maskControl]) == opening else {
                    return Unmanaged.passUnretained(event)
                }
                let allApps = keyCode == Int64(kVK_Tab)
                guard allApps || keyCode == Int64(kVK_ANSI_Grave) else { return Unmanaged.passUnretained(event) }
                lock.lock()
                held = opening
                sessionActive = true
                verticalMode = opensVertical
                modifierWasDown = true
                lock.unlock()
                DispatchQueue.main.async { [weak self] in self?.onOpen?(allApps, shift) }
                return nil
            }

            switch keyCode {
            case Int64(kVK_ANSI_Grave) where !pressed && vertical:
                return Unmanaged.passUnretained(event)
            case Int64(kVK_Tab), Int64(kVK_ANSI_Grave):
                DispatchQueue.main.async { [weak self] in self?.onMove?(shift ? .previous : .next) }
                return nil
            case Int64(kVK_LeftArrow):
                DispatchQueue.main.async { [weak self] in self?.onMove?(.left) }
                return nil
            case Int64(kVK_RightArrow):
                DispatchQueue.main.async { [weak self] in self?.onMove?(.right) }
                return nil
            case Int64(kVK_UpArrow):
                DispatchQueue.main.async { [weak self] in self?.onMove?(.up) }
                return nil
            case Int64(kVK_DownArrow):
                DispatchQueue.main.async { [weak self] in self?.onMove?(.down) }
                return nil
            case Int64(kVK_Escape):
                DispatchQueue.main.async { [weak self] in self?.onCancel?() }
                return nil
            case Int64(kVK_Return), Int64(kVK_ANSI_KeypadEnter):
                DispatchQueue.main.async { [weak self] in self?.onCommit?() }
                return nil
            case Int64(kVK_Space): // commits horizontal; types a space in vertical search
                if vertical { return Unmanaged.passUnretained(event) }
                DispatchQueue.main.async { [weak self] in self?.onCommit?() }
                return nil
            default:
                break
            }

            if command {
                if vertical, [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z].contains(Int(keyCode)) {
                    return Unmanaged.passUnretained(event)
                }
                let action: SwitcherWindowAction? = switch keyCode {
                case Int64(kVK_ANSI_W): .closeWindow
                case Int64(kVK_ANSI_M): .minimizeWindow
                case Int64(kVK_ANSI_H): .hideApp
                case Int64(kVK_ANSI_Q): .quitApp
                default: nil
                }
                if let action {
                    DispatchQueue.main.async { [weak self] in self?.onAction?(action) }
                }
                return nil // swallow other Cmd chords while the switcher owns input
            }
            if vertical {
                return Unmanaged.passUnretained(event) // typing goes to the search field in our panel
            }
            return nil // horizontal: swallow stray keys

        case .keyUp:
            if active, keyCode == Int64(kVK_Tab) { return nil }
            return Unmanaged.passUnretained(event)

        case .flagsChanged:
            if active {
                lock.lock()
                let wasDown = modifierWasDown
                if pressed {
                    modifierWasDown = true
                } else if wasDown {
                    modifierWasDown = false
                }
                lock.unlock()
                if !pressed, wasDown, !vertical, !persist {
                    DispatchQueue.main.async { [weak self] in self?.onCommit?() }
                }
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }
}

private let switcherTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<SwitcherEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
