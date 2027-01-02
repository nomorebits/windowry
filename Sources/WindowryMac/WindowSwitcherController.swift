// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import OSLog
import QuartzCore
import SwiftUI
import WindowryKit

/// Borderless panel that can become key so the vertical switcher's search field receives typing.
final class SwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the window-switcher session: ⌘Tab / ⌘` event tap, overlay panel, thumbnails and commit actions.
@MainActor
final class WindowSwitcherController: NSObject, ObservableObject, NSWindowDelegate {
    private let interaction = PreviewInteraction()
    private let preferences: Preferences
    private weak var coordinator: WindowryCoordinator?
    private let eventTap = SwitcherEventTap()
    private let thumbnailService: WindowThumbnailService
    private let model = WindowSwitcherModel()
    private let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "switcher")
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private var panel: SwitcherPanel?
    private var windowIcons: [UUID: NSImage] = [:]
    private var lastPreviewWidth: Int?
    private var thumbnailsTask: Task<Void, Never>?
    private var active = false
    private var previousFocusedID: UUID?

    init(preferences: Preferences, coordinator: WindowryCoordinator) {
        self.preferences = preferences
        self.coordinator = coordinator
        thumbnailService = WindowThumbnailService(permissions: coordinator.permissions)
        super.init()
        eventTap.onOpen = { [weak self] allApps, backward in self?.open(allApps: allApps, backward: backward) }
        eventTap.onMove = { [weak self] direction in self?.model.move(direction) }
        eventTap.onCommit = { [weak self] in self?.commitSelected() }
        eventTap.onCancel = { [weak self] in self?.cancel() }
        eventTap.onAction = { [weak self] action in self?.perform(action) }
    }

    isolated deinit {
        eventTap.stop()
    }

    @discardableResult
    func start() -> Bool {
        updateStyle()
        let ok = eventTap.start()
        if !ok { log.error("Could not create the switcher event tap (Accessibility required)") }
        if ok, panel == nil, preferences.switcherStyle == .horizontal {
            // Prepare the glass surface without ordering a window or capturing any pixels.
            let panel = makePanel()
            panel.setContentSize(model.preferredSize)
            attachContent(to: panel)
            panel.display()
        }
        return ok
    }

    func updateStyle() {
        eventTap.setOpeningStyle(vertical: preferences.switcherStyle == .vertical, workspace: preferences.workspace)
    }

    func permissionsDidChange() {
        thumbnailsTask?.cancel()
        thumbnailService.pruneCache(keeping: [], screenRecording: false)
        if active { cancel() }
    }

    func stop() {
        endSession()
        panel?.contentView = nil
        panel = nil
        eventTap.stop()
    }

    // MARK: - Session

    private func open(allApps: Bool, backward: Bool) {
        guard let coordinator, coordinator.permissions.accessibilityTrusted else {
            eventTap.setSession(active: false, vertical: false)
            return
        }
        coordinator.dismissSnapSuggestions()
        let registry = coordinator.registry
        thumbnailService.pruneCache(keeping: registry.windows, screenRecording: coordinator.permissions.screenRecordingTrusted)
        let records = registry.windowsInMRUOrder.filter { !coordinator.isHiddenFromOverviews($0) }
        guard !records.isEmpty else {
            eventTap.setSession(active: false, vertical: false)
            NSSound.beep()
            return
        }

        var scoped = records
        if !allApps {
            var pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if pid == ownPID { pid = registry.focusedWindowID.flatMap { registry.window($0)?.pid } }
            scoped = records.filter { $0.pid == pid }
            guard !scoped.isEmpty else {
                eventTap.setSession(active: false, vertical: false)
                NSSound.beep()
                return
            }
        }

        previousFocusedID = registry.focusedWindowID
        let style = preferences.switcherStyle
        let manual = preferences.workspace.adaptivePreviews ? nil : preferences.workspace.previewWidth
        if model.style != style || lastPreviewWidth != manual {
            thumbnailService.pruneCache(keeping: [], screenRecording: false)
        }
        lastPreviewWidth = manual
        let cached = thumbnailService.cachedThumbnails(for: scoped)
        let visibility = style == .horizontal && coordinator.permissions.screenRecordingTrusted
            ? thumbnailService.beginVisibilityCheck(for: scoped, cached: cached) : nil
        // Registry IDs identify window lifetimes. Avoid querying running apps again for known windows.
        let live = Set(records.map(\.id))
        windowIcons = windowIcons.filter { live.contains($0.key) }
        var icons: [pid_t: NSImage] = [:]
        let items = scoped.map { record -> WindowSwitcherModel.Item in
            let appIcon = windowIcons[record.id] ?? icons[record.pid] ?? icon(for: record)
            windowIcons[record.id] = appIcon
            icons[record.pid] = appIcon
            return WindowSwitcherModel.Item(id: record.id, pid: record.pid, appName: record.appName,
                                            title: record.title, isMinimized: record.isMinimized,
                                            icon: appIcon, thumbnail: cached[record.id])
        }
        model.onCommit = { [weak self] id in self?.commit(id) }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        model.previewsEnabled = coordinator.permissions.screenRecordingTrusted
        model.manualTileWidth = preferences.workspace.adaptivePreviews ? nil : CGFloat(preferences.workspace.previewWidth)
        configureInteractions()
        model.configure(items: items, style: style, backward: backward, available: visible.size)
        active = true
        eventTap.setSession(active: true, vertical: style == .vertical)
        showPanel(style: style, visible: visible)
        if model.previewsEnabled {
            startPreviews(scoped, backingScale: screen?.backingScaleFactor ?? 2, visibility: visibility)
        }
        log
            .notice(
                "Switcher opened: \(items.count) windows, \(allApps ? "all apps" : "active app", privacy: .public), style \(style.rawValue, privacy: .public)"
            )
    }

    private func startPreviews(_ records: [WindowRegistry.WindowRecord], backingScale: CGFloat, visibility: WindowThumbnailService.VisibilityCheck?) {
        thumbnailsTask?.cancel()
        let pixels = model.style == .horizontal
            ? CGSize(width: ceil(model.thumbnailWidth * backingScale), height: ceil(model.thumbnailHeight * backingScale))
            : nil
        // Open with the selected window and its visible neighbours first, including reverse cycling.
        var ordered = records
        if let selected = model.selectedItem, let index = records.firstIndex(where: { $0.id == selected.id }) {
            let first = firstVisibleIndex(index: index, count: records.count)
            if first > 0 { ordered = Array(records[first...]) + Array(records[..<first]) }
        }
        if let selected = model.selectedItem, let index = ordered.firstIndex(where: { $0.id == selected.id }) {
            ordered.swapAt(0, index)
        }
        // Start capture immediately after submitting the panel.
        thumbnailsTask = Task.immediate(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            _ = await thumbnailService.thumbnails(for: ordered, fitting: pixels, visibility: visibility) { [weak self] images in
                guard let self, active else { return }
                model.updateThumbnails(images)
                // Keep the single row in step with capture delivery, without forcing a scrolling grid to lay out.
                if model.style == .horizontal, model.fitsSingleRow, let panel, panel.isVisible {
                    panel.contentView?.layoutSubtreeIfNeeded()
                    panel.displayIfNeeded()
                    CATransaction.flush()
                }
            }
        }
    }

    private func firstVisibleIndex(index: Int, count: Int) -> Int {
        let columns = model.style == .horizontal ? model.gridColumns : 1
        let height = model.style == .horizontal ? model.tileHeight + UISpace.row : model.rowHeight + UISpace.tight
        let capacity = max(1, Int(model.preferredSize.height / height)) * columns
        return index < capacity ? 0 : max(0, min(index / columns * columns, count - capacity))
    }

    private func configureInteractions() {
        interaction.clear()
        model.onSelection = nil
        model.onCard = nil
        let options = preferences.workspace
        guard options.switchPeek || options.switchMiddle != .none else { return }
        model.onSelection = { [weak self] id in
            guard let self else { return }
            interaction.clear()
            if let id { interaction.hover(id, inside: true, coordinator: coordinator, enabled: preferences.workspace.switchPeek) }
        }
        model.onCard = { [weak self] id, inside in
            guard let self else { return }
            let action = preferences.workspace.switchMiddle
            interaction.hover(
                id,
                inside: inside,
                coordinator: coordinator,
                enabled: preferences.workspace.switchPeek,
                middle: action == .none ? nil : { [weak self] in
                    guard let self, let record = coordinator?.registry.window(id) else { return }
                    endSession()
                    switch action {
                    case .focus: coordinator?.registry.focus(id)
                    case .minimize: _ = AXUI.setMinimized(true, of: record.element)
                    case .maximize: coordinator?.toggleMaximizeWindow(id)
                    case .close: _ = AXUI.pressCloseButton(of: record.element)
                    case .none: break
                    }
                }
            )
        }
    }

    private func attachContent(to panel: SwitcherPanel) {
        let hosting = NSHostingView(rootView: WindowSwitcherView(model: model))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: model.preferredSize)
        panel.contentView = hosting
    }

    private func showPanel(style: SwitcherStyle, visible: CGRect) {
        let size = model.preferredSize
        let panel = panel ?? makePanel()
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        let frame = NSRect(origin: origin, size: size)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        // Vertical search needs a fresh focus state each time it opens.
        if style == .vertical || panel.contentView == nil { attachContent(to: panel) }
        if style == .vertical {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
        } else {
            // Submit ordering and content together, without a separate offscreen layout pass.
            panel.orderFrontRegardless()
            panel.displayIfNeeded()
            CATransaction.flush()
        }
    }

    private func commitSelected() {
        guard active else { return }
        guard let item = model.selectedItem else {
            cancel()
            return
        }
        commit(item.id)
    }

    private func commit(_ id: UUID) {
        guard active else { return }
        endSession()
        coordinator?.focusWindow(id)
        log.notice("Switcher committed window")
    }

    private func cancel() {
        guard active else { return }
        let previous = previousFocusedID
        endSession()
        if let previous {
            coordinator?.focusWindow(previous)
        } else {
            NSApp.hide(nil)
        }
        log.notice("Switcher cancelled")
    }

    private func endSession() {
        model.onSelection = nil
        model.onCard = nil
        interaction.clear()
        active = false
        eventTap.setSession(active: false, vertical: false)
        thumbnailsTask?.cancel()
        thumbnailsTask = nil
        panel?.orderOut(nil)
        if model.style == .vertical { panel?.contentView = nil }
        model.clearSession()
    }

    // MARK: - Actions on the selected window

    private func perform(_ action: SwitcherWindowAction) {
        guard active, let item = model.selectedItem, let coordinator,
              let record = coordinator.registry.window(item.id) else { return }
        let previous = previousFocusedID
        let affectsApp = action == .hideApp || action == .quitApp
        let restorePrevious = !affectsApp || previous.flatMap { coordinator.registry.window($0)?.pid } != record.pid
        endSession()
        switch action {
        case .closeWindow:
            _ = AXUI.pressCloseButton(of: record.element)
        case .minimizeWindow:
            _ = AXUI.setMinimized(true, of: record.element)
        case .hideApp:
            NSRunningApplication(processIdentifier: record.pid)?.hide()
        case .quitApp:
            NSRunningApplication(processIdentifier: record.pid)?.terminate()
        }
        log.notice("Switcher action performed: \(String(describing: action), privacy: .public)")
        if restorePrevious, let previous, previous != record.id, coordinator.registry.window(previous) != nil {
            _ = coordinator.focusWindow(previous)
        } else {
            NSApp.hide(nil)
        }
    }

    // MARK: - Panel

    func windowDidResignKey(_ notification: Notification) {
        if active, preferences.switcherStyle == .vertical {
            cancel()
        }
    }

    private func makePanel() -> SwitcherPanel {
        let panel = SwitcherPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.delegate = self
        self.panel = panel
        return panel
    }

    private func icon(for record: WindowRegistry.WindowRecord) -> NSImage {
        if let icon = NSRunningApplication(processIdentifier: record.pid)?.icon { return icon }
        return NSImage(named: NSImage.applicationIconName) ?? NSImage(size: NSSize(width: 32, height: 32))
    }
}
