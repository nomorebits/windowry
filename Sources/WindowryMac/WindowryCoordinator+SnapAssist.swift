// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import WindowryKit

public extension WindowryCoordinator {
    // MARK: - Snap Assist actions

    var focusedSnapWindowID: UUID? { registry.focusedWindowID }

    func snapFocused(to preset: SnapPreset, window id: UUID? = nil) {
        let target = id.flatMap { registry.window($0) } ?? (id == nil ? focusedRecord : nil)
        guard permissions.accessibilityTrusted, let record = target else {
            NSSound.beep()
            return
        }
        guard !isExcluded(record) else {
            log.notice("Snap refused: focused window is excluded by a Windowry rule")
            NSSound.beep()
            return
        }
        if !snapWindow(record.id, to: preset, interactive: true) { NSSound.beep() }
    }

    /// Snaps any known window to a preset on the display it currently occupies.
    /// In Flow mode a tiled window is floated so it stays where it was manually placed.
    @discardableResult
    func snapWindow(_ id: UUID, to preset: SnapPreset) -> Bool {
        snapWindow(id, to: preset, interactive: false)
    }

    internal func dismissSnapSuggestions() {
        snapSuggestions?.dismiss()
        snapSuggestions = nil
    }

    @discardableResult
    internal func snapWindow(_ id: UUID, to preset: SnapPreset, interactive: Bool, dragDisplay: DisplayInfo? = nil) -> Bool {
        dismissSnapSuggestions()
        guard permissions.accessibilityTrusted, let record = registry.window(id) else {
            NSSound.beep()
            return false
        }
        guard !isExcluded(record) else {
            log.notice("Snap refused: window is excluded by a Windowry rule")
            NSSound.beep()
            return false
        }
        let dragTarget = activeMode == .snap ? dragDisplay : nil
        guard let display = dragTarget ?? Displays.display(containing: record.frame) else { return false }

        let target = SnapEngine.rect(for: preset, in: display, configuration: configuration(for: display, window: id))
        if preset.eighthIndex != nil {
            guard placeEighth(target.cgRect, for: id, on: display, warn: interactive) else { return false }
        } else {
            guard place(target.cgRect, for: id) else { return false }
        }
        if activeMode == .flow, var tree = flowLayouts[display.id], tree.contains(id) {
            floatingWindows.insert(id)
            tree.remove(id)
            flowLayouts[display.id] = tree
            if lastFocusedFlowWindow == id { lastFocusedFlowWindow = nil }
            reconcileFlow(force: true)
        }
        if interactive, activeMode == .snap, preferences.snapSuggestionsEnabled, preset != .fill {
            let controller = SnapSuggestionController(coordinator: self)
            snapSuggestions = controller
            controller.begin(after: preset, window: id, display: display)
        }
        return true
    }

    /// Activates and focuses a known window (used by the CLI).
    @discardableResult
    internal func focusWindow(_ id: UUID) -> Bool {
        registry.focus(id)
    }

    /// Maximizes a window to the display's usable area (respecting the outer margin), or restores
    /// its previous frame. In Auto Flow a tiled window is floated while maximized and re-tiled on restore.
    @discardableResult
    func toggleMaximizeWindow(_ id: UUID) -> Bool {
        guard permissions.accessibilityTrusted, let record = registry.window(id), !isExcluded(record) else { return false }
        if let previous = maximizedFrames.removeValue(forKey: id) {
            if activeMode == .flow, maximizedFlowTiled.remove(id) != nil {
                floatingWindows.remove(id)
                let displays = Displays.current()
                if let display = Displays.display(containing: record.frame, in: displays) {
                    let config = configuration(for: display)
                    let area = SnapEngine.availableRect(for: display, configuration: config)
                    var tree = flowLayouts[display.id] ?? LayoutTree()
                    let target = lastFocusedFlowWindow.flatMap { tree.contains($0) ? $0 : nil } ?? tree.windows.last
                    tree.insert(id, targeting: target, orientation: nil, in: area, innerGap: config.innerGap,
                                minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
                    flowLayouts[display.id] = tree
                    lastFocusedFlowWindow = id
                    reconcileFlow(force: true)
                    registry.focus(id)
                    log.notice("Restored maximized window to Auto Flow")
                    return true
                }
            }
            let restored = place(previous, for: id)
            log.notice("Restored maximized window frame: \(restored, privacy: .public)")
            return restored
        }
        let displays = Displays.current()
        guard let display = Displays.display(containing: record.frame, in: displays) else { return false }
        let target = SnapEngine.rect(for: .fill, in: display, configuration: configuration(for: display))
        maximizedFrames[id] = record.frame
        if activeMode == .flow, var tree = flowLayouts[display.id], tree.contains(id) {
            floatingWindows.insert(id)
            tree.remove(id)
            flowLayouts[display.id] = tree
            if lastFocusedFlowWindow == id { lastFocusedFlowWindow = nil }
            maximizedFlowTiled.insert(id)
            reconcileFlow(force: true)
        }
        let applied = place(target.cgRect, for: id)
        log.notice("Maximized window to display area: \(applied, privacy: .public)")
        return applied
    }

    /// Snap Assist's on-demand tidy-up: equal columns across the focused window's display.
    func arrangeSnapWindows() {
        guard activeMode == .snap, permissions.accessibilityTrusted else {
            NSSound.beep()
            return
        }
        let displays = Displays.current()
        let anchorFrame = focusedRecord?.frame ?? displays.first(where: \.isPrimary)?.frame.cgRect ?? .zero
        guard let display = Displays.display(containing: anchorFrame, in: displays) else { return }
        let candidates = eligibleWindows(on: display, displays: displays)
            .filter { !$0.isMinimized }
            .sorted { lhs, rhs in
                if abs(lhs.frame.minX - rhs.frame.minX) > 1 { return lhs.frame.minX < rhs.frame.minX }
                return lhs.frame.minY < rhs.frame.minY
            }
        guard !candidates.isEmpty else { return }
        let frames = SnapEngine.arrangeColumns(count: candidates.count, in: display, configuration: configuration(for: display))
        for (record, rect) in zip(candidates, frames) {
            _ = place(rect.cgRect, for: record.id, synchronizeGroup: false)
        }
    }
}
