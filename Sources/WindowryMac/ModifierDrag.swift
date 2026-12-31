// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import AppKit
import ApplicationServices

/// Only installed when the user enables modifier dragging. Match the window
/// under the pointer once, then coalesce updates outside the event callback.
@MainActor
final class ModifierDrag {
    private struct Gesture {
        let id: UUID
        let start: CGPoint
        let initial: CGRect
        let resizing: Bool
    }

    private weak var coordinator: WindowryCoordinator?
    private var tap: CFMachPort?
    private var gesture: Gesture?
    private var pending: Task<Void, Never>?
    private var point = CGPoint.zero

    init(coordinator: WindowryCoordinator) { self.coordinator = coordinator }

    isolated deinit {
        pending?.cancel()
        if let tap { CFMachPortInvalidate(tap) }
    }

    func start() -> Bool {
        let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, context in
                                              guard let context else { return Unmanaged.passUnretained(event) }
                                              let controller = Unmanaged<ModifierDrag>.fromOpaque(context).takeUnretainedValue()
                                              let flags = event.flags
                                              let location = event.location
                                              let handled = MainActor.assumeIsolated {
                                                  controller.handle(type, flags: flags, location: location)
                                              }
                                              return handled ? nil : Unmanaged.passUnretained(event)
                                          }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        cancel()
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
        if gesture != nil { coordinator?.userDragStateChanged(isDown: false) }
        gesture = nil
    }

    private func handle(_ type: CGEventType, flags: CGEventFlags, location: CGPoint) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancel()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard let coordinator else { return false }
        if type == .leftMouseDown || type == .rightMouseDown {
            if gesture != nil { cancel() }
            guard coordinator.preferences.windowModifier.matches(flags),
                  let record = hit(location, registry: coordinator.registry), coordinator.canManipulate(record) else { return false }
            gesture = Gesture(id: record.id, start: location, initial: record.frame, resizing: type == .rightMouseDown)
            coordinator.userDragStateChanged(isDown: true)
            return true
        }
        guard let gesture, gesture.resizing == (type == .rightMouseDragged || type == .rightMouseUp) else { return false }
        point = location
        if type == .leftMouseUp || type == .rightMouseUp {
            let end = point
            cancel()
            Task { @MainActor [weak self] in self?.apply(gesture, to: end, final: true) }
        } else if pending == nil {
            pending = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                guard let self else { return }
                pending = nil
                apply(gesture, to: point, final: false)
            }
        }
        return true
    }

    private func hit(_ point: CGPoint, registry: WindowRegistry) -> WindowRegistry.WindowRecord? {
        let system = AXUIElementCreateSystemWide()
        AXUI.setMessagingTimeout(for: system, seconds: 0.05)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit else { return nil }
        AXUI.setMessagingTimeout(for: hit, seconds: 0.05)
        let window = AXUI.copyAttribute(hit, kAXWindowAttribute) ?? hit
        return registry.windows.first { CFEqual($0.element, window) }
    }

    private func apply(_ gesture: Gesture, to point: CGPoint, final: Bool) {
        guard let coordinator, let record = coordinator.registry.window(gesture.id), coordinator.canManipulate(record),
              point != gesture.start || record.frame != gesture.initial else { return }
        let displays = Displays.current()
        let pointerDisplay = displays.first { $0.frame.cgRect.contains(point) }
        guard let display = gesture.resizing ? Displays.display(containing: gesture.initial, in: displays) : pointerDisplay else { return }
        let boundary = coordinator.preferences.windowBoundary
        let area = WindowArea(display: display, config: coordinator.configuration(for: display, window: gesture.id), boundary: boundary)
        let target = area.dragged(gesture.initial, from: gesture.start, to: point, resizing: gesture.resizing, confined: boundary != .free)
        if gesture.resizing {
            coordinator.registry.setFrame(target, for: gesture.id)
        } else {
            coordinator.registry.move(gesture.id, to: target.origin)
        }
        if final, let actual = coordinator.registry.measuredFrame(gesture.id) {
            coordinator.finishFloatingDrag(id: gesture.id, frame: actual)
        }
    }
}
