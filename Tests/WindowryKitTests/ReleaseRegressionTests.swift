// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Testing
@testable import WindowryKit
@testable import WindowryMac

@MainActor @Test func switcherClampsVerticalMovesInPartialRows() {
    let model = WindowSwitcherModel()
    let items = (0 ..< 7)
        .map { WindowSwitcherModel.Item(id: UUID(), pid: 1, appName: "Editor", title: String($0), isMinimized: false, icon: NSImage()) }
    model.configure(items: items, style: .horizontal, backward: false, available: CGSize(width: 1440, height: 900))
    model.selectedIndex = 4
    model.move(.down)
    #expect(model.selectedIndex == 6)
    model.move(.down)
    #expect(model.selectedIndex == 1)
    model.move(.up)
    #expect(model.selectedIndex == 6)
    model.move(.next)
    #expect(model.selectedIndex == 0)
}

@MainActor @Test func thumbnailMatchRejectsAmbiguousWindows() {
    let frame = CGRect(x: 0, y: 0, width: 500, height: 400)
    let other = frame.offsetBy(dx: 520, dy: 0)
    #expect(WindowThumbnailService.match(title: "Doc", frame: frame, candidates: [("Doc", other), ("Doc", frame)]) == 1)
    #expect(WindowThumbnailService.match(title: "Doc", frame: frame, candidates: [("Doc", frame), ("Doc", frame)]) == nil)
    #expect(WindowThumbnailService.match(title: "Doc", frame: frame, candidates: [("Other", other)]) == nil)
    #expect(WindowThumbnailService.match(title: "Doc", frame: frame, candidates: [("Different AX title", frame)]) == 0)
    #expect(WindowThumbnailService.match(title: "", frame: frame, candidates: [("", other), ("", frame)]) == 1)
}

private let fixture = LayoutRecipe(name: "Example", launchMissingApps: true, placements: [
    Placement(matcher: .init(bundleIdentifier: "test.windowry.absent", appName: "Example", title: "Document", windowIndex: 0),
              display: .init(id: 1, name: "Example", isPrimary: true), normalizedFrame: .init(x: 0, y: 0, width: 0.1, height: 0.5))
])

@MainActor @Test func previewUsesRequestedFrameAndCountsPlannedMoves() throws {
    let bounds = Rect(x: -1440, y: 0, width: 1440, height: 900)
    let display = DisplayInfo(id: 1, name: "Example", frame: bounds, visibleFrame: bounds, isPrimary: true)
    let plan = LayoutRecipePlanner.plan(
        recipe: fixture,
        candidates: [.init(id: UUID(), bundleIdentifier: "test.windowry.absent", appName: "Example", title: "Document")],
        displays: [display],
        configuration: .init(),
        fit: { _, screen, rect in Rect(WindowArea(display: screen, config: .init()).requested(rect.cgRect)) }
    )
    let move = try #require(plan.moves.first)
    #expect(move.target.width == 200)
    #expect(move.target.minX < 0)
    let report = LayoutApplyReport(plan: plan, appliedWindowIDs: [], failures: [], adjustments: [], launchedApps: [])
    #expect(report.count(dryRun: true) == 1)
    #expect(report.count(dryRun: false) == 0)
}

@MainActor @Test func recipeErrorsAndMissingAppsRemainDistinct() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let permissions = PermissionsManager(checkAccessibility: { true }, checkScreenRecording: { false })
    let coordinator = WindowryCoordinator(preferences: Preferences(defaults: defaults), permissions: permissions)
    coordinator.layoutRecipes = [fixture]
    coordinator.recipeOperationInProgress = true
    do {
        _ = try await coordinator.applyLayoutRecipe(id: fixture.id)
        Issue.record("Busy operation was accepted")
    } catch LayoutRecipeActionError.busy {}
    coordinator.recipeOperationInProgress = false
    do {
        _ = try await coordinator.applyLayoutRecipe(id: UUID())
        Issue.record("Unknown layout was accepted")
    } catch LayoutRecipeActionError.notFound {}
    if !Displays.current().isEmpty {
        let report = try await coordinator.applyLayoutRecipe(id: fixture.id, dryRun: true)
        #expect(report.launchedApps.first?.outcome == "notInstalled")
        #expect(report.appliedWindowIDs.isEmpty)
    }
}

@Test func batchedWindowReadHandlesMissingValuesAndMinimizedDialogs() throws {
    var point = CGPoint(x: -1200, y: 60)
    var size = CGSize(width: 700, height: 500)
    let position = try #require(AXValueCreate(.cgPoint, &point))
    let dimensions = try #require(AXValueCreate(.cgSize, &size))
    var values: [AnyObject] = [kAXWindowRole as NSString, kAXStandardWindowSubrole as NSString, NSNumber(value: false),
                               NSNull(), position, dimensions, "Example" as NSString, NSNumber(value: true)]
    let parsed = try #require(WindowSnapshot.decode(values))
    #expect(parsed.frame == CGRect(origin: point, size: size))
    #expect(parsed.title == "Example")
    #expect(parsed.focused)
    values[3] = NSNumber(value: true)
    #expect(WindowSnapshot.decode(values) == nil)
    values[3] = NSNull()
    values[1] = kAXDialogSubrole as NSString
    values[4] = NSNull()
    #expect(WindowSnapshot.decode(values) == nil)
    values[2] = NSNumber(value: true)
    #expect(WindowSnapshot.decode(values)?.frame == .zero)
    #expect(WindowSnapshot.decode([]) == nil)
}

@MainActor @Test func switcherIgnoresLateImagesFromPreviousSession() {
    let model = WindowSwitcherModel()
    let icon = NSImage(size: CGSize(width: 32, height: 32))
    let items = (0 ..< 40).map { WindowSwitcherModel.Item(id: UUID(), pid: 1, appName: "Test", title: String($0), isMinimized: false, icon: icon) }
    let size = CGSize(width: 1200, height: 800)
    model.configure(items: items, style: .horizontal, backward: true, available: size)
    model.clearSession()
    model.configure(items: Array(items.prefix(3)), style: .horizontal, backward: false, available: size)
    model.updateThumbnails([items[39].id: icon])
    #expect(model.items.allSatisfy { $0.thumbnail == nil })
    model.updateThumbnails([items[2].id: icon])
    #expect(model.items[2].thumbnail === icon)
}

@Test func switcherInstructionsFollowKeysAndDismissalMode() {
    var options = WorkspaceOptions()
    for global in SwitchKey.allCases {
        for local in SwitchKey.allCases {
            options.switchKey = global
            options.appKey = local
            for sticky in [true, false] {
                options.sticky = sticky
                let grid = SwitcherStyle.horizontal.instructions(for: options)
                let search = SwitcherStyle.vertical.instructions(for: options)
                for hint in [grid, search] {
                    #expect(hint.contains("\(global.rawValue) + Tab"))
                    #expect(hint.contains("\(local.rawValue) + `"))
                }
                #expect(grid.contains("Return") == sticky)
                #expect(grid.contains("Release") != sticky)
                #expect(search.contains("type to search"))
            }
        }
    }
}
