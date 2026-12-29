// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import OSLog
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

    deinit {
        eventTap.stop()
    }

    @discardableResult
    func start() -> Bool {
        updateStyle()
        let ok = eventTap.start()
        if !ok { log.error("Could not create the switcher event tap (Accessibility required)") }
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
        var scopeTitle = "All Windows"
        if !allApps {
            var pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if pid == ownPID { pid = registry.focusedWindowID.flatMap { registry.window($0)?.pid } }
            scoped = records.filter { $0.pid == pid }
            guard let first = scoped.first else {
                eventTap.setSession(active: false, vertical: false)
                NSSound.beep()
                return
            }
            scopeTitle = first.appName
        }

        previousFocusedID = registry.focusedWindowID
        let style = preferences.switcherStyle
        let cached = thumbnailService.cachedThumbnails(for: scoped)
        var icons: [pid_t: NSImage] = [:]
        let items = scoped.map { record -> WindowSwitcherModel.Item in
            let appIcon = icons[record.pid] ?? icon(for: record)
            icons[record.pid] = appIcon
            return WindowSwitcherModel.Item(id: record.id, pid: record.pid, appName: record.appName,
                                            title: record.title, isMinimized: record.isMinimized,
                                            icon: appIcon, thumbnail: cached[record.id])
        }
        model.onCommit = { [weak self] id in self?.commit(id) }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        model.commitHint = preferences.workspace
            .sticky ? "Return to switch" : "Release " + (allApps ? preferences.workspace.switchKey : preferences.workspace.appKey).rawValue + " to switch"
        model.maximumTileWidth = CGFloat(preferences.workspace.previewWidth)
        model.onSelection = { [weak self] id in
            guard let self else { return }
            interaction.clear()
            if let id { interaction.hover(id, inside: true, coordinator: self.coordinator, enabled: preferences.workspace.switchPeek) }
        }
        model.onCard = { [weak self] id, inside in
            guard let self else { return }
            let action = preferences.workspace.switchMiddle
            interaction.hover(
                id,
                inside: inside,
                coordinator: self.coordinator,
                enabled: preferences.workspace.switchPeek,
                middle: action == .none ? nil : { [weak self] in
                    guard let self, let record = self.coordinator?.registry.window(id) else { return }
                    endSession()
                    switch action {
                    case .focus: self.coordinator?.registry.focus(id)
                    case .minimize: _ = AXUI.setMinimized(true, of: record.element)
                    case .maximize: self.coordinator?.toggleMaximizeWindow(id)
                    case .close: _ = AXUI.pressCloseButton(of: record.element)
                    case .none: break
                    }
                }
            )
        }
        model.configure(items: items, style: style, backward: backward, scopeTitle: scopeTitle, available: visible.size)
        active = true
        eventTap.setSession(active: true, vertical: style == .vertical)
        showPanel(style: style, visible: visible)
        log
            .notice(
                "Switcher opened: \(items.count) windows, \(allApps ? "all apps" : "active app", privacy: .public), style \(style.rawValue, privacy: .public)"
            )

        thumbnailsTask?.cancel()
        guard coordinator.permissions.screenRecordingTrusted else { return }
        thumbnailsTask = Task { [weak self] in
            guard let self else { return }
            let images = await thumbnailService.thumbnails(for: scoped)
            guard !Task.isCancelled, active else { return }
            model.updateThumbnails(images)
        }
    }

    private func showPanel(style: SwitcherStyle, visible: CGRect) {
        let size = model.preferredSize
        let panel = panel ?? makePanel()
        let hosting = NSHostingView(rootView: WindowSwitcherView(model: model))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if style == .vertical {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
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
        model.onSelection = nil; interaction.clear()
        active = false
        eventTap.setSession(active: false, vertical: false)
        thumbnailsTask?.cancel()
        thumbnailsTask = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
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
        if let app = NSRunningApplication(processIdentifier: record.pid), let icon = app.icon {
            return icon
        }
        return NSImage(named: NSImage.applicationIconName) ?? NSImage(size: NSSize(width: 32, height: 32))
    }
}
