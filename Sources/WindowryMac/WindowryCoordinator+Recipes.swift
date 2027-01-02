// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import WindowryKit

public extension WindowryCoordinator {
    // MARK: - Layout Recipes

    internal func refreshLayoutRecipes() {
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

    /// Captures the current visible window arrangement as a named, local JSON recipe.
    @discardableResult
    func saveLayoutRecipe(named rawName: String, replace: Bool = false, launchMissingApps: Bool = false,
                          now: Date = Date()) throws -> LayoutRecipe
    {
        guard permissions.accessibilityTrusted else { throw LayoutRecipeActionError.accessibilityRequired }
        let displays = Displays.current()
        guard !displays.isEmpty else { throw LayoutRecipeStoreError.emptyLayout }

        let visible = registry.windows.filter { record in
            !record.isMinimized && record.frame.width >= 20 && record.frame.height >= 20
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

    func layoutRecipe(named rawName: String) throws -> LayoutRecipe {
        try layoutStore.recipe(named: rawName)
    }

    @discardableResult
    func applyLayoutRecipe(named rawName: String, dryRun: Bool = false, launchOverride: Bool? = nil) async throws -> LayoutApplyReport {
        let recipe = try layoutStore.recipe(named: rawName)
        return try await apply(recipe: recipe, dryRun: dryRun, launchOverride: launchOverride)
    }

    /// Applies a recipe by id (used by the menu bar and recipe shortcuts). May launch missing apps.
    @discardableResult
    func applyLayoutRecipe(id: UUID, dryRun: Bool = false, launchOverride: Bool? = nil) async throws -> LayoutApplyReport {
        guard let recipe = layoutRecipes.first(where: { $0.id == id }) else { throw LayoutRecipeActionError.notFound }
        return try await apply(recipe: recipe, dryRun: dryRun, launchOverride: launchOverride)
    }

    private func computePlan(recipe: LayoutRecipe) -> LayoutPlan {
        let displays = Displays.current()
        let candidates = registry.windowsInMRUOrder.filter { !isExcluded($0) }.map { record in
            RecipeCandidate(id: record.id, bundleIdentifier: record.bundleIdentifier, appName: record.appName,
                            title: record.title, isMinimized: record.isMinimized)
        }
        return LayoutRecipePlanner.plan(
            recipe: recipe,
            candidates: candidates,
            displays: displays,
            configuration: configuration(),
            displayConfigurations: Dictionary(uniqueKeysWithValues: displays.map { ($0.id, configuration(for: $0)) }),
            fit: { id, display, frame in
                let area = WindowArea(display: display, config: configuration(for: display, window: id))
                return Rect(area.requested(frame.cgRect))
            }
        )
    }

    internal func apply(recipe: LayoutRecipe, dryRun: Bool, launchOverride: Bool? = nil) async throws -> LayoutApplyReport {
        guard permissions.accessibilityTrusted else { throw LayoutRecipeActionError.accessibilityRequired }
        guard dryRun || !recipeOperationInProgress else { throw LayoutRecipeActionError.busy }
        if !dryRun { recipeOperationInProgress = true }
        defer { if !dryRun { recipeOperationInProgress = false } }
        let provisional = computePlan(recipe: recipe)
        let mode = activeMode
        let floating = floatingWindows
        let layouts = flowLayouts
        var frames: [UUID: CGRect] = [:]
        if !dryRun {
            for record in registry.windows where record.isOnScreen && !isExcluded(record) {
                frames[record.id] = registry.measuredFrame(record.id) ?? record.frame
            }
        }
        let shouldLaunch = launchOverride ?? recipe.launchMissingApps
        var launchedReports: [LaunchedAppReport] = []
        if shouldLaunch {
            launchedReports = await launchMissingApps(from: provisional, dryRun: dryRun)
        }
        guard permissions.accessibilityTrusted else { throw LayoutRecipeActionError.accessibilityRequired }
        guard mode == activeMode else { throw LayoutRecipeActionError.modeChanged }
        let plan = dryRun || launchedReports.isEmpty ? provisional : computePlan(recipe: recipe)
        if !dryRun, !plan.moves.isEmpty {
            var affected = Set(plan.moves.map(\.windowID))
            if mode == .flow { affected.formUnion(layouts.values.flatMap(\.windows)) }
            let previous = frames.filter { affected.contains($0.key) }
            recipeUndo = previous.isEmpty ? nil : RecipeUndo(mode: mode, frames: previous, floating: floating, layouts: layouts)
            canUndoLayout = recipeUndo != nil
        }
        return try await execute(recipe: recipe, plan: plan, dryRun: dryRun, launchedApps: launchedReports)
    }

    func undoLayoutRecipe() async throws -> String {
        guard permissions.accessibilityTrusted else { throw LayoutRecipeActionError.accessibilityRequired }
        guard !recipeOperationInProgress else { throw LayoutRecipeActionError.busy }
        guard let undo = recipeUndo else { return "There are no layout moves to undo." }
        guard undo.mode == activeMode else { return "Switch back to the arrangement mode used to apply the layout before undoing." }
        recipeOperationInProgress = true
        isApplyingRecipe = true
        defer {
            recipeOperationInProgress = false
            isApplyingRecipe = false
        }

        let displays = Displays.current()
        var attempted: [UUID: CGRect] = [:]
        for (id, frame) in undo.frames {
            guard let record = registry.window(id), record.isOnScreen, !isExcluded(record),
                  displays.contains(where: { $0.visibleFrame.intersectionArea(with: Rect(frame)) > 0 }) else { continue }
            placementChecks.removeValue(forKey: id)?.cancel()
            registry.setFrame(frame, for: id)
            attempted[id] = frame
        }
        if activeMode == .flow {
            floatingWindows = undo.floating
            flowLayouts = undo.layouts
            acceptedFlowFrames.removeAll()
        }
        try await Task.sleep(for: .milliseconds(120))
        let restoredFrames = attempted.filter { id, frame in
            guard let actual = registry.measuredFrame(id) else { return false }
            return Rect(actual).isApproximatelyEqual(to: Rect(frame))
        }
        let restored = restoredFrames.count
        let remaining = undo.frames.filter { restoredFrames[$0.key] == nil && registry.window($0.key) != nil }
        recipeUndo = remaining.isEmpty ? nil : RecipeUndo(mode: undo.mode, frames: remaining, floating: floatingWindows, layouts: flowLayouts)
        canUndoLayout = recipeUndo != nil
        isApplyingRecipe = false
        if activeMode == .flow { reconcileFlow(force: false) }
        rememberFrames()
        notifyWorkspace()
        let skipped = undo.frames.count - restored
        if skipped == 0 { return restored == 1 ? "Restored 1 window." : "Restored \(restored) windows." }
        return "Restored \(restored) of \(undo.frames.count) windows. Some windows were unavailable or rejected the move."
    }

    private struct PendingLaunch {
        let bundle: String
        let name: String
        let url: URL
        let action: RecipeOpenAction
    }

    internal enum RecipeOpenAction {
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
            return reports + pending.map {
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
    internal static func recipeFrame(target: CGRect, actualSize: CGSize, usable: CGRect, visible: CGRect) -> CGRect {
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
            guard displays.contains(where: { $0.id == move.displayID }) else { continue }
            registry.setFrame(move.target.cgRect, for: move.windowID)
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
    func renameLayoutRecipe(id: UUID, to rawName: String) throws -> LayoutRecipe {
        let recipe = try layoutStore.rename(id: id, to: rawName)
        refreshLayoutRecipes()
        return recipe
    }

    @discardableResult
    func renameLayoutRecipe(named rawName: String, to newName: String) throws -> LayoutRecipe {
        let existing = try layoutStore.recipe(named: rawName)
        return try renameLayoutRecipe(id: existing.id, to: newName)
    }

    func deleteLayoutRecipe(id: UUID) throws {
        try layoutStore.delete(id: id)
        refreshLayoutRecipes()
    }

    func deleteLayoutRecipe(named rawName: String) throws {
        let existing = try layoutStore.recipe(named: rawName)
        try deleteLayoutRecipe(id: existing.id)
    }

    func revealLayoutsFolder() {
        try? layoutStore.ensureDirectory()
        NSWorkspace.shared.activateFileViewerSelecting([layoutStore.directory])
    }
}
