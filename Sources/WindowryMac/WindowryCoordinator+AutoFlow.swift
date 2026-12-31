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
    // MARK: - Auto Flow actions

    @discardableResult
    internal func focusNeighbor(_ direction: Direction) -> Bool {
        guard activeMode == .flow, permissions.accessibilityTrusted,
              let record = focusedRecord, let focusedID = registry.focusedWindowID
        else {
            NSSound.beep()
            return false
        }
        let displays = Displays.current()
        guard let location = locate(focusedID, in: displays) else {
            NSSound.beep()
            return false
        }
        let config = configuration(for: location.display)
        let area = SnapEngine.availableRect(for: location.display, configuration: config)
        if let neighbor = location.tree.focusNeighbor(of: record.id, direction: direction,
                                                      in: area, innerGap: config.innerGap,
                                                      minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
        {
            registry.focus(neighbor)
            return true
        }
        NSSound.beep()
        return false
    }

    @discardableResult
    internal func moveFocused(_ direction: Direction) -> Bool {
        guard activeMode == .flow, permissions.accessibilityTrusted,
              let focusedID = registry.focusedWindowID
        else {
            NSSound.beep()
            return false
        }
        let displays = Displays.current()
        guard let location = locate(focusedID, in: displays) else {
            NSSound.beep()
            return false
        }
        var tree = location.tree
        let config = configuration(for: location.display)
        let area = SnapEngine.availableRect(for: location.display, configuration: config)
        guard tree.move(focusedID, direction: direction, in: area, innerGap: config.innerGap,
                        minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
        else {
            NSSound.beep()
            return false
        }
        flowLayouts[location.display.id] = tree
        reconcileFlow(force: true)
        registry.focus(focusedID)
        log.notice("Flow: moved window \(direction.rawValue, privacy: .public)")
        return true
    }

    @discardableResult
    func toggleFloat() -> Bool {
        guard activeMode == .flow, permissions.accessibilityTrusted,
              let focusedID = registry.focusedWindowID, let record = registry.window(focusedID)
        else {
            NSSound.beep()
            return false
        }
        let displays = Displays.current()
        guard let display = Displays.display(containing: record.frame, in: displays) else { return false }
        let config = configuration(for: display)
        let area = SnapEngine.availableRect(for: display, configuration: config)
        if var tree = flowLayouts[display.id], tree.contains(focusedID) {
            let neighbor = tree.focusNeighbor(of: focusedID, direction: .right, in: area, innerGap: config.innerGap,
                                              minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
                ?? tree.focusNeighbor(of: focusedID, direction: .down, in: area, innerGap: config.innerGap,
                                      minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
                ?? tree.focusNeighbor(of: focusedID, direction: .left, in: area, innerGap: config.innerGap,
                                      minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
                ?? tree.focusNeighbor(of: focusedID, direction: .up, in: area, innerGap: config.innerGap,
                                      minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
                ?? tree.windows.last(where: { $0 != focusedID })
            floatingWindows.insert(focusedID)
            tree.remove(focusedID)
            flowLayouts[display.id] = tree
            // Remember a neighbour as the return anchor so floating back splits next to where it left.
            lastFocusedFlowWindow = neighbor
            reconcileFlow(force: true)
            registry.focus(focusedID)
            log.notice("Flow: floated window; \(tree.windows.count) remain tiled")
            return true
        }
        floatingWindows.remove(focusedID)
        var tree = flowLayouts[display.id] ?? LayoutTree()
        let target = lastFocusedFlowWindow.flatMap { tree.contains($0) ? $0 : nil } ?? tree.windows.last
        tree.insert(focusedID, targeting: target, orientation: nil,
                    in: area, innerGap: config.innerGap,
                    minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
        flowLayouts[display.id] = tree
        lastFocusedFlowWindow = focusedID
        reconcileFlow(force: true)
        registry.focus(focusedID)
        log.notice("Flow: returned window to tiling; \(tree.windows.count) tiled")
        return true
    }

    @discardableResult
    func toggleOrientation() -> Bool {
        guard activeMode == .flow, permissions.accessibilityTrusted,
              let focusedID = registry.focusedWindowID
        else {
            NSSound.beep()
            return false
        }
        let displays = Displays.current()
        guard var location = locate(focusedID, in: displays) else {
            NSSound.beep()
            return false
        }
        let config = configuration(for: location.display)
        let area = SnapEngine.availableRect(for: location.display, configuration: config)
        let current = location.tree.orientation(around: focusedID) ?? .columns
        let target = current.perpendicular
        guard location.tree.canSetOrientation(around: focusedID, to: target, in: area, innerGap: config.innerGap,
                                              minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
        else {
            log.notice("Flow: refused orientation toggle — windows would fall below the minimum size")
            NSSound.beep()
            return false
        }
        guard location.tree.setOrientation(around: focusedID, to: target) else {
            NSSound.beep()
            return false
        }
        flowLayouts[location.display.id] = location.tree
        reconcileFlow(force: true)
        log.notice("Flow: toggled split orientation to \(target.rawValue, privacy: .public)")
        return true
    }

    @discardableResult
    func balance() -> Bool {
        guard activeMode == .flow, permissions.accessibilityTrusted else {
            NSSound.beep()
            return false
        }
        for id in Array(flowLayouts.keys) {
            flowLayouts[id]?.balance()
        }
        reconcileFlow(force: true)
        log.notice("Flow: balanced windows")
        return true
    }

    @discardableResult
    func rotate(clockwise: Bool) -> Bool {
        guard activeMode == .flow, permissions.accessibilityTrusted else {
            NSSound.beep()
            return false
        }
        let displays = Displays.current()
        if let focusedID = registry.focusedWindowID, let location = locate(focusedID, in: displays),
           var tree = flowLayouts[location.display.id]
        {
            tree.rotate(clockwise: clockwise)
            flowLayouts[location.display.id] = tree
        } else if let primary = displays.first(where: \.isPrimary), var tree = flowLayouts[primary.id] {
            tree.rotate(clockwise: clockwise)
            flowLayouts[primary.id] = tree
        } else {
            NSSound.beep()
            return false
        }
        reconcileFlow(force: true)
        log.notice("Flow: rotated \(clockwise ? "cw" : "ccw", privacy: .public)")
        return true
    }

    @discardableResult
    func flipAroundFocused() -> Bool {
        guard activeMode == .flow, permissions.accessibilityTrusted,
              let focusedID = registry.focusedWindowID
        else {
            NSSound.beep()
            return false
        }
        let displays = Displays.current()
        guard var location = locate(focusedID, in: displays), location.tree.flip(around: focusedID) else {
            NSSound.beep()
            return false
        }
        flowLayouts[location.display.id] = location.tree
        reconcileFlow(force: true)
        log.notice("Flow: flipped around focused window")
        return true
    }
}
