// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import OSLog
import SwiftUI
import WindowryKit

/// Event-driven Dock hover previews.
///
/// Accessibility on the Dock gives exact icon frames and bundle URLs (bottom, left, right, auto-hide
/// and multi-display alike). A global pointer monitor does nothing outside the Dock strip; inside it,
/// an intent delay filters pass-through hovers before a single non-activating panel is shown.
@MainActor
final class DockPreviewController {
    private struct DockItem {
        let title: String
        let frame: CGRect
        let url: URL?

        var key: String {
            if let url { return "url:" + url.standardizedFileURL.path }
            return "title:" + title
        }
    }

    private let interaction = PreviewInteraction()
    private let preferences: Preferences
    private weak var coordinator: WindowryCoordinator?
    private let thumbnailService: WindowThumbnailService
    private let peekThumbnails: WindowThumbnailService
    private var hoveredCard: UUID?
    private let clickTap = DockInteractionTap()
    private let model = DockPreviewModel()
    private let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "dockPreview")
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private var eventMonitors: [Any] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var intentTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?
    private var thumbnailsTask: Task<Void, Never>?
    private var emptyRecheckTask: Task<Void, Never>?
    private var dockRefreshTask: Task<Void, Never>?
    private var panel: DockPreviewPanel?
    private var hostingView: NSHostingView<DockPreviewView>?

    private var running = false
    private var pointerMonitoringSuspended = false
    private var dockItems: [DockItem] = []
    private var appCache: [String: pid_t] = [:]
    private var dockListFrame: CGRect?
    private var lastDockRefresh = Date.distantPast
    private var pendingKey: String?
    private var shownKey: String?
    private var shownPID: pid_t?
    private var shownItem: DockItem?
    private var isPointerInsidePanel = false

    private static let dockRefreshInterval: TimeInterval = 0.14

    init(preferences: Preferences, coordinator: WindowryCoordinator) {
        self.preferences = preferences
        self.coordinator = coordinator
        thumbnailService = WindowThumbnailService(permissions: coordinator.permissions)

        peekThumbnails = WindowThumbnailService(permissions: coordinator.permissions)
        model.onCardGeometryChanged = { [weak self] in
            guard let self, isPointerInsidePanel else { return }
            updateHoveredCard()
        }
        model.onActivate = { [weak self] id in self?.activateWindow(id) }
        model.onMinimize = { [weak self] id in self?.minimizeWindow(id) }
        model.onClose = { [weak self] id in self?.closeWindow(id) }
        model.onMaximize = { [weak self] id in self?.maximizeWindow(id) }
        model.onFullScreen = { [weak self] id in self?.enterFullScreen(id) }
        model.onHideApp = { [weak self] in self?.hideHoveredApp() }
        model.onQuitApp = { [weak self] in self?.quitHoveredApp() }
        model.onPanelHoverChanged = { [weak self] inside in self?.panelHoverChanged(inside) }
        clickTap.onMinimize = { [weak self] id in self?.minimizeFromDockClick(id) }
    }

    // MARK: - Lifecycle

    @discardableResult
    func start() -> Bool {
        guard !running else { return true }
        running = true
        installEventMonitors()
        installWorkspaceObservers()
        if clickTap.start() {
            log.notice("Dock click event tap started")
        } else {
            log.error("Could not create the Dock click event tap (Accessibility required)")
        }
        refreshDockItems()
        return true
    }

    /// Menu tracking has its own run loop. Leaving our global mouse-moved monitors installed
    /// makes AppKit deliver every hover event through the app as well, which makes highlighting
    /// the menu lag. Remove them while the status menu is open and restore them when it closes.
    func setPointerMonitoringSuspended(_ suspended: Bool) {
        guard running, suspended != pointerMonitoringSuspended else { return }
        pointerMonitoringSuspended = suspended
        if suspended {
            removeEventMonitors()
            pendingKey = nil
            intentTask?.cancel()
            intentTask = nil
            if shownPID != nil { hidePreview("menu opened") }
        } else {
            installEventMonitors()
        }
    }

    private func removeEventMonitors() {
        for monitor in eventMonitors {
            NSEvent.removeMonitor(monitor)
        }
        eventMonitors.removeAll()
    }

    func permissionsDidChange() {
        clearHoveredCard()
        peekThumbnails.pruneCache(keeping: [], screenRecording: false)
        thumbnailsTask?.cancel()
        thumbnailService.pruneCache(keeping: [], screenRecording: false)
        refreshFromRegistry()
    }

    func stop() {
        guard running else { return }
        running = false
        pointerMonitoringSuspended = false
        removeEventMonitors()
        for token in workspaceTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceTokens.removeAll()
        dockRefreshTask?.cancel()
        dockRefreshTask = nil
        hidePreview("stop")
        clickTap.stop()
    }

    /// Called when a preference changes. The coordinator starts/stops this controller for the
    /// enable toggle; here we react to size, multi-window mode and Screen Recording changes.
    func preferencesDidChange() {
        guard running else { return }
        clearHoveredCard()
        if !preferences.dockPreviewEnabled {
            hidePreview("disabled")
        }
        // Dock icon frames can shift when settings change; take a fresh geometry snapshot.
        refreshDockItems()
        updateClickTap()
        if preferences.dockPreviewEnabled, shownPID != nil {
            refreshFromRegistry()
        }
    }

    private func installEventMonitors() {
        guard !pointerMonitoringSuspended, eventMonitors.isEmpty else { return }
        let moveEvents: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: moveEvents, handler: { [weak self] _ in
            Task { @MainActor [weak self] in self?.pointerMoved() }
        }) {
            eventMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: moveEvents, handler: { [weak self] event in
            Task { @MainActor [weak self] in self?.pointerMoved() }
            return event
        }) {
            eventMonitors.append(local)
        }
        // Clicking anywhere outside the preview (the global monitor only sees other apps) dismisses it.
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            Task { @MainActor [weak self] in self?.outsideClick() }
        }) {
            eventMonitors.append(clicks)
        }
        if let keys = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: { [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor [weak self] in self?.escapePressed() }
        }) {
            eventMonitors.append(keys)
        }
        if let localKeys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor [weak self] in self?.escapePressed() }
            }
            return event
        }) {
            eventMonitors.append(localKeys)
        }
    }

    private func installWorkspaceObservers() {
        guard workspaceTokens.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let refreshNames: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification
        ]
        for name in refreshNames {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.workspaceDidChange() }
            }
            workspaceTokens.append(token)
        }
        let activateToken = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.workspaceDidChange() }
        }
        workspaceTokens.append(activateToken)
        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshDockItems()
                if self?.shownPID != nil { self?.hidePreview("screen parameters changed") }
            }
        }
        workspaceTokens.append(screenToken)
    }

    private func workspaceDidChange() {
        guard running else { return }
        appCache.removeAll()
        refreshDockItems()
        guard shownPID != nil else { return }
        refreshFromRegistry()
    }

    // MARK: - Dock geometry

    private func refreshDockItems() {
        lastDockRefresh = Date()
        defer { updateClickTap() }
        guard let dock = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.dock" }) else {
            dockItems = []
            dockListFrame = nil
            return
        }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUI.setMessagingTimeout(for: app, seconds: 0.15)
        guard let lists = AXUI.copyAttribute(app, kAXChildrenAttribute) as? [AXUIElement] else {
            dockItems = []
            return
        }
        let displayFrames = Displays.current().map(\.frame)
        var items: [DockItem] = []
        var listFrame: CGRect?
        for list in lists where AXUI.string(list, kAXRoleAttribute) == "AXList" {
            if listFrame == nil { listFrame = AXUI.frame(of: list) }
            guard let entries = AXUI.copyAttribute(list, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for entry in entries {
                guard AXUI.string(entry, kAXRoleAttribute) == "AXDockItem",
                      AXUI.string(entry, kAXSubroleAttribute) == "AXApplicationDockItem",
                      let frame = AXUI.frame(of: entry), frame.width > 8, frame.height > 8
                else { continue }
                // An auto-hidden Dock parks its items just below the screen edge (y == screen height).
                // Ignore off-screen frames so the preview never anchors to an invisible Dock.
                let visible = displayFrames.contains { display in
                    let overlap = display.cgRect.intersection(frame)
                    return overlap.width >= 8 && overlap.height >= frame.height * 0.45
                }
                guard visible else { continue }
                let title = AXUI.string(entry, kAXTitleAttribute) ?? ""
                var url: URL?
                if let raw = AXUI.copyAttribute(entry, kAXURLAttribute), CFGetTypeID(raw) == CFURLGetTypeID() {
                    url = unsafeDowncast(raw, to: CFURL.self) as URL
                }
                items.append(DockItem(title: title, frame: frame, url: url))
            }
        }
        dockItems = items
        if let listFrame { dockListFrame = listFrame }
    }

    private func refreshDockItemsIfStale() {
        if Date().timeIntervalSince(lastDockRefresh) >= Self.dockRefreshInterval {
            refreshDockItems()
        }
    }

    private func runningApplication(for item: DockItem) -> NSRunningApplication? {
        if let pid = appCache[item.key], let cached = NSRunningApplication(processIdentifier: pid), !cached.isTerminated {
            return cached
        }
        guard let app = Self.discoverRunningApplication(for: item) else { return nil }
        appCache[item.key] = app.processIdentifier
        return app
    }

    private static func discoverRunningApplication(for item: DockItem) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        if let url = item.url {
            let target = url.standardizedFileURL.resolvingSymlinksInPath().path
            if let match = apps.first(where: { app in
                guard let path = app.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path else { return false }
                return path == target || path == target + "/" || target == path + "/"
            }) {
                return match
            }
            if let bundleID = Bundle(url: url)?.bundleIdentifier, let match = apps.first(where: { $0.bundleIdentifier == bundleID }) {
                return match
            }
        }
        return apps.first(where: { $0.localizedName == item.title })
    }

    // MARK: - Pointer state machine

    private func pointerTopLeft() -> CGPoint {
        let cocoa = NSEvent.mouseLocation
        return CGPoint(x: cocoa.x, y: CGFloat(Displays.primaryHeight()) - cocoa.y)
    }

    private func hitTestDockItem(_ point: CGPoint) -> DockItem? {
        let matches = dockItems.filter { $0.frame.contains(point) }
        return matches.min { lhs, rhs in
            let l = hypot(lhs.frame.midX - point.x, lhs.frame.midY - point.y)
            let r = hypot(rhs.frame.midX - point.x, rhs.frame.midY - point.y)
            return l < r
        }
    }

    private func isNearScreenEdge(_ point: CGPoint) -> Bool {
        for display in Displays.current() {
            let frame = display.frame
            guard frame.contains(x: point.x, y: point.y) else { continue }
            if point.y >= frame.maxY - 8 || point.x <= frame.minX + 8 || point.x >= frame.maxX - 8 {
                return true
            }
        }
        return false
    }

    private func isNearKnownDockStrip(_ point: CGPoint) -> Bool {
        dockItems.contains { $0.frame.insetBy(dx: -8, dy: -8).contains(point) }
    }

    private func clearHoveredCard() {
        guard hoveredCard != nil else { return }
        hoveredCard = nil
        interaction.clear()
    }

    private func updateHoveredCard() {
        guard preferences.workspace.dockPeek || preferences.workspace.dockMiddle != .none,
              let panel, shownPID != nil, panel.isVisible else { clearHoveredCard(); return }
        let point = NSEvent.mouseLocation
        guard panel.frame.contains(point) else { clearHoveredCard(); return }
        let local = CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y)
        let id = model.card(at: local)
        guard id != hoveredCard else { return }
        clearHoveredCard()
        guard let id else { return }
        hoveredCard = id
        let action = preferences.workspace.dockMiddle
        interaction.hover(id, inside: true, coordinator: coordinator, enabled: preferences.workspace.dockPeek,
                          thumbnailService: peekThumbnails, middle: action == .none ? nil : { [weak self] in
                              switch action {
                              case .focus: self?.activateWindow(id)
                              case .minimize: self?.minimizeWindow(id)
                              case .maximize: self?.maximizeWindow(id)
                              case .close: self?.closeWindow(id)
                              case .none: break
                              }
                          })
    }

    private func pointerMoved() {
        guard running, preferences.dockPreviewEnabled,
              let coordinator, coordinator.permissions.accessibilityTrusted else { return }
        let mouse = NSEvent.mouseLocation
        if let panel, shownPID != nil, panel.isVisible, panel.frame.contains(mouse) {
            isPointerInsidePanel = true
            cancelDismiss()
            updateHoveredCard()
            return
        }
        clearHoveredCard()
        if isPointerInsidePanel {
            isPointerInsidePanel = false
            if shownPID != nil { scheduleDismiss() }
        }

        let point = pointerTopLeft()
        var item = hitTestDockItem(point)
        if item == nil, isNearKnownDockStrip(point) || isNearScreenEdge(point) {
            refreshDockItemsIfStale()
            item = hitTestDockItem(point)
        }

        if let item {
            if shownPID != nil, shownKey == item.key {
                cancelDismiss()
                pendingKey = nil
                return
            }
            if pendingKey != item.key {
                if shownPID != nil { hidePreview("switched dock icon") }
                scheduleIntent(for: item)
            }
        } else {
            pendingKey = nil
            intentTask?.cancel()
            intentTask = nil
            if shownPID != nil { scheduleDismiss() }
        }
    }

    private func scheduleIntent(for item: DockItem) {
        pendingKey = item.key
        intentTask?.cancel()
        intentTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(self?.preferences.workspace.showDelay ?? 190) * 1_000_000)
            guard let self, !Task.isCancelled else { return }
            intentTask = nil
            presentPreview(for: item)
        }
    }

    private func cancelDismiss() {
        dismissTask?.cancel()
        dismissTask = nil
    }

    private func scheduleDismiss() {
        guard dismissTask == nil else { return }
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(self?.preferences.workspace.hideDelay ?? 190) * 1_000_000)
            guard let self, !Task.isCancelled else { return }
            dismissTask = nil
            let mouse = NSEvent.mouseLocation
            if let panel, panel.isVisible, panel.frame.contains(mouse) { return }
            if let item = hitTestDockItem(pointerTopLeft()), item.key == self.shownKey { return }
            hidePreview("pointer left")
        }
    }

    private func panelHoverChanged(_ inside: Bool) {
        isPointerInsidePanel = inside
        if inside {
            cancelDismiss()
        } else if shownPID != nil {
            scheduleDismiss()
        }
    }

    private func outsideClick() {
        guard shownPID != nil else { return }
        // A non-activating panel's own clicks can still reach the global monitor; only clicks
        // outside the panel should dismiss it.
        let mouse = NSEvent.mouseLocation
        if let panel, panel.isVisible, panel.frame.contains(mouse) { return }
        hidePreview("outside click")
    }

    private func escapePressed() {
        if shownPID != nil { hidePreview("escape") }
    }

    // MARK: - Showing & refreshing

    private func presentPreview(for item: DockItem) {
        guard running, preferences.dockPreviewEnabled,
              let coordinator, coordinator.permissions.accessibilityTrusted,
              let current = hitTestDockItem(pointerTopLeft()), current.key == item.key,
              let app = runningApplication(for: current)
        else {
            pendingKey = nil
            return
        }
        let records = windowRecords(for: app.processIdentifier)
        guard !records.isEmpty, !(preferences.dockPreviewOnlyMultiWindow && records.count < 2) else {
            pendingKey = nil
            return
        }
        pendingKey = nil
        cancelEmptyRecheck()
        shownKey = current.key
        shownPID = app.processIdentifier
        shownItem = current
        isPointerInsidePanel = false
        thumbnailService.pruneCache(keeping: coordinator.registry.windows, screenRecording: coordinator.permissions.screenRecordingTrusted)
        configureModel(for: app, records: records)
        let size = model.preferredSize(maxWidth: maxPanelWidth(for: current.frame))
        ensurePanel()
        if hostingView?.frame.size != size { hostingView?.frame = NSRect(origin: .zero, size: size) }
        positionPanel(anchor: current, size: size)
        panel?.orderFrontRegardless()
        log.notice("Dock preview shown: \(app.localizedName ?? "app", privacy: .public), \(records.count) windows")
    }

    /// Called by the coordinator whenever the registry publishes a new snapshot.
    func registryDidChange(records allRecords: [WindowRegistry.WindowRecord]) {
        guard running else { return }
        updateClickTap()
        scheduleDockGeometryRefresh()
        guard shownPID != nil else { return }
        thumbnailService.pruneCache(keeping: allRecords, screenRecording: coordinator?.permissions.screenRecordingTrusted ?? false)
        refreshFromRegistry()
    }

    /// Dock icons can shift when a window minimizes, restores or closes (Dock tiles for minimized
    /// windows are inserted/removed). Debounce a geometry refresh after registry changes so the
    /// click tap always matches the current icon positions, even if the pointer is stationary.
    private func scheduleDockGeometryRefresh() {
        guard preferences.dockClickAction != .none else { return }
        dockRefreshTask?.cancel()
        dockRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self, !Task.isCancelled else { return }
            dockRefreshTask = nil
            refreshDockItems()
        }
    }

    private func refreshFromRegistry() {
        guard running, let pid = shownPID, let item = shownItem else { return }
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            hidePreview("app terminated")
            return
        }
        let records = windowRecords(for: pid)
        guard !records.isEmpty else {
            // AX can briefly report zero windows while a window minimizes (its subrole changes and
            // the frame is in flight). Keep the panel up for a moment and re-check before hiding.
            scheduleEmptyRecheck(for: pid)
            return
        }
        cancelEmptyRecheck()
        guard !(preferences.dockPreviewOnlyMultiWindow && records.count < 2) else {
            hidePreview("fewer than two windows in multi-window mode")
            return
        }
        configureModel(for: app, records: records)
        let size = model.preferredSize(maxWidth: maxPanelWidth(for: item.frame))
        if hostingView?.frame.size != size { hostingView?.frame = NSRect(origin: .zero, size: size) }
        positionPanel(anchor: item, size: size)
    }

    private func cancelEmptyRecheck() {
        emptyRecheckTask?.cancel()
        emptyRecheckTask = nil
    }

    private func scheduleEmptyRecheck(for pid: pid_t) {
        guard emptyRecheckTask == nil else { return }
        emptyRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard let self, !Task.isCancelled else { return }
            emptyRecheckTask = nil
            guard shownPID == pid else { return }
            if windowRecords(for: pid).isEmpty {
                hidePreview("no windows after grace period")
            } else {
                refreshFromRegistry()
            }
        }
    }

    private func windowRecords(for pid: pid_t) -> [WindowRegistry.WindowRecord] {
        guard let coordinator else { return [WindowRegistry.WindowRecord]() }
        return coordinator.registry.windowsInMRUOrder.filter { $0.pid == pid && !coordinator.isHiddenFromOverviews($0) }
    }

    private func configureModel(for app: NSRunningApplication, records: [WindowRegistry.WindowRecord]) {
        thumbnailsTask?.cancel()
        thumbnailsTask = nil
        let canCapture = coordinator?.permissions.screenRecordingTrusted == true
        let cached = canCapture ? thumbnailService.cachedThumbnails(for: records) : [:]
        let items = records.map { record in
            DockPreviewModel.Item(id: record.id, title: record.title, isMinimized: record.isMinimized, thumbnail: cached[record.id])
        }
        let isFinder = app.bundleIdentifier == "com.apple.finder"
        model.configure(
            appName: app.localizedName ?? records.first?.appName ?? "App",
            appIcon: app.icon,
            items: items,
            size: preferences.dockPreviewSize,
            showsCaptureHint: !canCapture,
            canHideApp: !isFinder,
            canQuitApp: !isFinder
        )

        guard canCapture else { return }
        let pid = app.processIdentifier
        let targets = records.filter { !$0.isMinimized && cached[$0.id] == nil }
        guard !targets.isEmpty else { return }
        let service = thumbnailService
        thumbnailsTask = Task { @MainActor [weak self] in
            let images = await service.thumbnails(for: targets)
            guard let self, !Task.isCancelled, shownPID == pid else { return }
            model.updateThumbnails(images)
        }
    }

    private func hidePreview(_ reason: String = "unspecified") {
        clearHoveredCard()
        peekThumbnails.pruneCache(keeping: [], screenRecording: false)
        if shownPID != nil { log.notice("Dock preview hidden: \(reason, privacy: .public)") }
        intentTask?.cancel()
        intentTask = nil
        pendingKey = nil
        dismissTask?.cancel()
        dismissTask = nil
        thumbnailsTask?.cancel()
        thumbnailsTask = nil
        emptyRecheckTask?.cancel()
        emptyRecheckTask = nil
        panel?.orderOut(nil)
        shownPID = nil
        shownKey = nil
        shownItem = nil
        isPointerInsidePanel = false
        model.clear()
    }

    // MARK: - Panel placement

    private func ensurePanel() {
        if panel == nil {
            let created = DockPreviewPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.level = .statusBar
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            created.isReleasedWhenClosed = false
            created.hidesOnDeactivate = false
            created.becomesKeyOnlyIfNeeded = true
            created.isMovableByWindowBackground = false
            created.appearance = NSAppearance(named: .darkAqua)
            created.acceptsMouseMovedEvents = true
            panel = created
        }
        if hostingView == nil {
            let host = NSHostingView(rootView: DockPreviewView(model: model))
            host.sizingOptions = []
            host.wantsLayer = true
            hostingView = host
            panel?.contentView = host
        }
    }

    private func screen(forAnchorCocoa anchor: CGRect) -> NSScreen? {
        let center = NSPoint(x: anchor.midX, y: anchor.midY)
        return NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) }
            ?? NSScreen.screens.first { $0.frame.intersects(anchor) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func maxPanelWidth(for anchorAX: CGRect) -> CGFloat {
        let anchor = Displays.cocoaRect(fromAX: anchorAX)
        let screenWidth = screen(forAnchorCocoa: anchor)?.frame.width ?? 1470
        if let dock = dockListFrame, dock.width < dock.height, let bounds = screen(forAnchorCocoa: anchor)?.frame {
            return max(1, max(bounds.maxX - anchor.maxX, anchor.minX - bounds.minX) - 2 * UISpace.related)
        }
        return max(1, screenWidth - 2 * UISpace.group)
    }

    private func positionPanel(anchor: DockItem, size: CGSize) {
        let anchorCocoa = Displays.cocoaRect(fromAX: anchor.frame)
        let bounds = screen(forAnchorCocoa: anchorCocoa)?.frame ?? anchorCocoa.insetBy(dx: -1200, dy: -900)
        let list = dockListFrame ?? anchor.frame
        let horizontal = list.width >= list.height
        let gap = UISpace.related
        var origin: CGPoint
        if horizontal {
            origin = CGPoint(x: anchorCocoa.midX - size.width / 2, y: anchorCocoa.maxY + gap)
            if origin.y + size.height > bounds.maxY - UISpace.related {
                origin.y = anchorCocoa.minY - size.height - gap
            }
        } else {
            let dockOnLeft = anchorCocoa.midX < bounds.midX
            origin = CGPoint(
                x: dockOnLeft ? anchorCocoa.maxX + gap : anchorCocoa.minX - size.width - gap,
                y: anchorCocoa.midY - size.height / 2
            )
            if dockOnLeft, origin.x + size.width > bounds.maxX - UISpace.related {
                origin.x = anchorCocoa.minX - size.width - gap
            }
            if !dockOnLeft, origin.x < bounds.minX + UISpace.related {
                origin.x = anchorCocoa.maxX + gap
            }
        }
        origin.x = max(bounds.minX + UISpace.related, min(origin.x, bounds.maxX - size.width - UISpace.related))
        origin.y = max(bounds.minY + UISpace.related, min(origin.y, bounds.maxY - size.height - UISpace.related))
        let frame = NSRect(origin: origin, size: size)
        if panel?.frame != frame { panel?.setFrame(frame, display: true) }
    }

    // MARK: - Click Dock icon to minimize

    /// Recomputes which Dock icons should swallow a click and which window each minimizes.
    private func updateClickTap() {
        let action = preferences.dockClickAction
        guard running, action != .none, let coordinator, coordinator.permissions.accessibilityTrusted else {
            clickTap.update(entries: [], plans: [:], enabled: false)
            return
        }
        let plans = clickPlans(for: action, registry: coordinator.registry)
        var entries: [DockInteractionTap.Entry] = []
        if !plans.isEmpty {
            for item in dockItems {
                guard let pid = runningApplication(for: item)?.processIdentifier, plans[pid] != nil else { continue }
                entries.append(DockInteractionTap.Entry(frame: item.frame, pid: pid))
            }
        }
        clickTap.update(entries: entries, plans: plans, enabled: !entries.isEmpty)
    }

    private func clickPlans(for action: DockClickAction, registry: WindowRegistry) -> [pid_t: UUID] {
        var grouped: [pid_t: [WindowRegistry.WindowRecord]] = [:]
        let hideExcluded = preferences.hideExcludedFromOverviews
        for record in registry.windowsInMRUOrder {
            if hideExcluded, coordinator?.isExcluded(record) == true { continue }
            grouped[record.pid, default: []].append(record)
        }
        var plans: [pid_t: UUID] = [:]
        let focused = registry.focusedWindowID
        switch action {
        case .none:
            break
        case .minimizeCurrent:
            for (pid, records) in grouped {
                if let focused, let current = records.first(where: { $0.id == focused }), !current.isMinimized {
                    plans[pid] = current.id
                } else if let recent = records.first(where: { !$0.isMinimized }) {
                    plans[pid] = recent.id
                }
            }
        case .minimizeSingleWindow:
            for (pid, records) in grouped where records.count == 1 {
                if let only = records.first, !only.isMinimized {
                    plans[pid] = only.id
                }
            }
        }
        return plans
    }

    private func minimizeFromDockClick(_ id: UUID) {
        guard running, let coordinator, let record = coordinator.registry.window(id), !record.isMinimized,
              AXUI.setMinimized(true, of: record.element) else { return }
        log.notice("Dock icon click minimized window")
        if shownPID == record.pid {
            model.markMinimized(id)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard let self, running else { return }
            self.coordinator?.registry.refresh()
        }
    }

    // MARK: - Window & app actions

    private func activateWindow(_ id: UUID) {
        guard let coordinator, coordinator.registry.window(id) != nil else {
            hidePreview("window disappeared before activation")
            return
        }
        hidePreview("activated window")
        _ = coordinator.registry.focus(id)
        log.notice("Dock preview activated window")
    }

    private func minimizeWindow(_ id: UUID) {
        guard let coordinator, let record = coordinator.registry.window(id), AXUI.setMinimized(true, of: record.element) else { return }
        model.markMinimized(id)
        log.notice("Dock preview minimized window")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard let self, shownPID != nil else { return }
            self.coordinator?.registry.refresh()
        }
    }

    private func closeWindow(_ id: UUID) {
        guard let coordinator, let record = coordinator.registry.window(id), AXUI.pressCloseButton(of: record.element) else { return }
        log.notice("Dock preview closed window")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self, shownPID != nil else { return }
            self.coordinator?.registry.refresh()
        }
    }

    private func maximizeWindow(_ id: UUID) {
        guard let coordinator else { return }
        hidePreview("maximize")
        _ = coordinator.toggleMaximizeWindow(id)
    }

    private func enterFullScreen(_ id: UUID) {
        guard let coordinator, let record = coordinator.registry.window(id) else { return }
        hidePreview("full screen")
        if AXUI.setFullScreen(true, of: record.element) {
            log.notice("Dock preview entered full screen")
        }
    }

    private func hideHoveredApp() {
        guard let pid = shownPID else { return }
        hidePreview("hide app")
        NSRunningApplication(processIdentifier: pid)?.hide()
        log.notice("Dock preview hid app")
    }

    private func quitHoveredApp() {
        guard let pid = shownPID else { return }
        hidePreview("quit app")
        NSRunningApplication(processIdentifier: pid)?.terminate()
        log.notice("Dock preview quit app")
    }
}
