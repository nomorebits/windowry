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
import WindowryMac

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let preferences: Preferences
    private let permissions: PermissionsManager
    private let coordinator: WindowryCoordinator
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var settingsNavigation = SettingsNavigation()
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    // The status menu is built once. Opening it only refreshes lightweight state (titles,
    // enabled flags, checkmarks and short dynamic lists) instead of recreating every item.
    private var headerMenuItem: NSMenuItem?
    private var accessibilityWarningItem: NSMenuItem?
    private var openAccessibilityItem: NSMenuItem?
    private var modeMenuItems: [(mode: Preferences.ManagementMode, item: NSMenuItem)] = []
    private var snapMenuItems: [(preset: SnapPreset, item: NSMenuItem)] = []
    private var arrangeMenuItem: NSMenuItem?
    private var flowMenuItems: [NSMenuItem] = []
    private let destinationMenu = NSMenu()
    private var destinationItem: NSMenuItem?
    private var managedCountMenuItem: NSMenuItem?
    private var layoutsMenu: NSMenu?
    private var saveLayoutItem: NSMenuItem?
    private var noLayoutsItem: NSMenuItem?
    private var layoutRecipeMenuItems: [NSMenuItem] = []
    private var layoutRecipeSignature: [String] = []

    override init() {
        let prefs = Preferences()
        let perms = PermissionsManager()
        preferences = prefs
        permissions = perms
        coordinator = WindowryCoordinator(preferences: prefs, permissions: perms)
        super.init()
    }

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        coordinator.start()
        setUpStatusItem()
        if CommandLine.arguments.contains("--settings") {
            showSettings()
        } else if !preferences.onboardingCompleted {
            showOnboarding()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// The standard undo:/redo: actions are implemented by text views down the responder chain;
    /// declaring them here keeps the hidden Edit menu type-safe and gives the chain a final target.
    @objc private func undo(_ sender: Any?) {}

    @objc private func redo(_ sender: Any?) {}

    /// Installs a minimal application menu with the standard Edit items.
    ///
    /// Windowry is a menu-bar accessory (LSUIElement), so macOS never shows this menu bar — but the
    /// Edit items are what make ⌘C, ⌘X, ⌘V, ⌘Z and ⌘A work in text fields and the shortcut recorder.
    /// Without an Edit menu, AppKit text editing silently loses those key equivalents.
    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem(title: "Windowry", action: nil, keyEquivalent: "")
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Windowry", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")
        let editItems: [(String, Selector, String)] = [
            ("Undo", #selector(undo(_:)), "z"),
            ("Redo", #selector(redo(_:)), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a")
        ]
        for (index, item) in editItems.enumerated() {
            if index == 2 { editMenu.addItem(.separator()) }
            editMenu.addItem(NSMenuItem(title: item.0, action: item.1, keyEquivalent: item.2))
        }
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            // Custom Cascade triple-pane glyph (template: adapts to light/dark menu bars).
            let image = NSImage(named: "StatusIcon")
                ?? NSImage(systemSymbolName: "rectangle.split.3x3", accessibilityDescription: "Windowry")
                ?? NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Windowry")
            image?.isTemplate = true
            image?.size = NSSize(width: 18, height: 18)
            button.image = image
            button.imagePosition = .imageOnly
            button.toolTip = "Windowry"
            button.setAccessibilityLabel("Windowry")
        }
        let menu = makeMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        statusMenu = menu
        refreshMenu()
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        permissions.refresh()
        refreshMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        coordinator.setMenuTracking(true)
    }

    func menuDidClose(_ menu: NSMenu) {
        coordinator.setMenuTracking(false)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === settingsWindow {
            settingsWindow = nil
            settingsNavigation = SettingsNavigation()
        }
        if closing === onboardingWindow { onboardingWindow = nil }
    }

    /// Builds the complete menu and its submenus once. Dynamic rows are managed separately
    /// by `refreshLayoutRecipes()` so opening the menu never destroys
    /// and recreates the AppKit menu hierarchy.
    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "Windowry", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        headerMenuItem = header

        let warning = NSMenuItem(title: "Accessibility access is needed", action: nil, keyEquivalent: "")
        warning.isEnabled = false
        menu.addItem(warning)
        accessibilityWarningItem = warning
        let grant = NSMenuItem(title: "Open Accessibility Settings…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        grant.target = self
        menu.addItem(grant)
        openAccessibilityItem = grant
        menu.addItem(.separator())

        // Mode
        let modeItem = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        for candidate in Preferences.ManagementMode.allCases {
            let item = NSMenuItem(title: candidate.title, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = candidate.rawValue
            modeMenu.addItem(item)
            modeMenuItems.append((candidate, item))
        }
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        // Snap presets
        let snapItem = NSMenuItem(title: "Snap Window", action: nil, keyEquivalent: "")
        let snapMenu = NSMenu()
        let groups: [[SnapPreset]] = [
            [.leftHalf, .rightHalf, .topHalf, .bottomHalf],
            [.topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter],
            [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds],
            [.topLeftSixth, .topCenterSixth, .topRightSixth, .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth],
            [.fill]
        ]
        for (index, group) in groups.enumerated() {
            if index > 0 { snapMenu.addItem(.separator()) }
            for preset in group {
                let item = NSMenuItem(title: preset.displayName, action: #selector(snapPresetAction(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = preset.rawValue
                snapMenu.addItem(item)
                snapMenuItems.append((preset, item))
            }
        }
        snapMenu.addItem(.separator())
        let eighths = NSMenuItem(title: "Eighths…", action: #selector(pickEighth), keyEquivalent: "")
        eighths.target = self
        snapMenu.addItem(eighths)
        let arrange = NSMenuItem(title: "Arrange Windows in Columns", action: #selector(arrangeWindowsAction), keyEquivalent: "")
        arrange.target = self
        snapMenu.addItem(arrange)
        arrangeMenuItem = arrange
        snapItem.submenu = snapMenu
        menu.addItem(snapItem)

        // Auto Flow
        let flowItem = NSMenuItem(title: "Auto Flow", action: nil, keyEquivalent: "")
        let flowMenu = NSMenu()
        let flowActions: [(String, Selector)] = [
            ("Rotate Layout Clockwise", #selector(rotateClockwiseAction)),
            ("Rotate Layout Counter-Clockwise", #selector(rotateCounterClockwiseAction)),
            ("Flip Around Focused Window", #selector(flipAction)),
            ("Balance Windows", #selector(balanceAction)),
            ("Toggle Split Orientation", #selector(toggleOrientationAction)),
            ("Toggle Tiling / Floating", #selector(toggleFloatAction))
        ]
        for (title, action) in flowActions {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            flowMenu.addItem(item)
            flowMenuItems.append(item)
        }
        let destinations = NSMenuItem(title: "Move to Display", action: nil, keyEquivalent: "")
        destinations.submenu = destinationMenu
        destinationItem = destinations
        menu.addItem(destinations)
        flowMenu.addItem(.separator())
        let count = NSMenuItem(title: "Managing 0 windows", action: nil, keyEquivalent: "")
        count.isEnabled = false
        flowMenu.addItem(count)
        managedCountMenuItem = count
        flowItem.submenu = flowMenu
        menu.addItem(flowItem)

        // Layout Recipes
        let layoutsItem = NSMenuItem(title: "Layouts", action: nil, keyEquivalent: "")
        let layouts = NSMenu()
        let saveLayout = NSMenuItem(title: "Save Current Layout…", action: #selector(saveLayoutAction), keyEquivalent: "")
        saveLayout.target = self
        layouts.addItem(saveLayout)
        saveLayoutItem = saveLayout
        layouts.addItem(.separator())
        let none = NSMenuItem(title: "No saved layouts", action: nil, keyEquivalent: "")
        none.isEnabled = false
        layouts.addItem(none)
        noLayoutsItem = none
        layouts.addItem(.separator())
        let manageLayouts = NSMenuItem(title: "Manage Layouts…", action: #selector(showLayoutsSettings), keyEquivalent: "")
        manageLayouts.target = self
        layouts.addItem(manageLayouts)
        layoutsItem.submenu = layouts
        menu.addItem(layoutsItem)
        layoutsMenu = layouts

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let guide = NSMenuItem(title: "Setup Guide…", action: #selector(showOnboarding), keyEquivalent: "")
        guide.target = self
        menu.addItem(guide)
        let releases = NSMenuItem(title: "Check for Releases…", action: #selector(openReleases), keyEquivalent: "")
        releases.target = self
        menu.addItem(releases)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Windowry", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    /// Updates the already-built menu in place. Called just before the menu is displayed.
    private func refreshMenu() {
        guard statusMenu != nil else { return }
        let trusted = permissions.accessibilityTrusted
        let mode = preferences.mode

        headerMenuItem?.title = "Windowry \(WindowryBuild.version) — \(mode.title)"
        accessibilityWarningItem?.isHidden = trusted
        openAccessibilityItem?.isHidden = trusted

        for (candidate, item) in modeMenuItems {
            item.state = candidate == mode ? .on : .off
        }
        for (_, item) in snapMenuItems {
            item.isEnabled = trusted
        }
        arrangeMenuItem?.isEnabled = trusted && mode == .snap

        destinationItem?.isHidden = !trusted || mode == .off || coordinator.monitors.count < 2
        destinationMenu.removeAllItems()
        for monitor in coordinator.monitors {
            let entry = NSMenuItem(title: monitor.display.name, action: #selector(sendToDisplay(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = monitor.id
            destinationMenu.addItem(entry)
        }
        let flowEnabled = trusted && mode == .flow
        for item in flowMenuItems {
            item.isEnabled = flowEnabled
        }
        let managed = coordinator.managedFlowWindowCount
        managedCountMenuItem?.title = "Managing \(managed) window\(managed == 1 ? "" : "s")"

        saveLayoutItem?.isEnabled = trusted
        refreshLayoutRecipes(trusted: trusted)
    }

    /// Keeps the saved-layout rows in sync; only inserts/removes rows when the recipe list changes.
    private func refreshLayoutRecipes(trusted: Bool) {
        guard let layoutsMenu else { return }
        let recipes = coordinator.layoutRecipes
        let signature = recipes.map { "\($0.id.uuidString)|\($0.name)|\($0.placements.count)" }
        if signature != layoutRecipeSignature {
            layoutRecipeSignature = signature
            for item in layoutRecipeMenuItems {
                layoutsMenu.removeItem(item)
            }
            layoutRecipeMenuItems.removeAll()
            for (index, recipe) in recipes.enumerated() {
                let item = NSMenuItem(title: recipe.name, action: #selector(applyLayoutAction(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = recipe.id.uuidString
                layoutsMenu.insertItem(item, at: 3 + index)
                layoutRecipeMenuItems.append(item)
            }
        }
        noLayoutsItem?.isHidden = !recipes.isEmpty
        for (index, recipe) in recipes.enumerated() where index < layoutRecipeMenuItems.count {
            let item = layoutRecipeMenuItems[index]
            let binding = preferences.shortcutConfiguration.effectiveBinding(for: .recipe(recipe.id))?.displayGlyph
            let windowCount = recipe.placements.count
            item.title = "\(recipe.name)  —  \(windowCount) window\(windowCount == 1 ? "" : "s")" + (binding.map { "   \($0)" } ?? "")
            item.isEnabled = trusted
        }
    }

    // MARK: - Actions

    /// Opens the public releases page in the default browser.
    @objc private func openReleases() {
        DispatchQueue.main.async {
            NSWorkspace.shared.open(WindowryProject.releasesURL)
        }
    }

    @objc private func openAccessibilitySettings() {
        permissions.openAccessibilitySettings()
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = Preferences.ManagementMode(rawValue: raw) else { return }
        coordinator.setMode(mode)
    }

    @objc private func snapPresetAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let preset = SnapPreset(rawValue: raw) else { return }
        coordinator.snapFocused(to: preset)
    }

    @objc private func pickEighth() {
        guard let window = coordinator.focusedSnapWindowID else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.messageText = "Snap to an eighth"
        alert.informativeText = "Choose a position in the display grid."
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.keyEquivalent = "\u{1b}"
        var selection: SnapPreset?
        let grid = EighthSnapPicker(unavailable: coordinator.unavailableEighths(for: window)) { preset in
            selection = preset
            NSApp.stopModal(withCode: .OK)
        }
        let host = NSHostingView(rootView: grid)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        alert.accessoryView = host
        if alert.runModal() == .OK, let selection {
            coordinator.snapFocused(to: selection, window: window)
        }
    }

    @objc private func arrangeWindowsAction() {
        coordinator.arrangeSnapWindows()
    }

    @objc private func rotateClockwiseAction() {
        coordinator.rotate(clockwise: true)
    }

    @objc private func rotateCounterClockwiseAction() {
        coordinator.rotate(clockwise: false)
    }

    @objc private func flipAction() {
        coordinator.flipAroundFocused()
    }

    @objc private func balanceAction() {
        coordinator.balance()
    }

    @objc private func toggleOrientationAction() {
        coordinator.toggleOrientation()
    }

    @objc private func toggleFloatAction() {
        coordinator.toggleFloat()
    }

    @objc private func sendToDisplay(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String { coordinator.moveToDisplay(key) }
    }

    @objc private func showLayoutsSettings() {
        settingsNavigation.selectedSection = .layouts
        showSettings()
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(
                preferences: preferences,
                permissions: permissions,
                coordinator: coordinator,
                macOSTiling: coordinator.macOSTiling,
                launchAtLogin: coordinator.launchAtLogin,
                navigation: settingsNavigation
            )
            let window = makeWindow(title: "Windowry Settings", rootView: view, size: WindowryDesign.settingsDefault, resizable: true)
            settingsWindow = window
        }
        if let window = settingsWindow {
            present(window)
        }
    }

    @objc private func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(preferences: preferences, permissions: permissions,
                                      launchAtLogin: coordinator.launchAtLogin)
            { [weak coordinator] mode in
                coordinator?.setMode(mode)
            } onFinish: { [weak self] in
                self?.finishOnboarding()
            }
            let window = makeWindow(title: "Welcome to Windowry", rootView: view, size: WindowryDesign.setupSize, resizable: false)
            onboardingWindow = window
        }
        if let window = onboardingWindow {
            present(window)
        }
    }

    private func finishOnboarding() {
        preferences.onboardingCompleted = true
        onboardingWindow?.close()
        onboardingWindow = nil
    }

    /// Brings one of our windows to the front reliably.
    ///
    /// A status-menu action runs while the menu is still tracking, and `NSApp.activate()` is only a
    /// cooperative request. On the first click in an accessory app that request is commonly dropped,
    /// leaving the window ordered behind the previously active app. Order and key the window first,
    /// force activation, then re-assert once menu tracking has finished.
    private func present(_ window: NSWindow) {
        permissions.refresh()
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible else { return }
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }

    // MARK: - Layout recipes

    @objc private func saveLayoutAction() {
        DispatchQueue.main.async { [weak self] in self?.promptSaveLayout() }
    }

    private func promptSaveLayout() {
        var index = 1
        var suggestion = "Layout \(index)"
        while coordinator.layoutRecipes.contains(where: { LayoutRecipeName.matches($0.name, suggestion) }) {
            index += 1
            suggestion = "Layout \(index)"
        }
        let alert = NSAlert()
        alert.messageText = "Save Current Layout"
        alert.informativeText = "Capture the current visible window arrangement as a local recipe. "
            + "Applying it moves matching windows. You can also choose to open missing apps."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField()
        field.placeholderString = "Layout name"
        field.stringValue = suggestion
        field.setAccessibilityLabel("Layout name")
        let launchToggle = NSButton(checkboxWithTitle: "Open missing apps when applying this layout", target: nil, action: nil)
        launchToggle.sizeToFit()
        let width = max(WindowryDesign.popoverWidth, launchToggle.frame.width)
        field.frame = NSRect(x: 0, y: launchToggle.frame.height + UISpace.row, width: width,
                             height: max(WindowryDesign.target, field.intrinsicContentSize.height))
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: width, height: field.frame.maxY))
        launchToggle.state = .off

        // Keep the checkbox in sync with the launch preference of an existing recipe as its name is typed.
        let nameDelegate = LayoutSaveFieldDelegate()
        nameDelegate.onNameChange = { [weak coordinator] rawName in
            guard let coordinator,
                  let name = LayoutRecipeName.normalized(rawName),
                  let existing = coordinator.layoutRecipes.first(where: { LayoutRecipeName.matches($0.name, name) })
            else { return }
            launchToggle.state = existing.launchMissingApps ? .on : .off
        }
        field.delegate = nameDelegate
        accessory.addSubview(field)
        accessory.addSubview(launchToggle)
        alert.accessoryView = accessory
        alert.window.initialFirstResponder = field
        guard withExtendedLifetime(nameDelegate, { runAlert(alert) }) == .alertFirstButtonReturn else { return }
        let rawName = field.stringValue
        let launchMissingApps = launchToggle.state == .on
        guard let name = LayoutRecipeName.normalized(rawName) else {
            showSimpleAlert(
                title: "Invalid layout name",
                message: "Use 1–\(LayoutRecipeName.maximumLength) characters without “/”, “:” or control characters."
            )
            return
        }
        if let existing = coordinator.layoutRecipes.first(where: { LayoutRecipeName.matches($0.name, name) }) {
            let confirm = NSAlert()
            confirm.messageText = "Replace “\(existing.name)”?"
            confirm.informativeText = "The saved recipe will be overwritten with the current arrangement. "
                + "Open missing apps when applying: \(launchMissingApps ? "On" : "Off")."
            confirm.addButton(withTitle: "Replace")
            confirm.addButton(withTitle: "Cancel")
            guard runAlert(confirm) == .alertFirstButtonReturn else { return }
            saveLayout(named: existing.name, replace: true, launchMissingApps: launchMissingApps)
        } else {
            saveLayout(named: name, replace: false, launchMissingApps: launchMissingApps)
        }
    }

    private func saveLayout(named name: String, replace: Bool, launchMissingApps: Bool) {
        do {
            let recipe = try coordinator.saveLayoutRecipe(named: name, replace: replace, launchMissingApps: launchMissingApps)
            logMenu("Saved layout “\(recipe.name)” with \(recipe.placements.count) windows"
                + (recipe.launchMissingApps ? " · opens missing apps" : ""))
        } catch {
            showSimpleAlert(title: "Could not save layout", message: error.localizedDescription)
        }
    }

    @objc private func applyLayoutAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let id = UUID(uuidString: raw) else { return }
        DispatchQueue.main.async { [weak self] in self?.applyLayout(id: id) }
    }

    private func applyLayout(id: UUID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let report = await coordinator.applyLayoutRecipe(id: id) else {
                showSimpleAlert(title: "Layout not found", message: "That layout recipe no longer exists.")
                return
            }
            logMenu(
                "Applied layout “\(report.plan.recipeName)”: moved=\(report.movedCount) missing=\(report.plan.missing.count) failed=\(report.failures.count) launched=\(report.launchedApps.count)"
            )
            guard report.movedCount == 0 || !report.plan.missing.isEmpty || !report.failures.isEmpty else { return }
            var lines: [String] = []
            if report.movedCount == 0 {
                lines.append("No matching windows were found.")
            } else {
                lines.append("Moved \(report.movedCount) window\(report.movedCount == 1 ? "" : "s").")
            }
            for app in report.launchedApps {
                switch app.outcome {
                case "reopened": lines.append("Reopened \(app.appName).")
                case "launched": lines.append("Launched \(app.appName).")
                case "noWindow": lines.append("\(app.appName) did not show a window within 5 seconds. Open a window and try again.")
                case "failed": lines.append("Could not launch \(app.appName): \(app.detail ?? "unknown error").")
                case "notInstalled": lines.append("\(app.appName) is not installed.")
                default: break
                }
            }
            if !report.plan.missing.isEmpty {
                let missing = report.plan.missing.map { item -> String in
                    let title = item.title.isEmpty ? "(untitled)" : item.title
                    return "• \(item.appName) — \(title)" +
                        (item.reason == .missingDisplay ? " (display “\(item.displayName)” not connected)" : " (window not found)")
                }
                lines.append("Not placed:\n" + missing.joined(separator: "\n"))
            }
            if !report.failures.isEmpty {
                lines.append(report.failures.joined(separator: "\n"))
            }
            showSimpleAlert(title: "Layout “\(report.plan.recipeName)”", message: lines.joined(separator: "\n\n"))
        }
    }

    /// Runs a modal alert from a status-menu action and returns focus to the previous app afterwards.
    private func runAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        let response = alert.runModal()
        if let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate()
        }
        return response
    }

    private func showSimpleAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        _ = runAlert(alert)
    }

    private static let menuLogger = Logger(subsystem: "io.github.nomorebits.windowry", category: "menu")

    private func logMenu(_ message: String) {
        Self.menuLogger.notice("\(message, privacy: .public)")
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func makeWindow(title: String, rootView: some View, size: NSSize, resizable: Bool) -> NSWindow {
        let controller = NSHostingController(rootView: rootView)
        if resizable {
            // Let the window bounds drive the SwiftUI content instead of hugging its ideal size.
            controller.sizingOptions = .standardBounds
        }
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        if resizable {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.styleMask.insert(.resizable)
            window.contentMinSize = WindowryDesign.settingsMinimum
        }
        window.setContentSize(size)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }
}

/// Tracks edits in the menu-bar layout name field so the save dialog can mirror an existing recipe’s launch option.
@MainActor
private final class LayoutSaveFieldDelegate: NSObject, NSTextFieldDelegate {
    var onNameChange: ((String) -> Void)?

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        onNameChange?(field.stringValue)
    }
}
