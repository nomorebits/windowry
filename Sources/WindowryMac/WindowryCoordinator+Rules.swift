// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import WindowryKit

extension WindowryCoordinator {
    /// Checks matching, precedence and known placement constraints without writing any AX attributes.
    public func testWindowRule(_ rule: PlacementRule, on id: UUID) -> String {
        guard rule.enabled else { return "This rule is disabled." }
        guard rule.valid else { return "Complete the rule before testing." }
        guard let record = registry.window(id) else { return "This window is no longer open." }
        guard !record.isMinimized else { return "Restore the window before testing this rule." }
        guard !isExcluded(record) else { return "An exclusion takes priority for this window." }
        guard rule.matches(record.bundleIdentifier, record.title) else { return "This rule does not match the selected window." }
        let earlier = preferences.workspace.rules.prefix { $0.id != rule.id }
        if earlier.contains(where: { $0.action != .group && $0.matches(record.bundleIdentifier, record.title) }) {
            return "An earlier enabled rule takes priority for this window."
        }
        guard activeMode != .off else { return "Matched. Window rules are paused in Off mode." }
        guard let display = Displays.display(containing: record.frame) else { return "Matched, but the window has no available display." }
        var config = configuration(for: display)
        config.minimumWidth = max(config.minimumWidth, Double(rule.minimumWidth))
        config.minimumHeight = max(config.minimumHeight, Double(rule.minimumHeight))
        let area = WindowArea(display: display, config: config)
        let target: CGRect
        let destination: String
        switch rule.action {
        case .group: return "Matched. Tab grouping is currently unavailable."
        case .float, .tile:
            return activeMode == .flow ? "Matched. The window would use \(rule.action.rawValue.lowercased()) behavior in Auto Flow."
                : "Matched. This action applies in Auto Flow."
        case .move:
            guard let monitor = monitors.first(where: { $0.id == rule.destination }) else {
                return "Matched, but the destination display is disconnected."
            }
            guard monitor.display.id != display.id else { return "Matched. The window is already on the destination display." }
            destination = monitor.display.name
            let relative = NormalizedRect(clamping: Rect(record.frame), in: display.visibleFrame)
            var destinationConfig = configuration(for: monitor.display)
            destinationConfig.minimumWidth = config.minimumWidth
            destinationConfig.minimumHeight = config.minimumHeight
            let destinationArea = WindowArea(display: monitor.display, config: destinationConfig)
            target = destinationArea.requested(relative.rect(in: monitor.display.visibleFrame).cgRect)
        case .center:
            destination = display.name
            target = area.requested(area.centered(record.frame.size))
        case .size:
            destination = display.name
            target = area.requested(area.centered(CGSize(width: rule.width, height: rule.height)))
        case .position:
            destination = display.name
            let slot = SnapEngine.rect(for: rule.preset, in: display, configuration: config)
            if rule.preset.eighthIndex != nil {
                guard slot.width >= config.minimumWidth, slot.height >= config.minimumHeight else {
                    return "Matched, but the eighth is smaller than the configured minimum."
                }
                guard AXUI.canResize(record.element) else { return "Matched, but this window does not support resizing." }
                target = slot.cgRect
            } else {
                target = area.requested(slot.cgRect)
            }
        }
        if target.size != record.frame.size, !AXUI.canResize(record.element) {
            return "Matched on \(destination). This window has a fixed size. Only its position can change."
        }
        return "Matched on \(destination). Target \(Int(target.width)) × \(Int(target.height)) pt at (\(Int(target.minX)), \(Int(target.minY))). The app may enforce its own size limits."
    }

    func ruleFor(_ item: WindowRegistry.WindowRecord) -> PlacementRule? {
        preferences.workspace.rules.first { $0.action != .group && $0.matches(item.bundleIdentifier, item.title) }
    }

    func apply(_ rule: PlacementRule, to item: WindowRegistry.WindowRecord) {
        guard activeMode != .off, !isApplyingRecipe, !isUserDraggingWindow, permissions.accessibilityTrusted, !isExcluded(item),
              let display = Displays.display(containing: item.frame) else { return }
        let id = item.id
        let config = configuration(for: display, window: id)
        let area = WindowArea(display: display, config: config)
        if rule.action == .position, rule.preset.eighthIndex != nil {
            let target = SnapEngine.rect(for: rule.preset, in: display, configuration: config)
            if placeEighth(target.cgRect, for: id, on: display, warn: false), activeMode == .flow {
                floatingWindows.insert(id)
            }
            return
        }
        if activeMode == .flow, rule.action != .tile, rule.action != .group, rule.action != .move { floatingWindows.insert(id) }
        switch rule.action {
        case .float: break
        case .tile: floatingWindows.remove(id)
        case .center: place(area.centered(item.frame.size), for: id)
        case .size: place(area.centered(CGSize(width: rule.width, height: rule.height)), for: id)
        case .position: place(SnapEngine.rect(for: rule.preset, in: display, configuration: config).cgRect, for: id)
        case .move: moveToDisplay(rule.destination, window: id)
        case .group: break
        }
    }
}

public extension WindowryCoordinator {
    struct ExclusionSeed: Identifiable, Sendable {
        public let id: UUID
        public let bundleIdentifier: String
        public let appName: String
        public let title: String
    }

    /// Open windows offered as seeds for an exclusion rule in Settings.
    func exclusionSeeds() -> [ExclusionSeed] {
        registry.windowsInMRUOrder.map {
            ExclusionSeed(id: $0.id, bundleIdentifier: $0.bundleIdentifier, appName: $0.appName, title: $0.title)
        }
    }
}
