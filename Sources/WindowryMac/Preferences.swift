// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Combine
import Foundation
import WindowryKit

/// Appearance of the Window Switcher overlay.
public enum SwitcherStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case horizontal
    case vertical

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .horizontal: return "Horizontal"
        case .vertical: return "Vertical (with Search)"
        }
    }

    public func instructions(for options: WorkspaceOptions) -> String {
        let keys = options.switcherShortcuts
        switch self {
        case .horizontal:
            let finish = options.sticky ? "Press Return or click a window to switch." : "Release the modifier key to switch."
            return "\(keys) \(finish)"
        case .vertical:
            return "\(keys) Release the modifier key, type to search, then press Return."
        }
    }
}

/// Card size for the Dock hover preview panel.
public enum DockPreviewSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case standard
    case large

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .compact: return "Small"
        case .standard: return "Medium"
        case .large: return "Large"
        }
    }

    /// Width of one window card in points. Thumbnails use a 16:10-ish area below it.
    public var cardWidth: CGFloat {
        switch self {
        case .compact: return 168
        case .standard: return 212
        case .large: return 264
        }
    }
}

/// What clicking a running app's Dock icon does while Windowry is running.
public enum DockClickAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case minimizeCurrent
    case minimizeSingleWindow

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "Do nothing (macOS default)"
        case .minimizeCurrent: return "Minimize the current window"
        case .minimizeSingleWindow: return "Minimize single-window apps only"
        }
    }

    public var summary: String {
        switch self {
        case .none:
            return "Clicking a Dock icon keeps macOS's normal behaviour: bring the app or window forward."
        case .minimizeCurrent:
            return "Clicking a running app's Dock icon minimizes its current (or most recently used) window, even across Spaces."
        case .minimizeSingleWindow:
            return "Clicking a Dock icon minimizes its window only when the app has exactly one window; multi-window apps keep the normal macOS behaviour."
        }
    }
}

/// User-facing settings persisted locally in UserDefaults.
@MainActor
public final class Preferences: ObservableObject {
    public enum ManagementMode: String, Codable, CaseIterable, Identifiable {
        case snap
        case flow
        case off

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .snap: return "Snap Assist"
            case .flow: return "Auto Flow"
            case .off: return "Off"
            }
        }

        public var summary: String {
            switch self {
            case .snap: return "Place windows with shortcuts or the menu. Nothing moves until you ask."
            case .flow: return "Windowry automatically arranges windows into tiles as you open and close them."
            case .off: return "Drag snapping, automatic tiling and arrangement shortcuts are paused. Menu commands remain available."
            }
        }

        func acceptsShortcut(_ action: ShortcutAction) -> Bool {
            self != .off && (self == .flow || action.group != .autoFlow)
        }

        public var symbolName: String {
            switch self {
            case .snap: return "rectangle.split.2x1"
            case .flow: return "rectangle.split.3x3"
            case .off: return "pause.circle"
            }
        }
    }

    private enum Key {
        static let workspace = "workspaceOptions"
        static let mode = "managementMode"
        static let innerGap = "innerGap"
        static let outerGap = "outerGap"
        static let minimumWidth = "minimumWidth"
        static let minimumHeight = "minimumHeight"
        static let windowBoundary = "windowBoundary"
        static let windowModifier = "windowModifier"
        static let centerNewWindows = "centerNewWindows"
        static let onboardingCompleted = "onboardingCompleted"
        static let legacyExcludedBundleIDs = "excludedBundleIDs"
        static let exclusionRules = "exclusionRules"
        static let hideExcludedFromOverviews = "hideExcludedFromOverviews"
        static let snapSuggestionsEnabled = "snapSuggestionsEnabled"
        static let suggestMinimizedWindows = "suggestMinimizedWindows"
        static let suggestOtherDisplays = "suggestOtherDisplays"
        static let continueSnapSuggestions = "continueSnapSuggestions"
        static let dragToEdgeSnapEnabled = "dragToEdgeSnapEnabled"
        static let switcherEnabled = "switcherEnabled"
        static let switcherStyle = "switcherStyle"
        static let dockPreviewEnabled = "dockPreviewEnabled"
        static let dockPreviewSize = "dockPreviewSize"
        static let dockPreviewOnlyMultiWindow = "dockPreviewOnlyMultiWindow"
        static let dockClickAction = "dockClickAction"
        static let shortcutConfiguration = "shortcutConfiguration"
    }

    private let defaults: UserDefaults

    /// Called after any persisted preference changes. The coordinator reacts to it.
    var onChange: (() -> Void)?

    @Published public var workspace: WorkspaceOptions {
        didSet {
            if let data = try? JSONEncoder().encode(workspace) { defaults.set(data, forKey: Key.workspace) }
            onChange?()
        }
    }

    @Published public var mode: ManagementMode {
        didSet {
            defaults.set(mode.rawValue, forKey: Key.mode)
            onChange?()
        }
    }

    public func setSpacing(gap: Double, margin: Double) {
        guard innerGap != gap || outerGap != margin else { return }
        let callback = onChange
        onChange = nil
        innerGap = gap
        outerGap = margin
        onChange = callback
        callback?()
    }

    @Published public var innerGap: Double {
        didSet {
            defaults.set(innerGap, forKey: Key.innerGap)
            onChange?()
        }
    }

    @Published public var outerGap: Double {
        didSet {
            defaults.set(outerGap, forKey: Key.outerGap)
            onChange?()
        }
    }

    @Published public var minimumWidth: Double {
        didSet {
            defaults.set(minimumWidth, forKey: Key.minimumWidth)
            onChange?()
        }
    }

    @Published public var minimumHeight: Double {
        didSet {
            defaults.set(minimumHeight, forKey: Key.minimumHeight)
            onChange?()
        }
    }

    @Published public var windowBoundary: WindowBoundary {
        didSet {
            defaults.set(windowBoundary.rawValue, forKey: Key.windowBoundary)
            onChange?()
        }
    }

    @Published public var windowModifier: WindowModifier {
        didSet {
            defaults.set(windowModifier.rawValue, forKey: Key.windowModifier)
            onChange?()
        }
    }

    @Published public var centerNewWindows: Bool {
        didSet {
            defaults.set(centerNewWindows, forKey: Key.centerNewWindows)
            onChange?()
        }
    }

    @Published public var onboardingCompleted: Bool {
        didSet {
            defaults.set(onboardingCompleted, forKey: Key.onboardingCompleted)
            onChange?()
        }
    }

    /// Rules that make Windowry ignore windows for layout management (and optionally overviews).
    @Published public var exclusionRules: [ExclusionRule] {
        didSet {
            guard oldValue != exclusionRules else { return }
            if let data = try? JSONEncoder().encode(exclusionRules) {
                defaults.set(data, forKey: Key.exclusionRules)
            }
            onChange?()
        }
    }

    /// When true, excluded windows are also omitted from Window Switcher and Dock Preview.
    @Published public var hideExcludedFromOverviews: Bool {
        didSet {
            defaults.set(hideExcludedFromOverviews, forKey: Key.hideExcludedFromOverviews)
            onChange?()
        }
    }

    @Published public var switcherEnabled: Bool {
        didSet {
            defaults.set(switcherEnabled, forKey: Key.switcherEnabled)
            onChange?()
        }
    }

    @Published public var switcherStyle: SwitcherStyle {
        didSet {
            defaults.set(switcherStyle.rawValue, forKey: Key.switcherStyle)
            onChange?()
        }
    }

    @Published public var snapSuggestionsEnabled: Bool {
        didSet {
            defaults.set(snapSuggestionsEnabled, forKey: Key.snapSuggestionsEnabled)
            onChange?()
        }
    }

    @Published public var suggestMinimizedWindows: Bool {
        didSet {
            defaults.set(suggestMinimizedWindows, forKey: Key.suggestMinimizedWindows)
            onChange?()
        }
    }

    @Published public var suggestOtherDisplays: Bool {
        didSet {
            defaults.set(suggestOtherDisplays, forKey: Key.suggestOtherDisplays)
            onChange?()
        }
    }

    @Published public var continueSnapSuggestions: Bool {
        didSet {
            defaults.set(continueSnapSuggestions, forKey: Key.continueSnapSuggestions)
            onChange?()
        }
    }

    /// When true, dragging a window to a screen edge shows a preview and snaps on release.
    @Published public var dragToEdgeSnapEnabled: Bool {
        didSet {
            defaults.set(dragToEdgeSnapEnabled, forKey: Key.dragToEdgeSnapEnabled)
            onChange?()
        }
    }

    /// When true, hovering an app's Dock icon shows its window previews.
    @Published public var dockPreviewEnabled: Bool {
        didSet {
            defaults.set(dockPreviewEnabled, forKey: Key.dockPreviewEnabled)
            onChange?()
        }
    }

    @Published public var dockPreviewSize: DockPreviewSize {
        didSet {
            defaults.set(dockPreviewSize.rawValue, forKey: Key.dockPreviewSize)
            onChange?()
        }
    }

    /// When true, Dock previews appear only for apps that have two or more windows.
    @Published public var dockPreviewOnlyMultiWindow: Bool {
        didSet {
            defaults.set(dockPreviewOnlyMultiWindow, forKey: Key.dockPreviewOnlyMultiWindow)
            onChange?()
        }
    }

    /// Optional click-to-minimize behaviour on Dock icons.
    @Published public var dockClickAction: DockClickAction {
        didSet {
            defaults.set(dockClickAction.rawValue, forKey: Key.dockClickAction)
            onChange?()
        }
    }

    /// User overrides for global shortcuts; absent entries use built-in defaults.
    @Published public var shortcutConfiguration: ShortcutConfiguration {
        didSet {
            guard oldValue != shortcutConfiguration else { return }
            if let data = try? shortcutConfiguration.encoded() {
                defaults.set(data, forKey: Key.shortcutConfiguration)
            }
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Key.workspace), let decoded = try? JSONDecoder().decode(WorkspaceOptions.self, from: data),
           decoded.valid
        {
            workspace = decoded
        } else { workspace = WorkspaceOptions() }
        mode = ManagementMode(rawValue: defaults.string(forKey: Key.mode) ?? "") ?? .snap
        innerGap = defaults.object(forKey: Key.innerGap) as? Double ?? 8
        outerGap = defaults.object(forKey: Key.outerGap) as? Double ?? 4
        minimumWidth = min(1600, max(120, defaults.object(forKey: Key.minimumWidth) as? Double ?? 200))
        minimumHeight = min(1200, max(80, defaults.object(forKey: Key.minimumHeight) as? Double ?? 140))
        windowBoundary = WindowBoundary(rawValue: defaults.string(forKey: Key.windowBoundary) ?? "") ?? .free
        windowModifier = WindowModifier(rawValue: defaults.string(forKey: Key.windowModifier) ?? "") ?? .off
        centerNewWindows = defaults.bool(forKey: Key.centerNewWindows)
        onboardingCompleted = defaults.bool(forKey: Key.onboardingCompleted)
        if let data = defaults.data(forKey: Key.exclusionRules),
           let decoded = try? JSONDecoder().decode([ExclusionRule].self, from: data)
        {
            exclusionRules = decoded
        } else {
            let legacy = defaults.stringArray(forKey: Key.legacyExcludedBundleIDs) ?? []
            let migrated = ExclusionRule.migrated(from: legacy) { bundleID in
                NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID })?.localizedName
            }
            if !migrated.isEmpty, let data = try? JSONEncoder().encode(migrated) {
                defaults.set(data, forKey: Key.exclusionRules)
            }
            defaults.removeObject(forKey: Key.legacyExcludedBundleIDs)
            exclusionRules = migrated
        }
        hideExcludedFromOverviews = defaults.object(forKey: Key.hideExcludedFromOverviews) as? Bool ?? false
        snapSuggestionsEnabled = defaults.object(forKey: Key.snapSuggestionsEnabled) as? Bool ?? true
        suggestMinimizedWindows = defaults.object(forKey: Key.suggestMinimizedWindows) as? Bool ?? false
        suggestOtherDisplays = defaults.object(forKey: Key.suggestOtherDisplays) as? Bool ?? false
        continueSnapSuggestions = defaults.object(forKey: Key.continueSnapSuggestions) as? Bool ?? true
        dragToEdgeSnapEnabled = defaults.object(forKey: Key.dragToEdgeSnapEnabled) as? Bool ?? true
        switcherEnabled = defaults.object(forKey: Key.switcherEnabled) as? Bool ?? true
        switcherStyle = SwitcherStyle(rawValue: defaults.string(forKey: Key.switcherStyle) ?? "") ?? .horizontal
        dockPreviewEnabled = defaults.object(forKey: Key.dockPreviewEnabled) as? Bool ?? true
        dockPreviewSize = DockPreviewSize(rawValue: defaults.string(forKey: Key.dockPreviewSize) ?? "") ?? .standard
        dockPreviewOnlyMultiWindow = defaults.object(forKey: Key.dockPreviewOnlyMultiWindow) as? Bool ?? false
        dockClickAction = DockClickAction(rawValue: defaults.string(forKey: Key.dockClickAction) ?? "") ?? .none
        if let data = defaults.data(forKey: Key.shortcutConfiguration), let saved = ShortcutConfiguration.decode(from: data) {
            shortcutConfiguration = saved
        } else {
            shortcutConfiguration = ShortcutConfiguration()
        }
    }
}
