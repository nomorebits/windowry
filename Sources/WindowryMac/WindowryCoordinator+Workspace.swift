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
    // MARK: - Registry events & Auto Flow reconciliation

    private func activateTabIfMember(_ window: UUID) -> Bool {
        for id in Array(flowLayouts.keys) {
            guard var tree = flowLayouts[id], let group = tree.tabGroup(containing: window), group.active != window else { continue }
            _ = tree.setActiveTab(window)
            flowLayouts[id] = tree
            activatedTabIDs.insert(window)
            return true
        }
        return false
    }

    func notifyWorkspace() {
        guard notificationTask == nil else { return }
        notificationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.notificationTask = nil
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("app.windowry.workspace.changed"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    func registryDidChange() {
        notifyWorkspace()
        snapSuggestions?.registryChanged()
        guard started, permissions.accessibilityTrusted else { return }
        if let focused = registry.focusedWindowID,
           flowLayouts.values.contains(where: { $0.contains(focused) })
        {
            if activateTabIfMember(focused) {
                log.notice("Flow: focused window is an inactive tab; activated its tab")
            }
            lastFocusedFlowWindow = focused
        }
        if activeMode == .flow {
            reconcileFlow(force: false)
        } else {
            syncTabs()
            updateTabBars()
            rememberFrames()
        }
        let liveIDs = Set(registry.windows.map(\.id))
        if !acceptedFlowFrames.isEmpty { acceptedFlowFrames = acceptedFlowFrames.filter { liveIDs.contains($0.key) } }
        if !maximizedFrames.isEmpty {
            maximizedFrames = maximizedFrames.filter { liveIDs.contains($0.key) }
        }
        if !maximizedFlowTiled.isEmpty {
            maximizedFlowTiled.formIntersection(liveIDs)
        }
        dockPreview?.registryDidChange(records: registry.windows)
    }

    var focusedRecord: WindowRegistry.WindowRecord? {
        registry.focusedWindowID.flatMap { registry.window($0) }
    }

    func isExcluded(_ record: WindowRegistry.WindowRecord) -> Bool {
        exclusionEngine.isExcluded(bundleIdentifier: record.bundleIdentifier, title: record.title)
    }

    /// Whether the window is matched by an exclusion rule (layout management must ignore it).
    public func isExcludedForLayout(_ id: UUID) -> Bool {
        guard let record = registry.window(id) else { return false }
        return isExcluded(record)
    }

    /// Whether overviews (Window Switcher, Dock Preview) should omit this window.
    func isHiddenFromOverviews(_ record: WindowRegistry.WindowRecord) -> Bool {
        preferences.hideExcludedFromOverviews && isExcluded(record)
    }

    /// Live exclusion preview for Settings/CLI: matches among the current window catalogue.
    public func exclusionMatchCount(for rule: ExclusionRule) -> Int {
        let candidates = registry.windows.map { ExclusionCandidate(bundleIdentifier: $0.bundleIdentifier, title: $0.title) }
        return WindowExclusionEngine.previewCount(for: rule, among: candidates)
    }

    func ownerDisplayID(for frame: CGRect, among displays: [DisplayInfo]) -> UInt32? {
        let target = Rect(frame)
        var owner: UInt32?
        var largestArea = 0.0
        for display in displays {
            let area = display.frame.intersectionArea(with: target)
            if area > largestArea {
                largestArea = area
                owner = display.id
            }
        }
        return owner
    }

    func eligibleWindows(on display: DisplayInfo, displays: [DisplayInfo]) -> [WindowRegistry.WindowRecord] {
        registry.windows.filter { record in
            guard !record.isMinimized, !floatingWindows.contains(record.id), !isExcluded(record) else { return false }
            return ownerDisplayID(for: record.frame, among: displays) == display.id
        }
    }

    func configuration(for display: DisplayInfo? = nil, window: UUID? = nil) -> SnapConfiguration {
        let profile = display.flatMap { profileFor($0) }
        let rule = window.flatMap { registry.window($0) }.flatMap { ruleFor($0) }
        return SnapConfiguration(
            innerGap: profile?.gap ?? max(0, preferences.innerGap),
            outerGap: profile?.margin ?? max(0, preferences.outerGap),
            minimumWidth: max(preferences.minimumWidth, Double(rule?.minimumWidth ?? 0)),
            minimumHeight: max(preferences.minimumHeight, Double(rule?.minimumHeight ?? 0))
        )
    }

    /// Input helpers used by drag-to-edge snapping and the local control server.
    var focusedWindowIDForInput: UUID? { registry.focusedWindowID }

    func frameForWindow(_ id: UUID) -> CGRect? {
        registry.window(id)?.frame
    }

    func liveFrameForWindow(_ id: UUID) -> CGRect? {
        registry.liveFrame(id)
    }

    /// While the user holds the mouse button, Auto Flow pauses reconciliation so dragging is never fought.
    func userDragStateChanged(isDown: Bool) {
        isUserDraggingWindow = isDown
        guard !isDown else { return }
        syncTabs()
        updateTabBars()
        rememberFrames()
        if activeMode == .flow, permissions.accessibilityTrusted {
            reconcileFlow(force: false)
        }
    }

    /// Reconciles every display's BSP tree with the live windows, then writes only changed frames.
    func reconcileFlow(force: Bool) {
        guard activeMode == .flow, permissions.accessibilityTrusted, !isUserDraggingWindow, !isApplyingRecipe else { return }
        let displays = Displays.current()
        guard !displays.isEmpty else { return }
        let validDisplayIDs = Set(displays.map(\.id))
        flowLayouts = flowLayouts.filter { validDisplayIDs.contains($0.key) && !$0.value.isEmpty }

        var windowsByDisplay: [UInt32: [WindowRegistry.WindowRecord]] = [:]
        for record in registry.windows where !record.isMinimized && !floatingWindows.contains(record.id) && !isExcluded(record) {
            if let owner = ownerDisplayID(for: record.frame, among: displays) {
                windowsByDisplay[owner, default: []].append(record)
            }
        }

        var total = 0
        var written = 0
        var added = 0
        var removed = 0

        for display in displays {
            guard profileFor(display)?.autoTile != false else { flowLayouts[display.id] = nil; continue }
            let config = configuration(for: display)
            let eligible = windowsByDisplay[display.id] ?? []
            let eligibleIDs = Set(eligible.map(\.id))
            let area = SnapEngine.availableRect(for: display, configuration: config)
            var tree = flowLayouts[display.id] ?? LayoutTree()
            let beforeCount = tree.windows.count
            tree.removeAll(notIn: eligibleIDs)
            let removedHere = beforeCount - tree.windows.count
            removed += removedHere
            let existing = Set(tree.windows)
            let newcomers = eligible.filter { !existing.contains($0.id) }
            added += newcomers.count

            if tree.isEmpty, !newcomers.isEmpty {
                let ordered = newcomers.sorted { lhs, rhs in
                    if abs(lhs.frame.minX - rhs.frame.minX) > 1 {
                        return lhs.frame.minX < rhs.frame.minX
                    }
                    return lhs.frame.minY < rhs.frame.minY
                }
                tree = LayoutTree(balancedWindows: ordered.map(\.id)) ?? LayoutTree()
            } else if !newcomers.isEmpty {
                var target = lastFocusedFlowWindow.flatMap { tree.contains($0) ? $0 : nil } ?? tree.windows.last
                for record in newcomers {
                    tree.insert(record.id, targeting: target, orientation: nil,
                                in: area, innerGap: config.innerGap,
                                minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
                    target = record.id
                }
            }

            guard !tree.isEmpty else {
                flowLayouts.removeValue(forKey: display.id)
                continue
            }
            flowLayouts[display.id] = tree
            let slots = tree.slots(in: area, innerGap: config.innerGap,
                                   minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
            for slot in slots {
                switch slot.content {
                case let .leaf(id):
                    total += 1
                    if applyFlowFrame(to: id, rect: slot.frame, force: force) { written += 1 }
                case let .tabs(group):
                    for member in group.members {
                        total += 1
                        if applyFlowFrame(to: member, rect: slot.frame, force: force) { written += 1 }
                    }
                    if let active = group.active, force || added > 0 || removed > 0 || activatedTabIDs.contains(active) {
                        _ = registry.raise(active)
                    }
                }
            }
        }

        activatedTabIDs.removeAll()
        if let last = lastFocusedFlowWindow, !flowLayouts.values.contains(where: { $0.contains(last) }) {
            lastFocusedFlowWindow = nil
        }
        if managedFlowWindowCount != total {
            managedFlowWindowCount = total
        }
        if force || written > 0 || added > 0 || removed > 0 {
            log.notice("Flow reconcile: managed=\(total) written=\(written) added=\(added) removed=\(removed) forced=\(force)")
        }
        updateTabBars()
    }

    private func applyFlowFrame(to id: UUID, rect: Rect, force: Bool) -> Bool {
        guard let record = registry.window(id), !record.isMinimized else { return false }
        if force || !Rect(record.frame).isApproximatelyEqual(to: rect) {
            if !force, let known = acceptedFlowFrames[id], known.requested == rect.cgRect, known.actual == record.frame { return false }
            return place(rect.cgRect, for: id, flow: true)
        }
        return false
    }

    func updateTabBars() {
        if activeMode == .snap, permissions.accessibilityTrusted {
            tabBars?.update(tabGroupSnapshots().filter { $0.group.active == registry.focusedWindowID }.map { TabBarOverlayInfo(
                key: $0.key,
                frame: $0.frame,
                group: $0.group
            ) })
            return
        }
        guard activeMode == .flow, permissions.accessibilityTrusted, let tabBars else {
            tabBars?.update([])
            return
        }
        let displays = Displays.current()

        var infos: [TabBarOverlayInfo] = []
        for display in displays {
            let config = configuration(for: display)
            guard let tree = flowLayouts[display.id] else { continue }
            let area = SnapEngine.availableRect(for: display, configuration: config)
            let slots = tree.slots(in: area, innerGap: config.innerGap,
                                   minimumWidth: config.minimumWidth, minimumHeight: config.minimumHeight)
            for slot in slots {
                if case let .tabs(group) = slot.content, group.members.count >= 2 {
                    let key = group.members.map(\.uuidString).sorted().joined(separator: "|")
                    infos.append(TabBarOverlayInfo(key: key, frame: slot.frame, group: group))
                }
            }
        }
        tabBars.update(infos)
    }

    func locate(_ window: UUID, in displays: [DisplayInfo]) -> (display: DisplayInfo, tree: LayoutTree)? {
        for display in displays {
            if let tree = flowLayouts[display.id], tree.contains(window) {
                return (display, tree)
            }
        }
        return nil
    }
}
