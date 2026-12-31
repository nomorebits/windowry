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
    func profileFor(_ display: DisplayInfo) -> DisplayProfile? {
        guard let key = monitors.first(where: { $0.display.id == display.id })?.id else { return nil }
        return preferences.workspace.profiles[key]
    }

    func rememberFrames() {
        guard activeMode == .snap, preferences.workspace.restoreDisplays, reconnectTask == nil, monitors.count > 1, !isUserDraggingWindow,
              Set(Displays.current().map(\.id)) == Set(monitors.map(\.display.id)) else { return }
        let displays = monitors.map(\.display)
        for item in registry.windows where item.isOnScreen && !isExcluded(item) && recovery.detached[item.id] == nil {
            guard let id = ownerDisplayID(for: item.frame, among: displays),
                  let monitor = monitors.first(where: { $0.display.id == id }) else { continue }
            recovery.current[item.id] = .init(
                key: monitor.id,
                normalized: NormalizedRect(clamping: Rect(item.frame), in: monitor.display.visibleFrame)
            )
        }
        recovery.current = recovery.current.filter { registry.window($0.key) != nil }
    }

    func refreshDisplays() {
        reconnectTask = nil
        monitors = Displays.current().map { Monitor(id: Monitor.key($0.id), display: $0) }
        guard !monitors.isEmpty else { return }
        if activeMode == .flow { reconcileFlow(force: true); return }
        guard activeMode == .snap, preferences.workspace.restoreDisplays, permissions.accessibilityTrusted else { return }
        let returning = recovery.changes(connected: Set(monitors.map(\.id)), live: Set(registry.windows.map(\.id)))
        guard !returning.isEmpty else { rememberFrames(); return }
        restoreDisplayTask?.cancel()
        restoreDisplayTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for attempt in 0 ..< 3 {
                guard !Task.isCancelled, activeMode == .snap, preferences.workspace.restoreDisplays,
                      permissions.accessibilityTrusted else { return }
                var requested: [UUID: (target: CGRect, area: WindowArea)] = [:]
                for (id, previous) in returning where recovery.detached[id] != nil {
                    guard let dest = monitors.first(where: { $0.id == previous.key }),
                          let item = registry.window(id), canManipulate(item), !isUserDraggingWindow else { continue }
                    let target = previous.normalized.rect(in: dest.display.visibleFrame).cgRect
                    let area = WindowArea(display: dest.display, config: configuration(for: dest.display, window: id))
                    place(target, for: id, synchronizeGroup: false)
                    requested[id] = (target, area)
                }
                if !requested.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                }
                for (id, request) in requested {
                    let (target, area) = request
                    guard !isUserDraggingWindow, let frame = registry.measuredFrame(id),
                          area.visible.contains(frame),
                          Rect(frame).isApproximatelyEqual(to: Rect(area.fitted(area.requested(target), size: frame.size))) else { continue }
                    recovery.acknowledge(id)
                }
                if returning.keys.allSatisfy({ self.recovery.detached[$0] == nil }) { break }
                if attempt < 2 {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                }
            }
            rememberFrames()
        }
    }

    public func cycleDisplay(_ offset: Int, window: UUID? = nil) {
        guard monitors.count > 1, let id = window ?? registry.focusedWindowID, let item = registry.window(id),
              let i = monitors.firstIndex(where: { $0.display.id == Displays.display(containing: item.frame)?.id }) else { return }
        moveToDisplay(monitors[(i + offset % monitors.count + monitors.count) % monitors.count].id, window: id)
    }

    @discardableResult public func moveToDisplay(_ key: String, window: UUID? = nil) -> Bool {
        guard permissions.accessibilityTrusted, activeMode != .off, !isApplyingRecipe, let id = window ?? registry.focusedWindowID,
              let item = registry.window(id), let source = Displays.display(containing: item.frame),
              let dest = monitors.first(where: { $0.id == key })?.display, source.id != dest.id else { return false }
        let ids = tabGroupSnapshots().first { $0.group.members.contains(id) }?.group.members ?? [id]
        guard ids.allSatisfy({ member in
            guard let record = registry.window(member) else { return false }
            return record.isOnScreen && !isExcluded(record)
        }) else { return false }
        let target = NormalizedRect(clamping: Rect(item.frame), in: source.visibleFrame).rect(in: dest.visibleFrame).cgRect
        var success = true
        for member in ids where !place(target, for: member, synchronizeGroup: false) { success = false }
        if activeMode == .flow {
            registry.refresh()
            reconcileFlow(force: true)
            if ids.count > 1 { success = groupWindows(ids, active: id) && success }
        }
        return success
    }
}
