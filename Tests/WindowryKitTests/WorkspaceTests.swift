// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Testing
import WindowryKit
@testable import WindowryMac

@Test func reattachOnlyLiveWindowsOnce() {
    var recovery = DisplayRecovery()
    let id = UUID(), gone = UUID()
    let bounds = Rect(x: -1000, y: 0, width: 1000, height: 900)
    let normalized = NormalizedRect(clamping: bounds, in: bounds)
    for window in [id, gone] { recovery.current[window] = .init(key: "external", normalized: normalized) }
    #expect(recovery.changes(connected: ["internal"], live: [id, gone]).isEmpty)
    recovery.current.removeAll()
    let moves = recovery.changes(connected: ["internal", "external"], live: [id])
    #expect(moves.count == 1)
    #expect(moves[id]?.normalized == normalized)
    recovery.acknowledge(id)
    #expect(recovery.changes(connected: ["external"], live: [id]).isEmpty)
}

@Test func placementRuleMatching() {
    var rule = PlacementRule()
    rule.bundle = "app.example"
    rule.pattern = "^Mail"
    #expect(rule.valid)
    #expect(rule.matches("app.example", "mail — inbox"))
    #expect(!rule.matches("other", "Mail"))
    rule.pattern = "["
    #expect(!rule.valid)
    rule.pattern = ""
    rule.action = .group
    #expect(!rule.valid)
    rule.partner = "other"
    #expect(rule.valid)
    rule.enabled = false
    #expect(!rule.matches(rule.bundle, "Mail"))
}

@MainActor @Test func settingsRoundTripAndAtomicRejection() throws {
    let key = "WindowryTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: key))
    defer { defaults.removePersistentDomain(forName: key) }
    let p = Preferences(defaults: defaults)
    p.workspace.sticky = true
    p.workspace.profiles["test"] = DisplayProfile(margin: 12, gap: 4)
    let data = try p.exportSettings()
    let expected = p.workspace
    p.workspace = WorkspaceOptions()
    try p.importSettings(data)
    #expect(p.workspace == expected)
    var invalid = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    invalid["innerGap"] = -1
    invalid["outerGap"] = 31
    let before = p.outerGap
    let bytes = try JSONSerialization.data(withJSONObject: invalid)
    #expect(throws: CocoaError.self) { try p.importSettings(bytes) }
    #expect(p.outerGap == before)
    #expect(Preferences(defaults: defaults).workspace == expected)
}

@Test func mergingSnapGroupsPreservesUniqueTabs() {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    let result = TabGroup.merging([b, c], with: [TabGroup(members: [a, b]), TabGroup(members: [c, d])], active: c)
    #expect(result.members == [b, c, a, d])
    #expect(result.active == c)
}

@MainActor @Test func switcherHonorsOpeningKeyAndStickySelection() async throws {
    for sticky in [true, false] {
        let tap = SwitcherEventTap()
        var settings = WorkspaceOptions()
        settings.sticky = sticky
        settings.switchKey = .option
        settings.appKey = .control
        tap.setOpeningStyle(vertical: false, workspace: settings)
        var committed = false
        var all = false
        tap.onOpen = { allApps, _ in all = allApps }
        tap.onCommit = { committed = true }
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: true))
        event.flags = .maskCommand
        #expect(tap.handle(type: .keyDown, event: event) != nil)
        event.flags = [.maskAlternate, .maskShift]
        #expect(tap.handle(type: .keyDown, event: event) == nil)
        event.flags = []
        _ = tap.handle(type: .flagsChanged, event: event)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        #expect(all)
        #expect(committed == !sticky)
    }
}

@Test func sameEdgePresetUsesDistinctDisplayTargetsAndTilingProfiles() throws {
    let builtIn = Rect(x: 0, y: 30, width: 1440, height: 850)
    let external = Rect(x: -1920, y: -120, width: 1920, height: 1080)
    let profiles: [(Rect, SnapConfiguration)] = [
        (builtIn, SnapConfiguration(innerGap: 8, outerGap: 4)),
        (external, SnapConfiguration(innerGap: 16, outerGap: 24))
    ]
    let tree = try #require(LayoutTree(balancedWindows: [UUID(), UUID()]))
    var previewTargets: [Rect] = []
    for (index, entry) in profiles.enumerated() {
        let (bounds, config) = entry
        let display = DisplayInfo(id: UInt32(index + 1), name: "Test display", frame: bounds, visibleFrame: bounds, isPrimary: index == 0)
        let pointer = CGPoint(x: bounds.minX + bounds.width / 8, y: bounds.minY)
        let preset = try #require(SnapEngine.edgeEighth(at: pointer, in: display))
        #expect(preset == .topEighth1)
        let target = SnapEngine.rect(for: preset, in: display, configuration: config)
        #expect(target.minX == bounds.minX + config.outerGap)
        previewTargets.append(target)

        let usable = SnapEngine.availableRect(for: display, configuration: config)
        let tiles = tree.frames(in: usable, innerGap: config.innerGap).values.sorted { $0.minX < $1.minX }
        try #require(tiles.count == 2)
        #expect(tiles[0].minX == bounds.minX + config.outerGap)
        #expect(tiles[1].maxX == bounds.maxX - config.outerGap)
        #expect(tiles[1].minX - tiles[0].maxX == config.innerGap)
        #expect(tiles.allSatisfy { $0.minY == usable.minY && $0.maxY == usable.maxY })
    }
    #expect(previewTargets[0] != previewTargets[1])
}

@Test func reconnectPreservesRelativePositionOnTheSameDisplayIdentity() throws {
    let id = UUID()
    let original = Rect(x: -1600, y: 40, width: 1600, height: 800)
    let originalWindow = Rect(x: -1200, y: 240, width: 800, height: 400)
    var recovery = DisplayRecovery()
    recovery.current[id] = .init(key: "external", normalized: NormalizedRect(clamping: originalWindow, in: original))
    #expect(recovery.changes(connected: ["internal"], live: [id]).isEmpty)
    #expect(recovery.changes(connected: ["internal", "different-external"], live: [id]).isEmpty)
    let returning = try #require(recovery.changes(connected: ["internal", "external"], live: [id])[id])
    #expect(returning.normalized.rect(in: original) == originalWindow)
    let rearranged = Rect(x: 1440, y: -100, width: 1920, height: 1000)
    #expect(returning.normalized.rect(in: rearranged) == Rect(x: 1920, y: 150, width: 960, height: 500))
    #expect(recovery.changes(connected: ["internal", "external"], live: [id])[id] != nil)
    recovery.acknowledge(id)
    #expect(recovery.changes(connected: ["internal", "external"], live: [id]).isEmpty)
}
