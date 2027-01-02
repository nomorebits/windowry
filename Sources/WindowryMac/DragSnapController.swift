// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Foundation
import WindowryKit

/// Drag-to-edge snapping for Snap Assist.
///
/// Monitors only left-button drags with lightweight global mouse monitors (no polling timers).
/// A snap preview appears when a window that is actually being moved reaches a screen edge or
/// corner; releasing commits the snap. Dragging content inside a stationary window never triggers it.
@MainActor
final class DragSnapController {
    private weak var coordinator: WindowryCoordinator?
    private let preferences: Preferences
    private let preview = SnapPreviewOverlay()
    private var monitors: [Any] = []
    private var started = false
    private var buttonDown = false
    private var candidateID: UUID?
    private var baselineFrame: CGRect?
    private var latestFrame: CGRect?
    private var pointerStart: CGPoint?
    private var windowMoved = false
    private var hoverFrame: CGRect?
    private var lastLivePoll: TimeInterval = 0

    init(preferences: Preferences, coordinator: WindowryCoordinator) {
        self.preferences = preferences
        self.coordinator = coordinator
    }

    isolated deinit {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }) {
            monitors.append(monitor)
        }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            buttonDown = true
            candidateID = nil
            baselineFrame = nil
            latestFrame = nil
            pointerStart = pointerInAX()
            windowMoved = false
            hoverFrame = nil
            preview.hide()

        case .leftMouseDragged:
            guard buttonDown, preferences.mode != .off, preferences.dragToEdgeSnapEnabled || preferences.windowBoundary != .free,
                  let coordinator else { return }

            if candidateID == nil {
                coordinator.userDragStateChanged(isDown: true)
                guard let focused = coordinator.focusedWindowIDForInput, !coordinator.isExcludedForLayout(focused) else { return }
                candidateID = focused
                let frame = coordinator.liveFrameForWindow(focused) ?? coordinator.frameForWindow(focused)
                baselineFrame = frame
                latestFrame = frame
                windowMoved = false
            } else if !windowMoved, let focused = coordinator.focusedWindowIDForInput, focused != candidateID {
                guard !coordinator.isExcludedForLayout(focused) else { return }
                // Focus can arrive a beat after mouse-down when dragging an inactive window.
                candidateID = focused
                let frame = coordinator.liveFrameForWindow(focused) ?? coordinator.frameForWindow(focused)
                baselineFrame = frame
                latestFrame = frame
            }
            guard let candidateID, let baseline = baselineFrame else { return }

            // Reading AX only while a button is held (throttled to 20 Hz) keeps the idle path event-free.
            if event.timestamp - lastLivePoll > 0.05 {
                lastLivePoll = event.timestamp
                if let current = coordinator.liveFrameForWindow(candidateID) {
                    latestFrame = current
                    let dx = abs(current.minX - baseline.minX)
                    let dy = abs(current.minY - baseline.minY)
                    if dx > 3 || dy > 3 {
                        windowMoved = true
                    }
                }
            }
            guard preferences.dragToEdgeSnapEnabled, windowMoved, let frame = latestFrame, frame.size == baseline.size else {
                hoverFrame = nil
                preview.hide()
                return
            }

            let displays = Displays.current()
            let pointer = pointerInAX()
            let display = displayForDrag(pointer: pointer, frame: frame, displays: displays)
            let target = display.flatMap { display -> CGRect? in
                guard let preset = edgePreset(event: event, pointer: pointer, frame: frame, display: display) else { return nil }
                let config = coordinator.configuration(for: display, window: candidateID)
                let rect = SnapEngine.rect(for: preset, in: display, configuration: config).cgRect
                return preset.eighthIndex != nil ? rect : WindowArea(display: display, config: config).requested(rect)
            }
            if target != hoverFrame {
                hoverFrame = target
                if let target {
                    preview.show(axFrame: target)
                } else {
                    preview.hide()
                }
            }

        case .leftMouseUp:
            guard buttonDown else { return }
            buttonDown = false
            let windowID = candidateID
            var finalPreset: SnapPreset?
            var finalDisplay: DisplayInfo?

            if let candidateID, let baseline = baselineFrame,
               let current = coordinator?.liveFrameForWindow(candidateID)
            {
                latestFrame = current
                if !windowMoved {
                    windowMoved = abs(current.minX - baseline.minX) > 3 || abs(current.minY - baseline.minY) > 3
                }
            }
            if preferences.mode != .off, preferences.dragToEdgeSnapEnabled, windowMoved, baselineFrame?.size == latestFrame?.size, let id = windowID,
               let frame = latestFrame ?? coordinator?.frameForWindow(id)
            {
                let pointer = pointerInAX()
                let displays = Displays.current()
                if let display = displayForDrag(pointer: pointer, frame: frame, displays: displays) {
                    finalDisplay = display
                    finalPreset = edgePreset(event: event, pointer: pointer, frame: frame, display: display)
                }
            }

            if finalPreset == nil, let windowID, let latestFrame, let baselineFrame, latestFrame != baselineFrame {
                coordinator?.finishFloatingDrag(id: windowID, frame: latestFrame)
            }
            candidateID = nil
            baselineFrame = nil
            latestFrame = nil
            pointerStart = nil
            windowMoved = false
            hoverFrame = nil
            preview.hide()
            if let finalPreset, let windowID {
                coordinator?.snapWindow(windowID, to: finalPreset, interactive: true, dragDisplay: finalDisplay)
            }
            coordinator?.userDragStateChanged(isDown: false)

        default:
            break
        }
    }

    private func displayForDrag(pointer: CGPoint, frame: CGRect, displays: [DisplayInfo]) -> DisplayInfo? {
        if let underPointer = displays.first(where: { $0.frame.contains(x: pointer.x, y: pointer.y) }) {
            // Prefer the display owning the window when it straddles screens; pointer wins only if the window isn't on it.
            if let owner = Displays.display(containing: frame, in: displays), owner.frame.contains(x: pointer.x, y: pointer.y) {
                return owner
            }
            return underPointer
        }
        return Displays.display(containing: frame, in: displays)
    }

    private func edgePreset(event: NSEvent, pointer: CGPoint, frame: CGRect, display: DisplayInfo) -> SnapPreset? {
        if event.modifierFlags.contains(.option) {
            return SnapEngine.edgeEighth(at: pointer, in: display)
        }
        return SnapEngine.dragSnapPreset(windowFrame: Rect(frame), pointer: pointer, in: display,
                                         baselineFrame: baselineFrame.map { Rect($0) }, dragStartPointer: pointerStart)
    }

    private func pointerInAX() -> CGPoint {
        let cocoa = NSEvent.mouseLocation
        return CGPoint(x: cocoa.x, y: CGFloat(Displays.primaryHeight()) - cocoa.y)
    }
}
