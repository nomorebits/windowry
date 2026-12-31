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
    // MARK: - Tab Grouping actions

    internal struct TabGroupSnapshot {
        let key: String
        let frame: Rect
        let group: TabGroup
        let members: [WindowRegistry.WindowRecord]
    }

    internal func tabGroupSnapshots() -> [TabGroupSnapshot] {
        if activeMode == .snap {
            return snapGroups.compactMap { group in
                guard let id = group.active, let record = registry.window(id), record.isOnScreen else { return nil }
                return TabGroupSnapshot(
                    key: group.members.map(\.uuidString).sorted().joined(separator: "|"),
                    frame: Rect(record.frame),
                    group: group,
                    members: group.members.compactMap { registry.window($0) }
                )
            }
        }
        let displays = Displays.current()

        var snapshots: [TabGroupSnapshot] = []
        for display in displays {
            let config = configuration(for: display)
            guard let tree = flowLayouts[display.id] else { continue }
            let area = SnapEngine.availableRect(for: display, configuration: config)
            for slot in tree.slots(in: area, innerGap: config.innerGap,
                                   minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
            {
                guard case let .tabs(group) = slot.content, group.members.count >= 2 else { continue }
                let key = group.members.map(\.uuidString).sorted().joined(separator: "|")
                let members = group.members.compactMap { registry.window($0) }
                snapshots.append(TabGroupSnapshot(key: key, frame: slot.frame, group: group, members: members))
            }
        }
        return snapshots
    }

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

    /// Lightweight description of a window that can be merged into a tab group.
    struct TabCandidate: Identifiable, Sendable {
        public let id: UUID
        public let appName: String
        public let title: String
        public var displayTitle: String { title.isEmpty ? appName : title }
    }

    /// Windows on the same display that can be merged with the focused window into tabs.
    func tabGroupingCandidates() -> [TabCandidate] {
        if activeMode == .snap, let id = registry.focusedWindowID, let record = registry.window(id), canManipulate(record) {
            return registry.windows
                .filter {
                    $0.id != id && canManipulate($0) && Displays.display(containing: $0.frame)?.id == Displays.display(containing: record.frame)?.id
                }
                .map { TabCandidate(
                    id: $0.id,
                    appName: $0.appName,
                    title: $0.title
                ) }
        }
        guard activeMode == .flow, permissions.accessibilityTrusted,
              let focused = registry.focusedWindowID, let location = locate(focused, in: Displays.current()) else { return [] }
        return location.tree.windows.compactMap { registry.window($0) }.filter { $0.id != focused }.map {
            TabCandidate(id: $0.id, appName: $0.appName, title: $0.title)
        }
    }

    /// Groups the focused window with another eligible window (menu action).
    @discardableResult
    func groupFocusedWindow(with other: UUID) -> Bool {
        guard let focused = registry.focusedWindowID else { return false }
        return groupWindows([focused, other], active: focused)
    }

    @discardableResult
    func groupWindows(_ ids: [UUID], active: UUID? = nil) -> Bool {
        if activeMode == .snap {
            guard let first = ids.first, let record = registry.window(first), let display = Displays.display(containing: record.frame),
                  Set(ids).count >= 2, ids.allSatisfy({ id in
                      guard let item = registry.window(id) else { return false }
                      return canManipulate(item) && Displays.display(containing: item.frame)?.id == display.id
                  }) else { return false }
            let merged = snapGroups.filter { !Set(ids).isDisjoint(with: $0.members) }
            snapGroups.removeAll { !Set(ids).isDisjoint(with: $0.members) }
            let group = TabGroup.merging(ids, with: merged, active: active ?? first)
            snapGroups.append(group)
            for id in group.members where id != first { place(record.frame, for: id, synchronizeGroup: false) }
            registry.focus(group.active ?? first)
            updateTabBars()
            return true
        }
        guard activeMode == .flow, permissions.accessibilityTrusted, ids.count >= 2 else { return false }
        let displays = Displays.current()
        guard let firstLocation = ids.compactMap({ locate($0, in: displays) }).first else { return false }
        let display = firstLocation.display
        var tree = flowLayouts[display.id] ?? firstLocation.tree
        // A Flow group occupies a single display tree.
        guard ids.allSatisfy({ tree.contains($0) }) else {
            log.error("Tab grouping: all windows must currently be tiled on the same display")
            return false
        }
        guard tree.group(ids, active: active ?? ids.first) else { return false }
        flowLayouts[display.id] = tree
        lastFocusedFlowWindow = active ?? ids.first
        reconcileFlow(force: true)
        if let active = active ?? ids.first {
            registry.focus(active)
        }
        log.notice("Flow: grouped \(ids.count) windows into tabs")
        return true
    }

    @discardableResult
    func activateTab(_ window: UUID) -> Bool {
        if activeMode == .snap, permissions.accessibilityTrusted,
           let i = snapGroups
               .firstIndex(where: { $0.members.contains(window) })
        {
            let previous = snapGroups[i].active.flatMap { registry.window($0)?.frame }
            let sameFrame = previous != nil && previous == registry.window(window)?.frame
            snapGroups[i].active = window
            registry.focus(window, switchingTab: true)
            if !sameFrame || tabBars?.select(window, in: snapGroups[i]) != true { updateTabBars() }
            return true
        }
        guard activeMode == .flow, permissions.accessibilityTrusted else { return false }
        let displays = Displays.current()
        guard let location = locate(window, in: displays), location.tree.tabGroup(containing: window) != nil else { return false }
        var tree = location.tree
        guard tree.setActiveTab(window) else { return false }
        flowLayouts[location.display.id] = tree
        // All tabs already occupy the same slot. Focusing raises the selected window.
        lastFocusedFlowWindow = window
        registry.focus(window, switchingTab: true)
        if let group = tree.tabGroup(containing: window), tabBars?.select(window, in: group) != true {
            updateTabBars()
        }
        log.notice("Flow: activated tab")
        return true
    }

    @discardableResult
    func reorderTabs(containing window: UUID, order: [UUID]) -> Bool {
        if activeMode == .snap, permissions.accessibilityTrusted,
           let i = snapGroups
               .firstIndex(where: { $0.members.contains(window) })
        { guard Set(order) == Set(snapGroups[i].members),
                order.count == snapGroups[i].members.count
            else { return false }
            snapGroups[i].members = order
            updateTabBars()
            return true
        }
        guard activeMode == .flow, permissions.accessibilityTrusted else { return false }
        let displays = Displays.current()
        guard let location = locate(window, in: displays) else { return false }
        var tree = location.tree
        guard tree.reorderTabs(containing: window, order: order) else { return false }
        flowLayouts[location.display.id] = tree
        reconcileFlow(force: false)
        log.notice("Flow: reordered tabs")
        return true
    }

    @discardableResult
    func splitTabOut(_ window: UUID) -> Bool {
        splitTabOut(window, dropPoint: nil)
    }

    @discardableResult
    internal func splitTabOut(_ window: UUID, dropPoint: CGPoint?) -> Bool {
        if activeMode == .snap, permissions.accessibilityTrusted,
           let i = snapGroups
               .firstIndex(where: { $0.members.contains(window) })
        {
            snapGroups[i].members.removeAll { $0 == window }
            snapGroups[i].normalize()
            snapGroups.removeAll { $0.members.count < 2 }
            if let dropPoint, let frame = registry.window(window)?.frame {
                let target = CGRect(x: dropPoint.x - frame.width / 2,
                                    y: Displays.primaryHeight() - dropPoint.y - UISpace.group,
                                    width: frame.width, height: frame.height)
                place(target, for: window)
            }
            registry.focus(window)
            updateTabBars()
            return true
        }
        guard activeMode == .flow, permissions.accessibilityTrusted else { return false }
        let displays = Displays.current()
        guard let location = locate(window, in: displays) else { return false }
        var tree = location.tree
        guard tree.splitOutTab(window) else { return false }
        flowLayouts[location.display.id] = tree
        reconcileFlow(force: true)
        registry.focus(window)
        log.notice("Flow: split tab out into its own pane")
        return true
    }

    /// Splits the focused window out of its tab group (menu action). Returns false when it is not in a multi-window group.
    @discardableResult
    func splitFocusedTabOut() -> Bool {
        guard let focused = registry.focusedWindowID else { return false }
        return splitTabOut(focused)
    }

    /// Closes a window that belongs to a tab group, activating its next tab first when it is the active one.
    @discardableResult
    func closeTabWindow(_ window: UUID) -> Bool {
        guard let record = registry.window(window) else { return false }
        let displays = Displays.current()
        var nextActive: UUID?
        if let location = locate(window, in: displays), let group = location.tree.tabGroup(containing: window),
           group.active == window, group.members.count > 1,
           let index = group.members.firstIndex(of: window)
        {
            let next = group.members[(index + 1) % group.members.count]
            if next != window {
                var tree = location.tree
                if tree.setActiveTab(next) {
                    flowLayouts[location.display.id] = tree
                    nextActive = next
                }
            }
        }
        let result = AXUI.pressCloseButton(of: record.element)
        if let nextActive {
            registry.focus(nextActive)
        }
        return result
    }

    internal func syncTabs() {
        guard activeMode == .snap, !isApplyingRecipe, !isUserDraggingWindow, !snapGroups.isEmpty else { return }
        for i in snapGroups.indices {
            var group = snapGroups[i]
            group.members = group.members.filter { id in
                guard let item = registry.window(id) else { return false }
                return !isExcluded(item)
            }
            group.normalize()
            if let id = registry.focusedWindowID, group.members.contains(id) {
                group.active = id
                if let frame = registry.window(id)?.frame, syncedFrames[id] != frame, placementChecks[id] == nil {
                    syncedFrames[id] = frame
                    for member in group.members where member != id {
                        if let item = registry.window(member), canManipulate(item), item.frame != frame, placementChecks[member] == nil {
                            place(frame, for: member, synchronizeGroup: false)
                        }
                    }
                }
            }
            snapGroups[i] = group
        }
        snapGroups.removeAll { $0.members.count < 2 }
        syncedFrames = syncedFrames.filter { registry.window($0.key) != nil }
    }
}
