// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Combine
import CoreGraphics
import Foundation
import OSLog
import WindowryKit

public struct LaunchedAppReport: Sendable {
    /// wouldLaunch · wouldReopen · launched · reopened · noWindow · failed · alreadyRunning · excluded · notInstalled
    public let outcome: String
    public let bundleIdentifier: String
    public let appName: String
    public let detail: String?
}

public struct LayoutApplyReport: Sendable {
    public let plan: LayoutPlan
    public let appliedWindowIDs: [UUID]
    public let failures: [String]
    public let adjustments: [String]
    public let launchedApps: [LaunchedAppReport]

    public var movedCount: Int { appliedWindowIDs.count }
}

public enum LayoutRecipeActionError: LocalizedError {
    case accessibilityRequired

    public var errorDescription: String? {
        switch self {
        case .accessibilityRequired:
            return "Accessibility access is required to save or apply layout recipes."
        }
    }
}

/// The brain of Windowry: turns Accessibility snapshots into snap/flow layouts and back.
@MainActor
public final class WindowryCoordinator: ObservableObject {
    public let preferences: Preferences
    public let permissions: PermissionsManager
    let registry = WindowRegistry()

    @Published public private(set) var managedFlowWindowCount = 0
    /// Built-in or recipe shortcuts Carbon refused to register on the last apply (OSStatus).
    @Published public private(set) var shortcutRegistrationErrors: [ShortcutTarget: Int32] = [:]
    /// Controls macOS's own built-in drag tiling so it does not compete with Windowry.
    public let macOSTiling = MacOSTilingManager()
    public let launchAtLogin = LaunchAtLoginManager()
    /// Saved layout recipes, sorted by name, and any unreadable-file warnings from the last load.
    @Published public private(set) var layoutRecipes: [LayoutRecipe] = []
    @Published public private(set) var layoutWarnings: [String] = []

    private let hotKeys = GlobalHotKeyCenter()
    private let layoutStore = LayoutRecipeStore()
    private var exclusionEngine = WindowExclusionEngine(rules: [])
    private var menuTracking = false
    private var suggestionTracking = false
    private var snapSuggestions: SnapSuggestionController?
    private var modifierDrag: ModifierDrag?
    @Published public private(set) var modifierUnavailable = false
    private var placementChecks: [UUID: Task<Void, Never>] = [:]
    private var acceptedFlowFrames: [UUID: (requested: CGRect, actual: CGRect)] = [:]
    private var dragSnap: DragSnapController?
    @Published public private(set) var monitors: [Monitor] = []
    private var recovery = DisplayRecovery()
    private var reconnectTask: Task<Void, Never>?
    private var syncedFrames: [UUID: CGRect] = [:]
    private var snapGroups: [TabGroup] = []
    private var controlServer: ControlServer?
    private var switcher: WindowSwitcherController?
    private var dockPreview: DockPreviewController?
    private var tabBars: TabBarOverlayController?
    private var isUserDraggingWindow = false
    private let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "coordinator")

    /// Per-display Auto Flow layouts keyed by CGDirectDisplayID.
    private var flowLayouts: [UInt32: LayoutTree] = [:]
    /// Windows deliberately outside Auto Flow (floating) or snapped manually in Flow.
    private var floatingWindows: Set<UUID> = []
    /// Pre-maximize frames for windows currently maximized from Dock preview / CLI, and which of
    /// those were tiled in Auto Flow (restoring returns them to the layout).
    private var maximizedFrames: [UUID: CGRect] = [:]
    private var maximizedFlowTiled: Set<UUID> = []
    private var lastFocusedFlowWindow: UUID?
    private var activeMode: Preferences.ManagementMode
    private var isRecordingShortcut = false
    private var isApplyingRecipe = false
    private var activatedTabIDs: Set<UUID> = []
    private var started = false
    private var cancellables: Set<AnyCancellable> = []
    private var notificationTokens: [NSObjectProtocol] = []

    public init(preferences: Preferences, permissions: PermissionsManager) {
        self.preferences = preferences
        self.permissions = permissions
        activeMode = preferences.mode
        exclusionEngine = WindowExclusionEngine(rules: preferences.exclusionRules)

        registry.onCreated = { [weak self] in self?.centerIfNeeded($0) }
        registry.onChange = { [weak self] in self?.registryDidChange() }
        preferences.onChange = { [weak self] in self?.preferencesDidChange() }
        hotKeys.onAction = { [weak self] target in self?.perform(shortcut: target) }

        preferences.$shortcutConfiguration
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadShortcuts() }
            .store(in: &cancellables)

        permissions.onAccessibilityChange = { [weak self] in self?.accessibilityDidChange() }
        permissions.onScreenRecordingChange = { [weak self] in
            self?.tabBars?.clearPreview()
            self?.dockPreview?.permissionsDidChange()
            self?.switcher?.permissionsDidChange()
            self?.snapSuggestions?.screenRecordingChanged()
        }

        let center = NotificationCenter.default
        let tokens = [
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.permissions.refresh()
                    self?.macOSTiling.refresh()
                    self?.launchAtLogin.refresh()
                }
            },
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.screenParametersDidChange() }
            }
        ]
        notificationTokens.append(contentsOf: tokens)
        refreshLayoutRecipes()
    }

    /// Suspends global hotkeys while the Settings recorder is listening, then restores them.
    /// Without this, pressing a chord that is already assigned would fire that command instead of
    /// reaching the recorder's local key monitor.
    public func setShortcutRecording(_ recording: Bool) {
        guard isRecordingShortcut != recording else { return }
        isRecordingShortcut = recording
        if recording {
            hotKeys.suspend()
        } else {
            reloadShortcuts()
        }
    }

    /// Rebuilds the Carbon hotkey registrations from preferences and publishes any failures.
    private func reloadShortcuts() {
        guard started, !isRecordingShortcut else { return }
        guard permissions.accessibilityTrusted else {
            hotKeys.suspend()
            shortcutRegistrationErrors = [:]
            return
        }
        let failures = hotKeys.apply(configuration: preferences.shortcutConfiguration, mode: activeMode, recipeTargets: recipeShortcutTargets())
        shortcutRegistrationErrors = failures.mapValues { Int32($0) }
        if !failures.isEmpty {
            log.error("Shortcut registration failed for \(failures.count) chord(s)")
        }
    }

    /// Saved recipes participate in the same hotkey registry as built-in commands.
    private func recipeShortcutTargets() -> [ShortcutTarget] {
        layoutRecipes.map { .recipe($0.id) }
    }

    deinit {
        controlServer?.stop()
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    // MARK: - Lifecycle

    public func start() {
        refreshDisplays()
        guard !started else { return }
        permissions.refresh()
        started = true
        reloadShortcuts()
        if permissions.accessibilityTrusted { registry.start() }
        if activeMode == .flow, permissions.accessibilityTrusted {
            reconcileFlow(force: true)
        }
        updateModifierDrag()
        if dragSnap == nil {
            let controller = DragSnapController(preferences: preferences, coordinator: self)
            controller.start()
            dragSnap = controller
        }
        if controlServer == nil {
            let server = ControlServer(coordinator: self)
            server.start()
            controlServer = server
        }
        startSwitcherIfNeeded()
        startDockPreviewIfNeeded()
    }

    private func startSwitcherIfNeeded() {
        guard permissions.accessibilityTrusted, preferences.switcherEnabled else {
            switcher?.stop()
            switcher = nil
            return
        }
        if let switcher {
            switcher.updateStyle()
            return
        }
        let controller = WindowSwitcherController(preferences: preferences, coordinator: self)
        if controller.start() {
            switcher = controller
        }
    }

    /// Called by the status menu while it is open so Dock Preview's pointer monitors do not
    /// compete with AppKit's menu-tracking run loop.
    public func setMenuTracking(_ active: Bool) {
        menuTracking = active
        dockPreview?.setPointerMonitoringSuspended(menuTracking || suggestionTracking)
    }

    func setSuggestionTracking(_ active: Bool) {
        suggestionTracking = active
        dockPreview?.setPointerMonitoringSuspended(menuTracking || suggestionTracking)
    }

    private func startDockPreviewIfNeeded() {
        let needed = preferences.dockPreviewEnabled || preferences.dockClickAction != .none
        guard permissions.accessibilityTrusted, needed, dockPreview == nil else { return }
        let controller = DockPreviewController(preferences: preferences, coordinator: self)
        if controller.start() {
            dockPreview = controller
            controller.setPointerMonitoringSuspended(menuTracking || suggestionTracking)
        }
    }

    private func accessibilityDidChange() {
        updateModifierDrag()
        dismissSnapSuggestions()
        guard started else { return }
        reloadShortcuts()
        if permissions.accessibilityTrusted {
            registry.start()
            startSwitcherIfNeeded()
            startDockPreviewIfNeeded()
        } else {
            switcher?.stop()
            switcher = nil
            dockPreview?.stop()
            dockPreview = nil
            tabBars?.hideAll()
            registry.stop()
            flowLayouts.removeAll()
            floatingWindows.removeAll()
            snapGroups.removeAll()
            syncedFrames.removeAll()
            recovery = DisplayRecovery()
            maximizedFrames.removeAll()
            maximizedFlowTiled.removeAll()
            lastFocusedFlowWindow = nil
            managedFlowWindowCount = 0
        }
    }

    private func screenParametersDidChange() {
        notifyWorkspace()
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            self?.refreshDisplays()
        }
        for check in placementChecks.values { check.cancel() }
        placementChecks.removeAll()
        acceptedFlowFrames.removeAll()
        dismissSnapSuggestions()
        guard started else { return }
        if activeMode == .flow, permissions.accessibilityTrusted {
            reconcileFlow(force: true)
        }
    }

    private func preferencesDidChange() {
        if !preferences.workspace.restoreDisplays { recovery = DisplayRecovery() }
        if !preferences.workspace.tabPeek { tabBars?.clearPreview() }
        dismissSnapSuggestions()
        guard started else { return }
        exclusionEngine = WindowExclusionEngine(rules: preferences.exclusionRules)
        updateModifierDrag()
        if preferences.mode != activeMode {
            activeMode = preferences.mode
            modeDidChange()
        } else if activeMode == .flow, permissions.accessibilityTrusted {
            reconcileFlow(force: false)
        }
        startSwitcherIfNeeded()
        if preferences.dockPreviewEnabled || preferences.dockClickAction != .none {
            startDockPreviewIfNeeded()
        } else {
            dockPreview?.stop()
            dockPreview = nil
        }
        dockPreview?.preferencesDidChange()
    }

    private func modeDidChange() {
        for check in placementChecks.values { check.cancel() }
        placementChecks.removeAll()
        acceptedFlowFrames.removeAll()
        reloadShortcuts()
        flowLayouts.removeAll()
        floatingWindows.removeAll()
        snapGroups.removeAll()
        syncedFrames.removeAll()
        recovery = DisplayRecovery()
        maximizedFrames.removeAll()
        maximizedFlowTiled.removeAll()
        lastFocusedFlowWindow = nil
        managedFlowWindowCount = 0
        tabBars?.update([])
        if activeMode == .flow, permissions.accessibilityTrusted {
            lastFocusedFlowWindow = registry.focusedWindowID
            reconcileFlow(force: true)
        }
    }

    public func setMode(_ mode: Preferences.ManagementMode) {
        if preferences.mode == mode {
            preferencesDidChange()
        } else {
            preferences.mode = mode
        }
    }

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

    private var notificationTask: Task<Void, Never>?
    private func notifyWorkspace() {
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

    private func registryDidChange() {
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

    private var focusedRecord: WindowRegistry.WindowRecord? {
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

    private func ownerDisplayID(for frame: CGRect, among displays: [DisplayInfo]) -> UInt32? {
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

    private func eligibleWindows(on display: DisplayInfo, displays: [DisplayInfo]) -> [WindowRegistry.WindowRecord] {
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
    private func reconcileFlow(force: Bool) {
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

    private func updateTabBars() {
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

    private func locate(_ window: UUID, in displays: [DisplayInfo]) -> (display: DisplayInfo, tree: LayoutTree)? {
        for display in displays {
            if let tree = flowLayouts[display.id], tree.contains(window) {
                return (display, tree)
            }
        }
        return nil
    }

    // MARK: - Snap Assist actions

    public var focusedSnapWindowID: UUID? { registry.focusedWindowID }

    public func snapFocused(to preset: SnapPreset, window id: UUID? = nil) {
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
    public func snapWindow(_ id: UUID, to preset: SnapPreset) -> Bool {
        snapWindow(id, to: preset, interactive: false)
    }

    func dismissSnapSuggestions() {
        snapSuggestions?.dismiss()
        snapSuggestions = nil
    }

    @discardableResult
    func snapWindow(_ id: UUID, to preset: SnapPreset, interactive: Bool, dragDisplay: DisplayInfo? = nil) -> Bool {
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
    func focusWindow(_ id: UUID) -> Bool {
        registry.focus(id)
    }

    /// Maximizes a window to the display's usable area (respecting the outer margin), or restores
    /// its previous frame. In Auto Flow a tiled window is floated while maximized and re-tiled on restore.
    @discardableResult
    public func toggleMaximizeWindow(_ id: UUID) -> Bool {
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
    public func arrangeSnapWindows() {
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

    // MARK: - Auto Flow actions

    @discardableResult
    func focusNeighbor(_ direction: Direction) -> Bool {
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
    func moveFocused(_ direction: Direction) -> Bool {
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
    public func toggleFloat() -> Bool {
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
    public func toggleOrientation() -> Bool {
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
    public func balance() -> Bool {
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
    public func rotate(clockwise: Bool) -> Bool {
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
    public func flipAroundFocused() -> Bool {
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

    // MARK: - Tab Grouping actions

    struct TabGroupSnapshot {
        let key: String
        let frame: Rect
        let group: TabGroup
        let members: [WindowRegistry.WindowRecord]
    }

    func tabGroupSnapshots() -> [TabGroupSnapshot] {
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

    public struct ExclusionSeed: Identifiable, Sendable {
        public let id: UUID
        public let bundleIdentifier: String
        public let appName: String
        public let title: String
    }

    /// Open windows offered as seeds for an exclusion rule in Settings.
    public func exclusionSeeds() -> [ExclusionSeed] {
        registry.windowsInMRUOrder.map {
            ExclusionSeed(id: $0.id, bundleIdentifier: $0.bundleIdentifier, appName: $0.appName, title: $0.title)
        }
    }

    /// Lightweight description of a window that can be merged into a tab group.
    public struct TabCandidate: Identifiable, Sendable {
        public let id: UUID
        public let appName: String
        public let title: String
        public var displayTitle: String { title.isEmpty ? appName : title }
    }

    /// Windows on the same display that can be merged with the focused window into tabs.
    public func tabGroupingCandidates() -> [TabCandidate] {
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
    public func groupFocusedWindow(with other: UUID) -> Bool {
        guard let focused = registry.focusedWindowID else { return false }
        return groupWindows([focused, other], active: focused)
    }

    @discardableResult
    public func groupWindows(_ ids: [UUID], active: UUID? = nil) -> Bool {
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
    public func activateTab(_ window: UUID) -> Bool {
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
    public func reorderTabs(containing window: UUID, order: [UUID]) -> Bool {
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
    public func splitTabOut(_ window: UUID) -> Bool {
        splitTabOut(window, dropPoint: nil)
    }

    @discardableResult
    func splitTabOut(_ window: UUID, dropPoint: CGPoint?) -> Bool {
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
    public func splitFocusedTabOut() -> Bool {
        guard let focused = registry.focusedWindowID else { return false }
        return splitTabOut(focused)
    }

    /// Closes a window that belongs to a tab group, activating its next tab first when it is the active one.
    @discardableResult
    public func closeTabWindow(_ window: UUID) -> Bool {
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

    // MARK: - Layout Recipes

    private func refreshLayoutRecipes() {
        let outcome = layoutStore.load()
        layoutRecipes = outcome.recipes
        layoutWarnings = outcome.warnings
        guard outcome.warnings.isEmpty else {
            reloadShortcuts()
            return
        }
        var config = preferences.shortcutConfiguration
        let before = config
        config.pruneRecipeOverrides(validIDs: Set(outcome.recipes.map(\.id)))
        if config != before {
            preferences.shortcutConfiguration = config
        }
        reloadShortcuts()
    }

    private func inactiveTabMemberIDs() -> Set<UUID> {
        var inactive = Set<UUID>()
        for group in snapGroups { inactive.formUnion(group.members.filter { $0 != group.active }) }
        for tree in flowLayouts.values {
            for id in tree.windows {
                if let group = tree.tabGroup(containing: id), group.active != id {
                    inactive.insert(id)
                }
            }
        }
        return inactive
    }

    /// Captures the current visible window arrangement as a named, local JSON recipe.
    @discardableResult
    public func saveLayoutRecipe(named rawName: String, replace: Bool = false, launchMissingApps: Bool = false,
                                 now: Date = Date()) throws -> LayoutRecipe
    {
        guard permissions.accessibilityTrusted else { throw LayoutRecipeActionError.accessibilityRequired }
        let displays = Displays.current()
        guard !displays.isEmpty else { throw LayoutRecipeStoreError.emptyLayout }

        let inactiveTabs = inactiveTabMemberIDs()
        let visible = registry.windows.filter { record in
            !record.isMinimized && record.frame.width >= 20 && record.frame.height >= 20
                && !inactiveTabs.contains(record.id)
                && !isExcluded(record)
                && ownerDisplayID(for: record.frame, among: displays) != nil
        }
        let visibleIDs = Set(visible.map(\.id))

        // windowIndex is the 0-based position among that app's captured windows in MRU order.
        var appCounters: [String: Int] = [:]
        var indexByID: [UUID: Int] = [:]
        for record in registry.windowsInMRUOrder where visibleIDs.contains(record.id) {
            let index = appCounters[record.bundleIdentifier, default: 0]
            indexByID[record.id] = index
            appCounters[record.bundleIdentifier] = index + 1
        }

        let placed: [(WindowRegistry.WindowRecord, DisplayInfo)] = visible.compactMap { record in
            guard let displayID = ownerDisplayID(for: record.frame, among: displays),
                  let display = displays.first(where: { $0.id == displayID }) else { return nil }
            return (record, display)
        }
        let sorted = placed.sorted { lhs, rhs in
            let lf = lhs.0.frame, rf = rhs.0.frame
            let ld = lhs.1.frame, rd = rhs.1.frame
            if ld.minX != rd.minX { return ld.minX < rd.minX }
            if ld.minY != rd.minY { return ld.minY < rd.minY }
            if lf.minY != rf.minY { return lf.minY < rf.minY }
            if lf.minX != rf.minX { return lf.minX < rf.minX }
            if lhs.0.appName != rhs.0.appName { return lhs.0.appName < rhs.0.appName }
            if lhs.0.title != rhs.0.title { return lhs.0.title < rhs.0.title }
            return lhs.0.id.uuidString < rhs.0.id.uuidString
        }
        let placements: [Placement] = sorted.map { record, display in
            let usable = SnapEngine.availableRect(for: display, configuration: configuration(for: display))
            let matcher = WindowMatcher(bundleIdentifier: record.bundleIdentifier, appName: record.appName,
                                        title: record.title, windowIndex: indexByID[record.id] ?? 0)
            return Placement(matcher: matcher, display: DisplayReference(display: display),
                             normalizedFrame: NormalizedRect(clamping: Rect(record.frame), in: usable))
        }
        let recipe = try layoutStore.save(name: rawName, placements: placements, replace: replace, launchMissingApps: launchMissingApps, now: now)
        refreshLayoutRecipes()
        log.notice("Captured layout recipe “\(recipe.name, privacy: .private)” with \(placements.count) placements")
        return recipe
    }

    public func layoutRecipe(named rawName: String) throws -> LayoutRecipe {
        try layoutStore.recipe(named: rawName)
    }

    @discardableResult
    public func applyLayoutRecipe(named rawName: String, dryRun: Bool = false, launchOverride: Bool? = nil) async throws -> LayoutApplyReport {
        let recipe = try layoutStore.recipe(named: rawName)
        return try await apply(recipe: recipe, dryRun: dryRun, launchOverride: launchOverride)
    }

    /// Applies a recipe by id (used by the menu bar and recipe shortcuts). May launch missing apps.
    @discardableResult
    public func applyLayoutRecipe(id: UUID, dryRun: Bool = false, launchOverride: Bool? = nil) async -> LayoutApplyReport? {
        guard let recipe = layoutRecipes.first(where: { $0.id == id }) else { return nil }
        return try? await apply(recipe: recipe, dryRun: dryRun, launchOverride: launchOverride)
    }

    private func computePlan(recipe: LayoutRecipe) -> LayoutPlan {
        let displays = Displays.current()
        let inactiveTabs = inactiveTabMemberIDs()
        let candidates = registry.windowsInMRUOrder.filter { !inactiveTabs.contains($0.id) && !isExcluded($0) }.map { record in
            RecipeCandidate(id: record.id, bundleIdentifier: record.bundleIdentifier, appName: record.appName,
                            title: record.title, isMinimized: record.isMinimized)
        }
        return LayoutRecipePlanner.plan(
            recipe: recipe,
            candidates: candidates,
            displays: displays,
            configuration: configuration(),
            displayConfigurations: Dictionary(uniqueKeysWithValues: displays.map { ($0.id, configuration(for: $0)) })
        )
    }

    private func apply(recipe: LayoutRecipe, dryRun: Bool, launchOverride: Bool? = nil) async throws -> LayoutApplyReport {
        guard permissions.accessibilityTrusted else { throw LayoutRecipeActionError.accessibilityRequired }
        let provisional = computePlan(recipe: recipe)
        let shouldLaunch = launchOverride ?? recipe.launchMissingApps
        var launchedReports: [LaunchedAppReport] = []
        if shouldLaunch {
            launchedReports = await launchMissingApps(from: provisional, dryRun: dryRun)
        }
        return try await execute(recipe: recipe, plan: computePlan(recipe: recipe), dryRun: dryRun, launchedApps: launchedReports)
    }

    private struct PendingLaunch {
        let bundle: String
        let name: String
        let url: URL
        let action: RecipeOpenAction
    }

    enum RecipeOpenAction {
        case launch, reopen, skip

        static func resolve(running: Bool, hasWindow: Bool) -> Self {
            // A background app may have closed its last window. Ask it to reopen, but
            // never request extra windows for a partially matched multi-window recipe.
            if hasWindow { return .skip }
            return running ? .reopen : .launch
        }
    }

    private func launchMissingApps(from plan: LayoutPlan, dryRun: Bool) async -> [LaunchedAppReport] {
        var reports: [LaunchedAppReport] = []
        var pending: [PendingLaunch] = []
        var seen = Set<String>()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let windowed = Set(registry.windows.map(\.bundleIdentifier))
        for missing in plan.missing where missing.reason == .missingWindow {
            let bundle = missing.bundleIdentifier
            guard !bundle.isEmpty, seen.insert(bundle).inserted else { continue }
            let name = missing.appName.isEmpty ? bundle : missing.appName
            let action = RecipeOpenAction.resolve(running: running.contains(bundle), hasWindow: windowed.contains(bundle))
            if action == .skip {
                reports.append(LaunchedAppReport(outcome: "alreadyRunning", bundleIdentifier: bundle, appName: name, detail: nil))
                continue
            }
            if exclusionEngine.rules.contains(where: { $0.enabled && $0.bundleIdentifier == bundle }) {
                reports.append(LaunchedAppReport(outcome: "excluded", bundleIdentifier: bundle, appName: name, detail: "Excluded by a Windowry rule"))
                continue
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
                reports.append(LaunchedAppReport(outcome: "notInstalled", bundleIdentifier: bundle, appName: name, detail: "App is not installed"))
                continue
            }
            pending.append(PendingLaunch(bundle: bundle, name: name, url: url, action: action))
        }
        if dryRun {
            return pending.map {
                LaunchedAppReport(outcome: $0.action == .reopen ? "wouldReopen" : "wouldLaunch",
                                  bundleIdentifier: $0.bundle, appName: $0.name, detail: nil)
            }
        }
        guard !pending.isEmpty else { return reports }
        isApplyingRecipe = true
        defer { isApplyingRecipe = false }
        var launchErrors: [String: String] = [:]
        await withTaskGroup(of: (String, Error?).self) { group in
            for item in pending {
                group.addTask {
                    do {
                        let configuration = NSWorkspace.OpenConfiguration()
                        configuration.activates = item.action == .reopen
                        configuration.createsNewApplicationInstance = false
                        try await NSWorkspace.shared.openApplication(at: item.url, configuration: configuration)
                        return (item.bundle, nil)
                    } catch {
                        return (item.bundle, error)
                    }
                }
            }
            for await (bundle, error) in group {
                if let error { launchErrors[bundle] = error.localizedDescription }
            }
        }
        for item in pending {
            if let error = launchErrors[item.bundle] {
                reports.append(LaunchedAppReport(outcome: "failed", bundleIdentifier: item.bundle, appName: item.name, detail: error))
            } else {
                reports.append(LaunchedAppReport(outcome: item.action == .reopen ? "reopened" : "launched",
                                                 bundleIdentifier: item.bundle, appName: item.name, detail: nil))
            }
        }
        // Wait for windows of successfully launched apps concurrently (single cancellable timeout each).
        let launched = pending.filter { launchErrors[$0.bundle] == nil }
        if !launched.isEmpty { registry.refresh() }
        var opened: [String: Bool] = [:]
        await withTaskGroup(of: (String, Bool).self) { group in
            for item in launched {
                group.addTask { [registry] in
                    let ok = await registry.waitForWindow(bundleIdentifier: item.bundle, timeout: 5)
                    return (item.bundle, ok)
                }
            }
            for await (bundle, ok) in group { opened[bundle] = ok }
        }
        for index in reports.indices where reports[index].outcome == "launched" || reports[index].outcome == "reopened" {
            if opened[reports[index].bundleIdentifier] == false {
                let old = reports[index]
                reports[index] = LaunchedAppReport(outcome: "noWindow", bundleIdentifier: old.bundleIdentifier, appName: old.appName,
                                                   detail: "No window appeared within 5 seconds")
            }
        }
        return reports
    }

    /// Preserve the outer gap where possible. If even the visible area is too small, keep the title bar reachable.
    static func recipeFrame(target: CGRect, actualSize: CGSize, usable: CGRect, visible: CGRect) -> CGRect {
        WindowArea.fit(target: target, size: actualSize, usable: usable, visible: visible)
    }

    private func execute(recipe: LayoutRecipe, plan: LayoutPlan, dryRun: Bool, launchedApps: [LaunchedAppReport]) async throws -> LayoutApplyReport {
        guard !dryRun, !plan.moves.isEmpty else {
            return LayoutApplyReport(plan: plan, appliedWindowIDs: [], failures: [], adjustments: [], launchedApps: launchedApps)
        }

        // In Auto Flow, recipe participants become floating so reconciliation cannot move them back.
        if activeMode == .flow {
            var changed = false
            for displayID in Array(flowLayouts.keys) {
                guard var tree = flowLayouts[displayID] else { continue }
                var treeChanged = false
                for move in plan.moves where tree.contains(move.windowID) {
                    floatingWindows.insert(move.windowID)
                    tree.remove(move.windowID)
                    treeChanged = true
                }
                if treeChanged {
                    flowLayouts[displayID] = tree
                    changed = true
                }
            }
            if changed {
                reconcileFlow(force: true)
            }
        }
        for move in plan.moves where maximizedFrames.removeValue(forKey: move.windowID) != nil {
            maximizedFlowTiled.remove(move.windowID)
        }

        let displays = Displays.current()
        for move in plan.moves {
            placementChecks.removeValue(forKey: move.windowID)?.cancel()
            guard let display = displays.first(where: { $0.id == move.displayID }) else { continue }
            let area = WindowArea(display: display, config: configuration(for: display, window: move.windowID))
            registry.setFrame(area.requested(move.target.cgRect), for: move.windowID)
        }
        // AX can acknowledge a resize before an app enforces its minimum size.
        // Let all windows settle together, then read actual frames instead of cached targets.
        try await Task.sleep(for: .milliseconds(120))
        var corrections = Set<UUID>()
        var measured: [UUID: CGRect] = [:]
        for move in plan.moves {
            guard let display = displays.first(where: { $0.id == move.displayID }),
                  let frame = registry.measuredFrame(move.windowID), !frame.isEmpty else { continue }
            let usable = SnapEngine.availableRect(for: display, configuration: configuration(for: display, window: move.windowID)).cgRect
            let expected = Self.recipeFrame(
                target: move.target.cgRect,
                actualSize: frame.size,
                usable: usable,
                visible: display.visibleFrame.cgRect
            )
            if !usable.contains(frame), frame.origin != expected.origin {
                registry.move(move.windowID, to: expected.origin)
                corrections.insert(move.windowID)
            } else {
                measured[move.windowID] = frame
            }
        }
        if !corrections.isEmpty { try await Task.sleep(for: .milliseconds(100)) }

        var applied: [UUID] = []
        var failures: [String] = []
        var adjustments: [String] = []
        for move in plan.moves {
            let id = move.windowID
            let actual = corrections.contains(id) ? registry.measuredFrame(id) : measured[id]
            guard let display = displays.first(where: { $0.id == move.displayID }),
                  let actual, !actual.isEmpty, display.visibleFrame.cgRect.contains(actual)
            else {
                failures.append("Could not verify that \(move.appName) fits on the display.")
                continue
            }
            let target = move.target.cgRect
            let expected = Self.recipeFrame(target: target, actualSize: actual.size,
                                            usable: SnapEngine.availableRect(
                                                for: display,
                                                configuration: configuration(for: display, window: move.windowID)
                                            ).cgRect,
                                            visible: display.visibleFrame.cgRect)
            guard abs(actual.minX - expected.minX) <= 1, abs(actual.minY - expected.minY) <= 1 else {
                failures.append("Could not position \(move.appName) at the requested location.")
                continue
            }
            if abs(actual.width - target.width) > 1 || abs(actual.height - target.height) > 1 {
                adjustments.append("\(move.appName) used \(Int(actual.width)) × \(Int(actual.height)) points to fit its window constraints.")
            }
            applied.append(id)
        }
        let report = LayoutApplyReport(
            plan: plan,
            appliedWindowIDs: applied,
            failures: failures,
            adjustments: adjustments,
            launchedApps: launchedApps
        )
        log
            .notice(
                "Recipe “\(recipe.name, privacy: .private)” applied: moved=\(applied.count) missing=\(plan.missing.count) failed=\(failures.count) launched=\(launchedApps.count)"
            )
        return report
    }

    @discardableResult
    public func renameLayoutRecipe(id: UUID, to rawName: String) throws -> LayoutRecipe {
        let recipe = try layoutStore.rename(id: id, to: rawName)
        refreshLayoutRecipes()
        return recipe
    }

    @discardableResult
    public func renameLayoutRecipe(named rawName: String, to newName: String) throws -> LayoutRecipe {
        let existing = try layoutStore.recipe(named: rawName)
        return try renameLayoutRecipe(id: existing.id, to: newName)
    }

    public func deleteLayoutRecipe(id: UUID) throws {
        try layoutStore.delete(id: id)
        refreshLayoutRecipes()
    }

    public func deleteLayoutRecipe(named rawName: String) throws {
        let existing = try layoutStore.recipe(named: rawName)
        try deleteLayoutRecipe(id: existing.id)
    }

    public func revealLayoutsFolder() {
        try? layoutStore.ensureDirectory()
        NSWorkspace.shared.activateFileViewerSelecting([layoutStore.directory])
    }

    // MARK: - Hot keys

    private func perform(shortcut target: ShortcutTarget) {
        dismissSnapSuggestions()
        switch target {
        case let .builtin(action):
            perform(hotKey: action)
        case let .recipe(id):
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let report = await applyLayoutRecipe(id: id, dryRun: false) {
                    self.log
                        .notice(
                            "Recipe shortcut applied: moved=\(report.movedCount) missing=\(report.plan.missing.count) failed=\(report.failures.count) launched=\(report.launchedApps.count)"
                        )
                } else {
                    self.log.error("Recipe shortcut target no longer exists")
                }
            }
        }
    }

    private func perform(hotKey action: ShortcutAction) {
        log.notice("Performing hotkey \(action.rawValue, privacy: .public) in mode \(self.activeMode.rawValue, privacy: .public)")
        switch action {
        case .arrowLeft: performArrow(.left)
        case .previousDisplay: cycleDisplay(-1)
        case .nextDisplay: cycleDisplay(1)
        case .arrowRight: performArrow(.right)
        case .arrowUp: performArrow(.up)
        case .arrowDown: performArrow(.down)
        case .moveLeft: moveFocused(.left)
        case .moveRight: moveFocused(.right)
        case .moveUp: moveFocused(.up)
        case .moveDown: moveFocused(.down)
        case .topEighth1, .topEighth2, .topEighth3, .topEighth4, .bottomEighth1, .bottomEighth2, .bottomEighth3, .bottomEighth4:
            if let preset = action.eighthPreset { snapFocused(to: preset) }
        case .fill: snapFocused(to: .fill)
        case .quarterTopLeft: snapFocused(to: .topLeftQuarter)
        case .quarterTopRight: snapFocused(to: .topRightQuarter)
        case .quarterBottomLeft: snapFocused(to: .bottomLeftQuarter)
        case .quarterBottomRight: snapFocused(to: .bottomRightQuarter)
        case .toggleFloat: toggleFloat()
        case .toggleOrientation: toggleOrientation()
        case .balance: balance()
        }
    }

    private func performArrow(_ direction: Direction) {
        switch activeMode {
        case .snap:
            snapFocused(to: Self.snapPreset(for: direction))
        case .flow:
            focusNeighbor(direction)
        case .off:
            NSSound.beep()
        }
    }

    private static func snapPreset(for direction: Direction) -> SnapPreset {
        switch direction {
        case .left: return .leftHalf
        case .right: return .rightHalf
        case .up: return .topHalf
        case .down: return .bottomHalf
        }
    }
}

extension WindowryCoordinator {
    private func updateModifierDrag() {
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

    private func centerIfNeeded(_ record: WindowRegistry.WindowRecord) {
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

    /// Verify once after the client has processed the resize. A newer placement supersedes the old one.
    @discardableResult
    func place(_ target: CGRect, for id: UUID, flow: Bool = false, synchronizeGroup: Bool = true) -> Bool {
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
            if synchronizeGroup, !flow { completedMove(id, frame: fitted) }
            return true
        }
        // Move the other tabs in this event turn. Only propagate a second time if the
        // application subsequently enforces a different frame.
        let propagated = written && !flow && synchronizeGroup && alignSnapGroup(active: id, frame: requested)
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
            if flow { acceptedFlowFrames[id] = (target, frame) }
            else if activeMode == .snap {
                completedMove(id, frame: frame, alreadyAligned: propagated && frame == requested)
            }
        }
        return written
    }

    private func completedMove(_ id: UUID, frame: CGRect, alreadyAligned: Bool = false) {
        guard activeMode == .snap, !isApplyingRecipe else { return }
        if monitors.count > 1, preferences.workspace.restoreDisplays, reconnectTask == nil,
           let display = Displays.display(containing: frame), let monitor = monitors.first(where: { $0.display.id == display.id })
        {
            recovery.current[id] = .init(key: monitor.id, normalized: NormalizedRect(clamping: Rect(frame), in: display.visibleFrame))
        }
        if !alreadyAligned { alignSnapGroup(active: id, frame: frame) }
        notifyWorkspace()
    }

    @discardableResult
    private func alignSnapGroup(active id: UUID, frame: CGRect) -> Bool {
        guard activeMode == .snap, !isApplyingRecipe,
              let group = snapGroups.first(where: { $0.active == id }) else { return false }
        syncedFrames[id] = frame
        var aligned = true
        for member in group.members where member != id {
            guard let item = registry.window(member), canManipulate(item), item.frame != frame else { continue }
            if !place(frame, for: member, synchronizeGroup: false) { aligned = false }
        }
        updateTabBars()
        return aligned
    }

    func finishFloatingDrag(id: UUID, frame: CGRect) {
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

extension WindowryCoordinator {
    private func profileFor(_ display: DisplayInfo) -> DisplayProfile? {
        guard let key = monitors.first(where: { $0.display.id == display.id })?.id else { return nil }
        return preferences.workspace.profiles[key]
    }

    private func rememberFrames() {
        guard activeMode == .snap, preferences.workspace.restoreDisplays, reconnectTask == nil, monitors.count > 1, !isUserDraggingWindow,
              Set(Displays.current().map(\.id)) == Set(monitors.map(\.display.id)) else { return }
        let displays = monitors.map(\.display)
        for item in registry.windows where item.isOnScreen && !isExcluded(item) {
            guard let id = ownerDisplayID(for: item.frame, among: displays),
                  let monitor = monitors.first(where: { $0.display.id == id }) else { continue }
            recovery.current[item.id] = .init(
                key: monitor.id,
                normalized: NormalizedRect(clamping: Rect(item.frame), in: monitor.display.visibleFrame)
            )
        }
        recovery.current = recovery.current.filter { registry.window($0.key) != nil }
    }

    private func refreshDisplays() {
        reconnectTask = nil
        monitors = Displays.current().map { Monitor(id: Monitor.key($0.id), display: $0) }
        guard !monitors.isEmpty else { return }
        if activeMode == .flow { reconcileFlow(force: true); return }
        guard activeMode == .snap, preferences.workspace.restoreDisplays, permissions.accessibilityTrusted else { return }
        let returning = recovery.changes(connected: Set(monitors.map(\.id)), live: Set(registry.windows.map(\.id)))
        for (id, previous) in returning {
            guard let dest = monitors.first(where: { $0.id == previous.key }), let item = registry.window(id), canManipulate(item) else { continue }
            place(previous.normalized.rect(in: dest.display.visibleFrame).cgRect, for: id, synchronizeGroup: false)
        }
        rememberFrames()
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

    private func syncTabs() {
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

    private func ruleFor(_ item: WindowRegistry.WindowRecord) -> PlacementRule? {
        preferences.workspace.rules.first { $0.action != .group && $0.matches(item.bundleIdentifier, item.title) }
    }

    private func apply(_ rule: PlacementRule, to item: WindowRegistry.WindowRecord) {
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
