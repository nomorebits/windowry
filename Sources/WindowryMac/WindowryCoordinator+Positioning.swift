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
    func updateModifierDrag() {
        guard started, permissions.accessibilityTrusted, preferences.mode != .off, preferences.windowModifier != .off else {
            modifierDrag?.stop()
            modifierDrag = nil
            modifierUnavailable = false
            return
        }
        guard modifierDrag == nil else { return }
        let controller = ModifierDrag(coordinator: self)
        modifierUnavailable = !controller.start()
        if !modifierUnavailable { modifierDrag = controller }
    }

    func canManipulate(_ record: WindowRegistry.WindowRecord) -> Bool {
        permissions.accessibilityTrusted && activeMode != .off && !isApplyingRecipe && record.isOnScreen &&
            !isExcluded(record) &&
            (activeMode == .snap || floatingWindows.contains(record.id) || Displays.display(containing: record.frame).flatMap { profileFor($0) }?
                .autoTile == false)
    }

    func centerIfNeeded(_ record: WindowRegistry.WindowRecord) {
        if let rule = ruleFor(record) {
            if rule.action == .move {
                guard !isApplyingRecipe else { return }
                Task { @MainActor [weak self] in
                    guard let self, let current = registry.window(record.id), ruleFor(current) == rule else { return }
                    apply(rule, to: current)
                }
            } else { apply(rule, to: record) }
            return
        }
        guard activeMode == .snap, preferences.centerNewWindows, !isUserDraggingWindow, canManipulate(record),
              let display = Displays.display(containing: record.frame) else { return }
        let area = WindowArea(display: display, config: configuration(for: display))
        registry.move(record.id, to: area.centered(record.frame.size).origin)
    }

    public func unavailableEighths(for id: UUID) -> Set<SnapPreset> {
        guard let record = registry.window(id), let display = Displays.display(containing: record.frame) else {
            return Set(SnapPreset.eighths)
        }
        let config = configuration(for: display, window: id)
        guard AXUI.canResize(record.element) else { return Set(SnapPreset.eighths) }
        return Set(SnapPreset.eighths.filter {
            let slot = SnapEngine.rect(for: $0, in: display, configuration: config)
            return slot.width < config.minimumWidth || slot.height < config.minimumHeight
        })
    }

    /// Narrow slots must never expand into their neighbours.
    func placeEighth(_ target: CGRect, for id: UUID, on display: DisplayInfo, warn: Bool) -> Bool {
        guard let record = registry.window(id) else { return false }
        let config = configuration(for: display, window: id)
        let fitsMinimum = target.width >= config.minimumWidth && target.height >= config.minimumHeight
        let original = registry.measuredFrame(id) ?? record.frame
        let canResize = AXUI.canResize(record.element)
        if fitsMinimum, canResize {
            placementChecks.removeValue(forKey: id)?.cancel()
            acceptedFlowFrames[id] = nil
            if registry.setFrame(target, for: id),
               let actual = registry.measuredFrame(id), !actual.isEmpty, target.insetBy(dx: -1, dy: -1).contains(actual)
            {
                verifyEighth(id, target: target, original: original, warn: warn)
                completedMove(id, frame: actual)
                return true
            }
            registry.setFrame(original, for: id)
        }
        if warn {
            let alert = NSAlert()
            alert.messageText = "Window won’t fit in this eighth"
            alert.informativeText = fitsMinimum
                ? "The app didn’t accept the size. Choose a larger snap preset."
                : "The slot is smaller than Windowry’s minimum window size. Choose a larger snap preset or adjust the minimum in Settings."
            alert.runModal()
        }
        return false
    }

    /// Some apps acknowledge the write before enforcing their minimum size.
    private func verifyEighth(_ id: UUID, target: CGRect, original: CGRect, warn: Bool) {
        placementChecks[id] = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            guard let self else { return }
            placementChecks[id] = nil
            guard permissions.accessibilityTrusted, !isUserDraggingWindow,
                  let record = registry.window(id), record.isOnScreen, !isExcluded(record),
                  let actual = registry.measuredFrame(id), !actual.isEmpty,
                  !target.insetBy(dx: -1, dy: -1).contains(actual),
                  actual.width > target.width + 1 || actual.height > target.height + 1 else { return }
            if registry.setFrame(original, for: id) { completedMove(id, frame: original) }
            if warn {
                dismissSnapSuggestions()
                let alert = NSAlert()
                alert.messageText = "Window won’t fit in this eighth"
                alert.informativeText = "The app requires a larger window. Choose a larger snap preset."
                alert.runModal()
            }
        }
    }

    /// Verify once after the client has processed the resize. A newer placement supersedes the old one.
    @discardableResult
    func place(_ target: CGRect, for id: UUID, flow: Bool = false) -> Bool {
        guard let display = Displays.display(containing: target) else { return false }
        let area = WindowArea(display: display, config: configuration(for: display, window: id))
        let requested = area.requested(target)
        placementChecks.removeValue(forKey: id)?.cancel()
        acceptedFlowFrames[id] = nil
        let written = registry.setFrame(requested, for: id)
        if !written, let actual = registry.measuredFrame(id), !actual.isEmpty {
            // Fixed-size utilities may reject AXSize but still accept AXPosition.
            let fitted = area.fitted(requested, size: actual.size)
            guard registry.move(id, to: fitted.origin) else { return false }
            if !flow { completedMove(id, frame: fitted) }
            return true
        }
        placementChecks[id] = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self else { return }
            placementChecks[id] = nil
            guard permissions.accessibilityTrusted, !isUserDraggingWindow,
                  let record = registry.window(id), record.isOnScreen, !isExcluded(record),
                  var frame = registry.measuredFrame(id), !frame.isEmpty else { return }
            let fitted = area.fitted(requested, size: frame.size)
            if frame.origin != fitted.origin, !area.usable.contains(frame) {
                registry.move(id, to: fitted.origin)
                frame = registry.measuredFrame(id) ?? frame
            }
            if flow {
                acceptedFlowFrames[id] = (target, frame)
            } else if activeMode == .snap {
                completedMove(id, frame: frame)
            }
        }
        return written
    }

    private func completedMove(_ id: UUID, frame: CGRect) {
        guard activeMode == .snap, !isApplyingRecipe else { return }
        if monitors.count > 1, preferences.workspace.restoreDisplays, reconnectTask == nil,
           let display = Displays.display(containing: frame), let monitor = monitors.first(where: { $0.display.id == display.id })
        {
            recovery.current[id] = .init(key: monitor.id, normalized: NormalizedRect(clamping: Rect(frame), in: display.visibleFrame))
        }

        notifyWorkspace()
    }

    func finishFloatingDrag(id: UUID, frame: CGRect) {
        placementChecks.removeValue(forKey: id)?.cancel()
        defer { completedMove(id, frame: registry.window(id)?.frame ?? frame) }
        let boundary = preferences.windowBoundary
        guard boundary != .free, let record = registry.window(id), canManipulate(record),
              let display = Displays.display(containing: frame) else { return }
        let area = WindowArea(display: display, config: configuration(for: display, window: id), boundary: boundary)
        let target = area.fitted(frame, size: frame.size)
        if frame.width > area.visible.width || frame.height > area.visible.height {
            place(frame, for: id)
        } else if target.origin != frame.origin {
            registry.move(id, to: target.origin)
        }
    }
}
