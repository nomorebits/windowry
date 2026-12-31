// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Combine
import Observation
import Testing
import WindowryKit
@testable import WindowryMac

@MainActor @Test func recipeKeepsMinimumWindowSizeInsideDisplayMargins() {
    let visible = CGRect(x: 0, y: 33, width: 1470, height: 843)
    let usable = visible.insetBy(dx: 4, dy: 4)
    let target = CGRect(x: 735, y: 455, width: 731, height: 417)
    func fit(_ size: CGSize) -> CGRect {
        WindowryCoordinator.recipeFrame(target: target, actualSize: size, usable: usable, visible: visible)
    }
    #expect(fit(target.size) == target)
    #expect(fit(CGSize(width: 900, height: 417)) == CGRect(x: 566, y: 455, width: 900, height: 417))
    #expect(fit(visible.size) == visible)
    #expect(fit(CGSize(width: 1600, height: 1000)).origin == visible.origin)
}

@MainActor @Test func recipeFitsNegativeDisplayCoordinatesWithoutMargins() {
    let visible = CGRect(x: -1440, y: -500, width: 1440, height: 900)
    let target = CGRect(x: -600, y: 0, width: 600, height: 400)
    let frame = WindowryCoordinator.recipeFrame(target: target, actualSize: CGSize(width: 800, height: 500), usable: visible, visible: visible)
    #expect(frame == CGRect(x: -800, y: -100, width: 800, height: 500))
}

@MainActor @Test func recipeReopensBackgroundAppsWithoutDuplicatingWindows() {
    typealias Action = WindowryCoordinator.RecipeOpenAction
    #expect(Action.resolve(running: true, hasWindow: false) == .reopen)
    #expect(Action.resolve(running: false, hasWindow: false) == .launch)
    #expect(Action.resolve(running: true, hasWindow: true) == .skip)
    #expect(Action.resolve(running: false, hasWindow: true) == .skip)
}

private func placement() -> Placement {
    Placement(matcher: WindowMatcher(bundleIdentifier: "app", appName: "Editor", title: "Doc", windowIndex: 0),
              display: DisplayReference(id: 1, name: "Main", isPrimary: true),
              normalizedFrame: NormalizedRect(x: 0, y: 0, width: 1, height: 1))
}

@Test func layoutChangesUseActualFileAndPreserveUnreadableNeighbors() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LayoutRecipeStore(directory: directory)
    try store.ensureDirectory()
    let broken = directory.appendingPathComponent("work.json")
    let original = Data("unreadable".utf8)
    try original.write(to: broken)
    let recipe = try store.save(name: "Work", placements: [placement()], replace: false)
    let source = try #require(store.load().files[recipe.id])
    let moved = directory.appendingPathComponent("manual.json")
    try FileManager.default.moveItem(at: source, to: moved)
    try store.rename(id: recipe.id, to: "Desk")
    let replacement = try store.save(name: "Desk", placements: [placement()], replace: true, launchMissingApps: true)
    #expect(replacement.id == recipe.id)
    #expect(store.load().recipes.map(\.name) == ["Desk"])
    try store.delete(id: recipe.id)
    #expect(!FileManager.default.fileExists(atPath: moved.path))
    #expect(try Data(contentsOf: broken) == original)
}

@Test func layoutLoadRejectsAmbiguousFiles() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LayoutRecipeStore(directory: directory)
    let recipe = try store.save(name: "Cafe", placements: [placement()], replace: false)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let slot = placement()
    let copies = [LayoutRecipe(id: recipe.id, name: "Copy", placements: [slot]),
                  LayoutRecipe(name: "Café", placements: [slot]),
                  LayoutRecipe(name: "Slots", placements: [slot, slot])]
    for (index, copy) in copies.enumerated() {
        try encoder.encode(copy).write(to: directory.appendingPathComponent("z\(index).json"))
    }
    let outcome = store.load()
    #expect(outcome.recipes.map(\.id) == [recipe.id])
    #expect(outcome.warnings.count == 3)
}

@MainActor @Test func switcherFitsSmallDisplaysAndPreservesFilteredSelection() {
    let model = WindowSwitcherModel()
    let icon = NSImage(size: CGSize(width: 16, height: 16))
    let items = (0 ..< 80).map { WindowSwitcherModel.Item(id: UUID(), pid: 1, appName: "Editor", title: "Doc \($0)",
                                                          isMinimized: false, icon: icon, thumbnail: nil) }
    let size = CGSize(width: 640, height: 460)
    model.configure(items: items, style: .horizontal, backward: true, available: size)
    #expect(model.gridColumns == 3)
    #expect(model.preferredSize.width <= size.width && model.preferredSize.height <= size.height)
    #expect(model.selectedIndex == 79)
    model.move(.next)
    model.move(.down)
    #expect(model.selectedIndex == 3)
    model.configure(items: items, style: .vertical, backward: false, available: size)
    #expect(model.preferredSize.height <= size.height)
    model.query = "Doc 7"
    model.move(.next)
    let selection = model.selectedItem?.id
    model.updateThumbnails([items[7].id: icon])
    #expect(model.selectedItem?.id == selection)
    model.query = "unmatched"
    #expect(model.selectedItem == nil)
    model.clearQuery()
    #expect(model.items.count == 80)
}

@Test func inactiveArrangementCommandsLeaveOtherAppsShortcutsAvailable() {
    for action in ShortcutAction.allCases {
        #expect(!Preferences.ManagementMode.off.acceptsShortcut(action))
        #expect(Preferences.ManagementMode.snap.acceptsShortcut(action) == (action.group != .autoFlow))
        #expect(Preferences.ManagementMode.flow.acceptsShortcut(action))
    }
}

@MainActor @Test func permissionRefreshIsImmediateAndOnlyPublishesTransitions() async {
    var accessibility = false
    var recording = false
    let manager = PermissionsManager(checkAccessibility: { accessibility }, checkScreenRecording: { recording })
    var transitions: [String] = []
    manager.onAccessibilityChange = { transitions.append("accessibility") }
    manager.onScreenRecordingChange = { transitions.append("recording") }

    accessibility = true
    manager.refresh()
    #expect(manager.accessibilityTrusted)
    #expect(!manager.screenRecordingTrusted)
    manager.refresh()
    recording = true
    manager.refresh()
    #expect(manager.screenRecordingTrusted)
    accessibility = false
    recording = false
    manager.refresh()
    await Task.yield()
    #expect(!manager.accessibilityTrusted)
    #expect(!manager.screenRecordingTrusted)
    #expect(transitions == ["accessibility", "recording", "accessibility", "recording"])
}

@MainActor @Test func pendingGrantRefreshesWithoutAppActivationAndStops() async throws {
    var granted = false
    var checks = 0
    let manager = PermissionsManager(checkAccessibility: {
        checks += 1
        return granted
    }, checkScreenRecording: { granted })
    manager.watchForChanges(attempts: 120, interval: .milliseconds(1))
    manager.watchForChanges(attempts: 2, interval: .milliseconds(1))
    granted = true
    let deadline = ContinuousClock.now + .seconds(2)
    while checks < 5, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(manager.accessibilityTrusted)
    #expect(manager.screenRecordingTrusted)
    try await Task.sleep(for: .milliseconds(10))
    #expect(checks == 5)
}

@MainActor @Test func verifiedScreenAccessSurvivesStalePreflightAndExpiresOnDenial() async {
    var preflight = false
    let manager = PermissionsManager(checkAccessibility: { true }, checkScreenRecording: { preflight })
    #expect(!manager.screenRecordingTrusted)
    await manager.verifyScreenRecording {}
    manager.refresh()
    #expect(manager.screenRecordingTrusted)
    manager.screenRecordingDenied()
    #expect(!manager.screenRecordingTrusted)
    await manager.verifyScreenRecording {}
    preflight = true
    manager.refresh()
    preflight = false
    manager.refresh()
    #expect(!manager.screenRecordingTrusted)
}

@MainActor @Test func screenResetTargetsOnlyCaptureAndRequestsOnce() async {
    let manager = PermissionsManager(checkAccessibility: { true }, checkScreenRecording: { false })
    var services: [String] = []
    var requests = 0
    await manager.resetScreenRecording(using: { service in
        services.append(service)
        await manager.resetScreenRecording(using: { _ in Issue.record("Duplicate reset"); return false }) { requests += 1 }
        return true
    }) { requests += 1 }
    #expect(services == ["ScreenCapture"])
    #expect(requests == 1)
    #expect(manager.accessibilityTrusted)
    #expect(!manager.screenRecordingTrusted)
    #expect(!manager.checkingScreenRecording)
    await manager.verifyScreenRecording {}
    #expect(manager.screenRecordingTrusted)
}

@MainActor @Test func screenResetPreservesNewGrantAndReportsFailure() async {
    var allowed = false
    let manager = PermissionsManager(checkAccessibility: { true }, checkScreenRecording: { allowed })
    var resets = 0
    for grant in [false, true] {
        allowed = grant
        await manager.resetScreenRecording(using: { _ in
            resets += 1
            return false
        }) { Issue.record("Should not prompt") }
        #expect(manager.screenRecordingTrusted == grant)
        #expect((manager.screenRecordingIssue != nil) == !grant)
        #expect(!manager.checkingScreenRecording)
    }
    #expect(resets == 1)
}

@MainActor @Test func failedScreenCheckDoesNotEnableThumbnails() async {
    let manager = PermissionsManager(checkAccessibility: { true }, checkScreenRecording: { false })
    await manager.verifyScreenRecording { throw CancellationError() }
    #expect(!manager.screenRecordingTrusted)
    #expect(manager.screenRecordingIssue != nil)
    #expect(!manager.checkingScreenRecording)
    await manager.verifyScreenRecording {}
    #expect(manager.screenRecordingIssue == nil)
}

@MainActor @Test func captureDenialOverridesStalePositiveUntilReauthorized() {
    var preflight = true
    let manager = PermissionsManager(checkAccessibility: { true }, checkScreenRecording: { preflight })
    manager.screenRecordingDenied()
    manager.refresh()
    #expect(!manager.screenRecordingTrusted)
    preflight = false
    manager.refresh()
    preflight = true
    manager.refresh()
    #expect(manager.screenRecordingTrusted)
}

@MainActor @Test func dockThumbnailChangesStayLocalToTheirCard() {
    let model = DockPreviewModel()
    let image = NSImage(size: CGSize(width: 32, height: 24))
    let first = DockPreviewModel.Item(id: UUID(), title: "A", isMinimized: false, thumbnail: image)
    let second = DockPreviewModel.Item(id: UUID(), title: "B", isMinimized: false)
    model.configure(appName: "Editor", appIcon: nil, items: [first, second], size: .standard,
                    showsCaptureHint: false, canHideApp: true, canQuitApp: true)
    withObservationTracking {
        _ = model.items
        _ = first.thumbnail
    } onChange: {
        Issue.record("A duplicate image or an unrelated update invalidated the strip or first image")
    }
    model.updateThumbnails([first.id: image, second.id: image])
    #expect(second.thumbnail === image)
    model.markMinimized(second.id)
    model.updateThumbnails([second.id: image])
    #expect(second.thumbnail == nil)
    #expect(second.isMinimized)
}

@MainActor @Test func dockRefreshReusesCardsAndRemovesStaleImages() {
    let model = DockPreviewModel()
    let id = UUID()
    let image = NSImage(size: CGSize(width: 32, height: 24))
    func refresh(_ cached: NSImage?, denied: Bool = false) {
        let item = DockPreviewModel.Item(id: id, title: "Document", isMinimized: false, thumbnail: cached)
        model.configure(appName: "Editor", appIcon: nil, items: [item], size: .standard,
                        showsCaptureHint: denied, canHideApp: true, canQuitApp: true)
    }
    refresh(image)
    let card = model.items[0]
    refresh(image)
    #expect(model.items.first === card)
    #expect(card.thumbnail === image)
    refresh(nil)
    #expect(card.thumbnail == nil)
    model.updateThumbnails([id: image])
    #expect(card.thumbnail === image)
    refresh(image, denied: true)
    model.updateThumbnails([id: image])
    #expect(model.items.first?.thumbnail == nil)
    model.clear()
    model.updateThumbnails([id: image])
    #expect(model.items.isEmpty)
}

@MainActor @Test func previewReflowsWhenAvailableWidthChanges() {
    let model = DockPreviewModel()
    let items = (0 ..< 3).map { DockPreviewModel.Item(id: UUID(), title: "Test \($0)", isMinimized: false) }
    model.configure(appName: "Editor", appIcon: nil, items: items, size: .standard, showsCaptureHint: true, canHideApp: true, canQuitApp: true)
    let compact = model.preferredSize(maxWidth: 220)
    #expect(compact.width == 220)
    #expect(compact.height == model.panelHeight)
    #expect(model.cardWidth + 2 * UISpace.row <= compact.width)
    let wide = model.preferredSize(maxWidth: 1400)
    #expect(wide.width == 3 * model.size.cardWidth + 2 * UISpace.related + 2 * UISpace.row)
}

@MainActor @Test func tabStripRespectsPaneAndUsesRenderedInsets() {
    let model = TabBarModel(key: "tabs")
    let items = (0 ..< 3).map { TabBarModel.Item(id: UUID(), title: "Test \($0)", appName: "Editor", icon: NSImage(), width: 120) }
    model.update(items: items, active: items.last?.id, availableWidth: 248)
    #expect(model.panelWidth == 248)
    #expect(model.needsScrolling)
    #expect(model.activeID == items.last?.id)
    model.update(items: items, active: items.last?.id, availableWidth: 600)
    #expect(model.panelWidth == 360 + 2 * UISpace.tight + 2 * UISpace.related)
    #expect(!model.needsScrolling)
    model.update(items: items, active: items.last?.id, availableWidth: model.preferredWidth - 1)
    #expect(model.needsScrolling)
    model.update(items: items, active: items.last?.id, availableWidth: model.preferredWidth)
    #expect(!model.needsScrolling)
}

@MainActor @Test func tabStripOnlyPublishesChangedState() {
    let model = TabBarModel(key: "selection")
    let items = (0 ..< 2).map { TabBarModel.Item(id: UUID(), title: "Doc \($0)", appName: "Editor", icon: NSImage(), width: 120) }
    model.update(items: items, active: items[0].id)
    var changes = 0
    let subscription = model.objectWillChange.sink { changes += 1 }
    defer { subscription.cancel() }
    model.update(items: items, active: items[0].id)
    #expect(changes == 0)
    model.update(items: items, active: items[1].id)
    #expect(changes == 1)
    #expect(model.activeID == items[1].id)
    model.update(items: items.reversed(), active: items[1].id)
    #expect(changes == 2)
    #expect(model.items.first?.id == items[1].id)
}

@Test func switcherCapturesOnlyDisplayedPixels() {
    let target = CGSize(width: 400, height: 244)
    let portrait = CGSize(width: 500, height: 1000)
    let wide = CGSize(width: 1000, height: 450)
    #expect(WindowThumbnailService.captureScale(size: portrait, longestSide: 440, fitting: target) == 0.244)
    #expect(WindowThumbnailService.captureScale(size: wide, longestSide: 440, fitting: target) == 0.4)
    #expect(WindowThumbnailService.captureScale(size: wide, longestSide: 440, fitting: nil) == 0.44)
    #expect(WindowThumbnailService.captureScale(size: target, longestSide: 440, fitting: target) == 1)
}

@MainActor @Test func switcherSizesPreviewsByCountAndSpace() {
    for (count, expected) in [(1, 240), (3, 240), (4, 216), (5, 216), (6, 196), (10, 196), (11, 180)] {
        #expect(WindowSwitcherModel.adaptiveWidth(count: count, availableGrid: 1400) == CGFloat(expected))
    }
    #expect(WindowSwitcherModel.adaptiveWidth(count: 5, availableGrid: 998) == 190)
}

@Test func switcherPreservesLegacyWidthsAndExplicitMode() throws {
    var settings = WorkspaceOptions()
    #expect(settings.adaptivePreviews)
    settings.previewWidth = 208
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    var restored = try decoder.decode(WorkspaceOptions.self, from: encoder.encode(settings))
    #expect(!restored.adaptivePreviews)
    restored.adaptivePreviews = true
    restored = try decoder.decode(WorkspaceOptions.self, from: encoder.encode(restored))
    #expect(restored.adaptivePreviews)
    #expect(restored.previewWidth == 208)
    restored.adaptivePreviews = false
    restored.previewWidth = 164
    let fixed = try decoder.decode(WorkspaceOptions.self, from: encoder.encode(restored))
    #expect(!fixed.adaptivePreviews)
}

@MainActor @Test func switcherAddsColumnOnlyWhenBothTilesFit() {
    let model = WindowSwitcherModel()
    let items = (0 ..< 2).map { WindowSwitcherModel.Item(
        id: UUID(),
        pid: 1,
        appName: "Editor",
        title: "Test \($0)",
        isMinimized: false,
        icon: NSImage()
    ) }
    model.manualTileWidth = 228
    model.configure(items: items, style: .horizontal, backward: false, available: CGSize(width: 1200, height: 800))
    #expect(model.tileWidth == 228)
    #expect(model.fitsSingleRow)
    model.configure(items: items, style: .horizontal, backward: false, available: CGSize(width: 1200, height: 140))
    #expect(!model.fitsSingleRow)
    model.manualTileWidth = nil
    for width in [411, 412] {
        let size = CGSize(width: width, height: 380)
        model.configure(items: items, style: .horizontal, backward: false, available: size)
        #expect(model.gridColumns == (width == 412 ? 2 : 1))
        #expect(model.fitsSingleRow == (width == 412))
        #expect(model.preferredSize.width <= size.width - 2 * UISpace.group)
        #expect(model.preferredSize.height <= size.height - 2 * UISpace.group)
    }
}

@MainActor @Test func fastTabSelectionRequiresMatchingStrip() {
    let model = TabBarModel(key: "test")
    let items = (0 ..< 3).map { TabBarModel.Item(id: UUID(), title: "Doc \($0)", appName: "Editor", icon: NSImage(), width: 120) }
    let ids = items.map(\.id)
    model.update(items: items, active: ids[0], availableWidth: 180)
    var changes = 0
    let subscription = model.objectWillChange.sink { changes += 1 }
    defer { subscription.cancel() }
    #expect(!model.select(ids[1], members: ids.reversed()))
    #expect(!model.select(UUID(), members: ids))
    #expect(!model.select(ids[1], members: Array(ids.prefix(2))))
    #expect(model.activeID == ids[0])
    #expect(model.select(ids[2], members: ids))
    #expect(model.select(ids[2], members: ids))
    #expect(changes == 1)
    #expect(model.activeID == ids[2])
    #expect(model.panelWidth == 180)
    #expect(model.needsScrolling)
}

@MainActor @Test func tabAccessCheckDetectsRevocationWithoutCheckingCapture() {
    var allowed = true
    var captures = 0
    let permissions = PermissionsManager(checkAccessibility: { allowed }, checkScreenRecording: { captures += 1; return true })
    let initial = captures
    var changes = 0
    permissions.onAccessibilityChange = { changes += 1 }
    allowed = false
    permissions.refreshAccessibility()
    permissions.refreshAccessibility()
    #expect(!permissions.accessibilityTrusted)
    #expect(permissions.screenRecordingTrusted)
    #expect(changes == 1)
    #expect(captures == initial)
}

@Test func controlSocketTransfersLargeMessagesAndHandlesDisconnect() throws {
    var sockets: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
    let sender = sockets[0]
    let receiver = sockets[1]
    defer { close(sender) }
    let payload = Data(repeating: 65, count: 256 * 1024)
    let writer = DispatchGroup()
    DispatchQueue.global().async(group: writer) {
        #expect(ControlSocket.writeMessage(payload, to: sender))
        shutdown(sender, SHUT_WR)
    }
    let received = ControlSocket.readMessage(from: receiver, limit: payload.count + 1)
    close(receiver)
    writer.wait()
    #expect(received == payload)
    #expect(!ControlSocket.writeMessage(payload, to: sender))
}

@Test func controlSocketRejectsOversizedMessages() throws {
    var sockets: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
    defer {
        close(sockets[0])
        close(sockets[1])
    }
    try #require(ControlSocket.writeMessage(Data("1234".utf8), to: sockets[0]))
    #expect(ControlSocket.readMessage(from: sockets[1], limit: 4) == nil)
}

@MainActor @Test func switcherSkipsCachedAndFilteredThumbnailPublications() {
    let model = WindowSwitcherModel()
    let image = NSImage(size: NSSize(width: 32, height: 24))
    let items = ["Alpha", "Bravo"].map {
        WindowSwitcherModel.Item(id: UUID(), pid: 1, appName: "Editor", title: $0, isMinimized: false, icon: image, thumbnail: nil)
    }
    model.configure(items: items, style: .vertical, backward: false, available: CGSize(width: 800, height: 600))
    model.query = "Alpha"
    var publications = 0
    let subscription = model.$items.dropFirst().sink { _ in publications += 1 }
    defer { subscription.cancel() }
    model.updateThumbnails([items[1].id: image])
    #expect(publications == 0)
    model.updateThumbnails([items[0].id: image])
    model.updateThumbnails([items[0].id: image, items[1].id: image])
    #expect(publications == 1)
    #expect(model.selectedItem?.id == items[0].id)
    model.clearQuery()
    #expect(model.items.allSatisfy { $0.thumbnail === image })
}

@MainActor @Test func switcherKeepsLayoutAndSelectionDuringProgressiveCapture() {
    let model = WindowSwitcherModel()
    model.previewsEnabled = true
    let image = NSImage(size: NSSize(width: 240, height: 120))
    let items = (0 ..< 6).map {
        WindowSwitcherModel.Item(id: UUID(), pid: 1, appName: "Editor", title: "Doc \($0)", isMinimized: false, icon: image)
    }
    model.configure(items: items, style: .horizontal, backward: false, available: CGSize(width: 1200, height: 800))
    let size = model.preferredSize
    for (index, item) in items.reversed().enumerated() {
        model.updateThumbnails([item.id: image])
        #expect(model.items.compactMap(\.thumbnail).count == index + 1)
        #expect(model.selectedItem?.id == items[1].id)
        #expect(model.preferredSize == size)
    }
    model.clearSession()
    #expect(model.items.isEmpty)
    #expect(model.selectedItem == nil)
    model.updateThumbnails([items[0].id: image])
    #expect(model.items.isEmpty)
    model.configure(items: items, style: .horizontal, backward: true, available: size)
    #expect(model.selectedItem?.id == items.last?.id)
    #expect(model.items.allSatisfy { $0.thumbnail == nil })
}
