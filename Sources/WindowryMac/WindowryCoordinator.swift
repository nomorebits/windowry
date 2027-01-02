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

    public var summary: String {
        switch outcome {
        case "wouldLaunch": "Would launch \(appName)"
        case "wouldReopen": "Would reopen \(appName)"
        case "excluded": "\(appName) is excluded by a rule."
        case "notInstalled": "\(appName) is not installed."
        case "alreadyRunning": "\(appName) already has a window. Open any additional windows manually."
        case "noWindow": "\(appName) did not open a window within five seconds."
        case "failed": "Couldn’t open \(appName). \(detail ?? "")"
        case "reopened": "Reopened \(appName)"
        default: "Launched \(appName)"
        }
    }
}

public struct LayoutApplyReport: Sendable {
    public let plan: LayoutPlan
    public let appliedWindowIDs: [UUID]
    public let failures: [String]
    public let adjustments: [String]
    public let launchedApps: [LaunchedAppReport]

    public var movedCount: Int { appliedWindowIDs.count }
    public func count(dryRun: Bool) -> Int { dryRun ? plan.moves.count : movedCount }
}

public enum LayoutRecipeActionError: LocalizedError {
    case accessibilityRequired
    case busy, notFound, modeChanged

    public var errorDescription: String? {
        switch self {
        case .accessibilityRequired:
            return "Accessibility access is required to save or apply layout recipes."
        case .notFound: return "That layout recipe no longer exists."
        case .modeChanged: return "The arrangement mode changed. Preview the layout again."
        case .busy: return "A layout operation is already in progress."
        }
    }
}

/// The brain of Windowry: turns Accessibility snapshots into snap/flow layouts and back.
@MainActor
public final class WindowryCoordinator: ObservableObject {
    public let preferences: Preferences
    public let permissions: PermissionsManager
    let registry = WindowRegistry()

    @Published public internal(set) var managedFlowWindowCount = 0
    /// Built-in or recipe shortcuts Carbon refused to register on the last apply (OSStatus).
    @Published public private(set) var shortcutRegistrationErrors: [ShortcutTarget: Int32] = [:]
    /// Controls macOS's own built-in drag tiling so it does not compete with Windowry.
    public let macOSTiling = MacOSTilingManager()
    public let launchAtLogin = LaunchAtLoginManager()
    /// Saved layout recipes, sorted by name, and any unreadable-file warnings from the last load.
    @Published public internal(set) var layoutRecipes: [LayoutRecipe] = []
    @Published public internal(set) var layoutWarnings: [String] = []

    private let hotKeys = GlobalHotKeyCenter()
    let layoutStore = LayoutRecipeStore()
    var exclusionEngine = WindowExclusionEngine(rules: [])
    private var menuTracking = false
    private var suggestionTracking = false
    var snapSuggestions: SnapSuggestionController?
    var modifierDrag: ModifierDrag?
    @Published public internal(set) var modifierUnavailable = false
    var placementChecks: [UUID: Task<Void, Never>] = [:]
    var acceptedFlowFrames: [UUID: (requested: CGRect, actual: CGRect)] = [:]
    private var dragSnap: DragSnapController?
    @Published public internal(set) var monitors: [Monitor] = []
    var recovery = DisplayRecovery()
    var reconnectTask: Task<Void, Never>?
    private var controlServer: ControlServer?
    private var switcher: WindowSwitcherController?
    var dockPreview: DockPreviewController?
    var isUserDraggingWindow = false
    let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "coordinator")

    /// Per-display Auto Flow layouts keyed by CGDirectDisplayID.
    var flowLayouts: [UInt32: LayoutTree] = [:]
    /// Windows deliberately outside Auto Flow (floating) or snapped manually in Flow.
    var floatingWindows: Set<UUID> = []
    /// Pre-maximize frames for windows currently maximized from Dock preview / CLI, and which of
    /// those were tiled in Auto Flow (restoring returns them to the layout).
    var maximizedFrames: [UUID: CGRect] = [:]
    var maximizedFlowTiled: Set<UUID> = []
    var lastFocusedFlowWindow: UUID?
    var activeMode: Preferences.ManagementMode
    private var isRecordingShortcut = false
    struct RecipeUndo {
        let mode: Preferences.ManagementMode
        let frames: [UUID: CGRect]
        let floating: Set<UUID>
        let layouts: [UInt32: LayoutTree]
    }

    var recipeUndo: RecipeUndo?
    @Published public internal(set) var canUndoLayout = false
    var recipeOperationInProgress = false
    var restoreDisplayTask: Task<Void, Never>?

    var isApplyingRecipe = false
    var notificationTask: Task<Void, Never>?
    var started = false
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
    func reloadShortcuts() {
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

    isolated deinit {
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
            registry.stop()
            flowLayouts.removeAll()
            floatingWindows.removeAll()
            recovery = DisplayRecovery()
            maximizedFrames.removeAll()
            maximizedFlowTiled.removeAll()
            lastFocusedFlowWindow = nil
            managedFlowWindowCount = 0
        }
    }

    private func screenParametersDidChange() {
        notifyWorkspace()
        restoreDisplayTask?.cancel()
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
        recovery = DisplayRecovery()
        maximizedFrames.removeAll()
        maximizedFlowTiled.removeAll()
        lastFocusedFlowWindow = nil
        managedFlowWindowCount = 0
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

    // MARK: - Hot keys

    private func perform(shortcut target: ShortcutTarget) {
        dismissSnapSuggestions()
        switch target {
        case let .builtin(action):
            perform(hotKey: action)
        case let .recipe(id):
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let report = try await applyLayoutRecipe(id: id)
                    self.log
                        .notice(
                            "Recipe shortcut applied: moved=\(report.movedCount) missing=\(report.plan.missing.count) failed=\(report.failures.count) launched=\(report.launchedApps.count)"
                        )
                } catch {
                    self.log.error("Recipe shortcut failed: \(error.localizedDescription, privacy: .private)")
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
