// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import CoreGraphics
import Foundation
import Testing
@testable import WindowryKit

private func display(width: Double = 1000, height: Double = 600,
                     visible: Rect? = nil, outerGapIgnored: Bool = true) -> DisplayInfo
{
    let frame = Rect(x: 0, y: 0, width: width, height: height)
    return DisplayInfo(id: 1, name: "Test Display", frame: frame, visibleFrame: visible ?? frame, isPrimary: true)
}

private func almost(_ a: Double, _ b: Double, _ tolerance: Double = 0.0001) -> Bool {
    abs(a - b) <= tolerance
}

private func rectEquals(_ a: Rect, _ b: Rect, _ tolerance: Double = 0.0001) -> Bool {
    almost(a.x, b.x, tolerance) && almost(a.y, b.y, tolerance)
        && almost(a.width, b.width, tolerance) && almost(a.height, b.height, tolerance)
}

@Test func leftAndRightHalvesFillVisibleFrame() {
    let d = display(visible: Rect(x: 0, y: 25, width: 1920, height: 1035))
    let config = SnapConfiguration(innerGap: 0, outerGap: 0)
    let left = SnapEngine.rect(for: .leftHalf, in: d, configuration: config)
    let right = SnapEngine.rect(for: .rightHalf, in: d, configuration: config)
    #expect(rectEquals(left, Rect(x: 0, y: 25, width: 960, height: 1035)))
    #expect(rectEquals(right, Rect(x: 960, y: 25, width: 960, height: 1035)))
    #expect(Rect(left.cgRect) == left)
}

@Test func thirdsAndTwoThirdsUseExactFractions() {
    let d = display(width: 1200, height: 600)
    let config = SnapConfiguration(innerGap: 0, outerGap: 0)
    #expect(rectEquals(SnapEngine.rect(for: .leftThird, in: d, configuration: config),
                       Rect(x: 0, y: 0, width: 400, height: 600)))
    #expect(rectEquals(SnapEngine.rect(for: .centerThird, in: d, configuration: config),
                       Rect(x: 400, y: 0, width: 400, height: 600)))
    #expect(rectEquals(SnapEngine.rect(for: .rightThird, in: d, configuration: config),
                       Rect(x: 800, y: 0, width: 400, height: 600)))
    #expect(rectEquals(SnapEngine.rect(for: .leftTwoThirds, in: d, configuration: config),
                       Rect(x: 0, y: 0, width: 800, height: 600)))
    #expect(rectEquals(SnapEngine.rect(for: .rightTwoThirds, in: d, configuration: config),
                       Rect(x: 400, y: 0, width: 800, height: 600)))
}

@Test func quartersAndSixthsTileWithoutOverlap() {
    let d = display(width: 900, height: 600)
    let config = SnapConfiguration(innerGap: 0, outerGap: 0)
    let quarters: [SnapPreset] = [.topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter]
    let quarterRects = quarters.map { SnapEngine.rect(for: $0, in: d, configuration: config) }
    #expect(rectEquals(quarterRects[0], Rect(x: 0, y: 0, width: 450, height: 300)))
    #expect(rectEquals(quarterRects[3], Rect(x: 450, y: 300, width: 450, height: 300)))
    #expect(quarterRects.reduce(0) { $0 + $1.area } == 540_000)

    let sixths: [SnapPreset] = [.topLeftSixth, .topCenterSixth, .topRightSixth,
                                .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth]
    let sixthRects = sixths.map { SnapEngine.rect(for: $0, in: d, configuration: config) }
    #expect(rectEquals(sixthRects[0], Rect(x: 0, y: 0, width: 300, height: 300)))
    #expect(rectEquals(sixthRects[4], Rect(x: 300, y: 300, width: 300, height: 300)))
    #expect(rectEquals(sixthRects[5], Rect(x: 600, y: 300, width: 300, height: 300)))
    #expect(sixthRects.reduce(0) { $0 + $1.area } == 540_000)
}

@Test func outerGapShrinksAvailableAreaAndFillRespectsIt() {
    let d = display(width: 1000, height: 700, visible: Rect(x: 0, y: 25, width: 1000, height: 675))
    let config = SnapConfiguration(innerGap: 10, outerGap: 10)
    let fill = SnapEngine.rect(for: .fill, in: d, configuration: config)
    #expect(rectEquals(fill, Rect(x: 10, y: 35, width: 980, height: 655)))
    let left = SnapEngine.rect(for: .leftHalf, in: d, configuration: config)
    #expect(rectEquals(left, Rect(x: 10, y: 35, width: 485, height: 655)))
}

@Test func arrangeColumnsAndRowsUseInnerGap() {
    let d = display(width: 1000, height: 700)
    let config = SnapConfiguration(innerGap: 10, outerGap: 10, minimumWidth: 50, minimumHeight: 50)
    let columns = SnapEngine.arrangeColumns(count: 3, in: d, configuration: config)
    #expect(columns.count == 3)
    #expect(rectEquals(columns[0], Rect(x: 10, y: 10, width: 320, height: 680)))
    #expect(rectEquals(columns[1], Rect(x: 340, y: 10, width: 320, height: 680)))
    #expect(rectEquals(columns[2], Rect(x: 670, y: 10, width: 320, height: 680)))
    let rows = SnapEngine.arrangeRows(count: 2, in: d, configuration: config)
    #expect(rectEquals(rows[0], Rect(x: 10, y: 10, width: 980, height: 335)))
    #expect(rectEquals(rows[1], Rect(x: 10, y: 355, width: 980, height: 335)))
    #expect(SnapEngine.arrangeColumns(count: 0, in: d).isEmpty)
}

@Test func balancedTreeBuildsExpectedGridFrames() throws {
    let ids = (0 ..< 4).map { _ in UUID() }
    let tree = try #require(LayoutTree(balancedWindows: ids))
    #expect(tree.windows == ids)
    let frames = tree.frames(in: Rect(x: 0, y: 0, width: 1000, height: 600), innerGap: 0)
    #expect(try rectEquals(#require(frames[ids[0]]), Rect(x: 0, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[1]]), Rect(x: 0, y: 300, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[2]]), Rect(x: 500, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[3]]), Rect(x: 500, y: 300, width: 500, height: 300)))
}

@Test func framesRespectInnerGap() throws {
    let ids = (0 ..< 3).map { _ in UUID() }
    let tree = try #require(LayoutTree(balancedWindows: ids))
    let frames = tree.frames(in: Rect(x: 0, y: 0, width: 1010, height: 610), innerGap: 10)
    // Root columns: usable 1000 -> 500 each; right column rows: usable 600 -> 300 each.
    #expect(try rectEquals(#require(frames[ids[0]]), Rect(x: 0, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[1]]), Rect(x: 0, y: 310, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[2]]), Rect(x: 510, y: 0, width: 500, height: 610)))
}

@Test func insertSplitsFocusedLeafAndAlternatesOrientation() throws {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    var tree = LayoutTree()
    tree.insert(a)
    #expect(tree.windows == [a])
    #expect(tree.root == .leaf(a))

    tree.insert(b, targeting: a)
    guard case let .split(o1, r1, f1, s1) = tree.root else { Issue.record("expected root split"); return }
    #expect(o1 == .columns)
    #expect(almost(r1, 0.5))
    #expect(f1 == .leaf(a))
    #expect(s1 == .leaf(b))

    // Splitting b (depth 1) alternates to rows.
    tree.insert(c, targeting: b)
    let frames = tree.frames(in: Rect(x: 0, y: 0, width: 1000, height: 600), innerGap: 0)
    #expect(try rectEquals(#require(frames[a]), Rect(x: 0, y: 0, width: 500, height: 600)))
    #expect(try rectEquals(#require(frames[b]), Rect(x: 500, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[c]), Rect(x: 500, y: 300, width: 500, height: 300)))

    // Splitting a (also depth 1) gives a vertical split in the left column.
    tree.insert(d, targeting: a)
    let frames2 = tree.frames(in: Rect(x: 0, y: 0, width: 1000, height: 600), innerGap: 0)
    #expect(try rectEquals(#require(frames2[a]), Rect(x: 0, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames2[d]), Rect(x: 0, y: 300, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames2[c]), Rect(x: 500, y: 300, width: 500, height: 300)))
}

@Test func insertIgnoresDuplicatesAndFallsBackForUnknownFocus() {
    let a = UUID(), b = UUID(), c = UUID()
    var tree = LayoutTree()
    tree.insert(a)
    tree.insert(a)
    #expect(tree.windows == [a])
    tree.insert(b, targeting: UUID())
    #expect(Set(tree.windows) == [a, b])
    // New window is placed next to the last window when focused is unknown.
    tree.insert(c, targeting: UUID())
    #expect(Set(tree.windows) == [a, b, c])
    #expect(tree.frames(in: Rect(x: 0, y: 0, width: 100, height: 100), innerGap: 0).count == 3)
}

@Test func removeCollapsesEmptyParentsAndKeepsSibling() throws {
    let a = UUID(), b = UUID(), c = UUID()
    var tree = try #require(LayoutTree(balancedWindows: [a, b, c]))
    let removedMiddle = tree.remove(b)
    #expect(removedMiddle)
    #expect(tree.windows == [a, c])
    let frames = tree.frames(in: Rect(x: 0, y: 0, width: 1000, height: 600), innerGap: 0)
    #expect(frames.count == 2)
    #expect(try rectEquals(#require(frames[a]), Rect(x: 0, y: 0, width: 500, height: 600)))
    #expect(try rectEquals(#require(frames[c]), Rect(x: 500, y: 0, width: 500, height: 600)))

    let removedFirst = tree.remove(a)
    #expect(removedFirst)
    #expect(tree.windows == [c])
    #expect(tree.root == .leaf(c))
    let removedLast = tree.remove(c)
    #expect(removedLast)
    #expect(tree.isEmpty)
    let removedMissing = tree.remove(c)
    #expect(!removedMissing)
}

@Test func focusNeighborFindsWindowsDirectionally() throws {
    let ids = (0 ..< 4).map { _ in UUID() }
    let tree = try #require(LayoutTree(balancedWindows: ids))
    let area = Rect(x: 0, y: 0, width: 1000, height: 600)
    #expect(tree.focusNeighbor(of: ids[0], direction: .right, in: area, innerGap: 0) == ids[2])
    #expect(tree.focusNeighbor(of: ids[0], direction: .down, in: area, innerGap: 0) == ids[1])
    #expect(tree.focusNeighbor(of: ids[0], direction: .up, in: area, innerGap: 0) == nil)
    #expect(tree.focusNeighbor(of: ids[0], direction: .left, in: area, innerGap: 0) == nil)
    #expect(tree.focusNeighbor(of: ids[1], direction: .right, in: area, innerGap: 0) == ids[3])
    #expect(tree.focusNeighbor(of: ids[3], direction: .left, in: area, innerGap: 0) == ids[1])
    #expect(tree.focusNeighbor(of: ids[3], direction: .up, in: area, innerGap: 0) == ids[2])
    #expect(tree.focusNeighbor(of: ids[2], direction: .down, in: area, innerGap: 0) == ids[3])
    #expect(tree.focusNeighbor(of: ids[2], direction: .left, in: area, innerGap: 0) == ids[0])
}

@Test func moveSwapsWithNeighborAndKeepsFocusWindow() throws {
    let ids = (0 ..< 4).map { _ in UUID() }
    var tree = try #require(LayoutTree(balancedWindows: ids))
    let area = Rect(x: 0, y: 0, width: 1000, height: 600)
    let movedRight = tree.move(ids[0], direction: .right, in: area, innerGap: 0)
    #expect(movedRight)
    let frames = tree.frames(in: area, innerGap: 0)
    #expect(try rectEquals(#require(frames[ids[0]]), Rect(x: 500, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[2]]), Rect(x: 0, y: 0, width: 500, height: 300)))
    let blockedMove = tree.move(ids[0], direction: .up, in: area, innerGap: 0)
    #expect(!blockedMove)
    let selfSwap = tree.swap(ids[0], ids[0])
    #expect(!selfSwap)
}

@Test func rotateClockwiseAndBackKeepsArrangement() throws {
    let ids = (0 ..< 4).map { _ in UUID() }
    var tree = try #require(LayoutTree(balancedWindows: ids))
    let original = tree
    tree.rotate(clockwise: true)
    let area = Rect(x: 0, y: 0, width: 1000, height: 600)
    let frames = tree.frames(in: area, innerGap: 0)
    // Clockwise: top-left A -> top-right; bottom-left B -> top-left; bottom-right D -> bottom-left; top-right C -> bottom-right.
    #expect(try rectEquals(#require(frames[ids[0]]), Rect(x: 500, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[1]]), Rect(x: 0, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[2]]), Rect(x: 500, y: 300, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[3]]), Rect(x: 0, y: 300, width: 500, height: 300)))
    tree.rotate(clockwise: false)
    #expect(tree == original)
}

@Test func flipAroundNearestSplitOnlyAffectsThatSubtree() throws {
    let ids = (0 ..< 4).map { _ in UUID() }
    var tree = try #require(LayoutTree(balancedWindows: ids))
    let area = Rect(x: 0, y: 0, width: 1000, height: 600)
    let flipped = tree.flip(around: ids[0])
    #expect(flipped)
    let frames = tree.frames(in: area, innerGap: 0)
    // The left column's row split flips: A and B swap vertical positions; right column untouched.
    #expect(try rectEquals(#require(frames[ids[0]]), Rect(x: 0, y: 300, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[1]]), Rect(x: 0, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[2]]), Rect(x: 500, y: 0, width: 500, height: 300)))
    #expect(try rectEquals(#require(frames[ids[3]]), Rect(x: 500, y: 300, width: 500, height: 300)))
    #expect(tree.orientation(around: ids[0]) == .rows)
    let missingFlip = tree.flip(around: UUID())
    #expect(!missingFlip)
}

@Test func toggleOrientationAndBalanceRatios() {
    let a = UUID(), b = UUID()
    var tree = LayoutTree(root: .split(orientation: .columns, ratio: 0.7, first: .leaf(a), second: .leaf(b)))
    #expect(tree.orientation(around: a) == .columns)
    let toggled = tree.setOrientation(around: a, to: .rows)
    #expect(toggled)
    #expect(tree.orientation(around: b) == .rows)
    let sameAgain = tree.setOrientation(around: a, to: .rows)
    #expect(!sameAgain)
    tree.balance()
    guard case let .split(orient, ratio, _, _) = tree.root else { Issue.record("expected split"); return }
    #expect(orient == .rows)
    #expect(almost(ratio, 0.5))
    #expect(tree.orientation(around: UUID()) == nil)
}

@Test func tabGroupFramesOnlyActiveMemberAndRemovalNormalizes() {
    let a = UUID(), b = UUID(), c = UUID()
    var tree = LayoutTree(root: .split(orientation: .columns, ratio: 0.5,
                                       first: .leaf(a), second: .tabs(TabGroup(members: [b, c], active: c))))
    let frames = tree.frames(in: Rect(x: 0, y: 0, width: 1000, height: 600), innerGap: 0)
    #expect(frames[a] != nil)
    #expect(frames[b] == nil)
    #expect(frames[c] != nil)
    #expect(tree.windows == [a, b, c])

    let removedActive = tree.remove(c)
    #expect(removedActive)
    #expect(tree.windows.contains(b))
    let removedTab = tree.remove(b)
    #expect(removedTab)
    #expect(tree.windows == [a])
    #expect(tree.root == .leaf(a))
}

@Test func minimumSizeClampsSplitRatios() throws {
    let a = UUID(), b = UUID()
    let columns = LayoutTree(root: .split(orientation: .columns, ratio: 0.2, first: .leaf(a), second: .leaf(b)))
    let colFrames = columns.frames(in: Rect(x: 0, y: 0, width: 500, height: 300), innerGap: 0, minimumWidth: 200)
    #expect(try almost(#require(colFrames[a]?.width), 200))
    #expect(try almost(#require(colFrames[b]?.width), 300))

    let rows = LayoutTree(root: .split(orientation: .rows, ratio: 0.9, first: .leaf(a), second: .leaf(b)))
    let rowFrames = rows.frames(in: Rect(x: 0, y: 0, width: 500, height: 400), innerGap: 0, minimumHeight: 150)
    #expect(try almost(#require(rowFrames[a]?.height), 250))
    #expect(try almost(#require(rowFrames[b]?.height), 150))
    // No sizing hints keeps the old behaviour.
    let free = columns.frames(in: Rect(x: 0, y: 0, width: 500, height: 300), innerGap: 0)
    #expect(try almost(#require(free[a]?.width), 100))
    #expect(try almost(#require(free[b]?.width), 400))
    _ = rows
}

@Test func minimumSizeWithGapKeepsBothSidesAtLeastMinimum() throws {
    let a = UUID(), b = UUID()
    let tree = LayoutTree(root: .split(orientation: .columns, ratio: 0.9, first: .leaf(a), second: .leaf(b)))
    // usable = 500 - 8 = 492; min fraction = 150 / 492; second must be 150.
    let frames = tree.frames(in: Rect(x: 0, y: 0, width: 500, height: 300), innerGap: 8, minimumWidth: 150)
    #expect(try almost(#require(frames[b]?.width), 150))
    #expect(try almost(#require(frames[a]?.width), 342))
    #expect(try almost(#require(frames[a]?.maxX) + 8, #require(frames[b]?.minX)))
}

@Test func orientationToggleRefusedWhenItWouldCrushWindows() {
    let a = UUID(), b = UUID()
    let tree = LayoutTree(root: .split(orientation: .columns, ratio: 0.5, first: .leaf(a), second: .leaf(b)))
    let short = Rect(x: 0, y: 0, width: 400, height: 201)
    // Rows would be (201 - 8) / 2 = 96.5 pt tall, below the 140 pt minimum.
    #expect(!tree.canSetOrientation(around: a, to: .rows, in: short, innerGap: 8, minimumWidth: 150, minimumHeight: 140))

    let tall = Rect(x: 0, y: 0, width: 400, height: 400)
    #expect(tree.canSetOrientation(around: a, to: .rows, in: tall, innerGap: 8, minimumWidth: 150, minimumHeight: 140))
    // Same orientation is not a change.
    #expect(!tree.canSetOrientation(around: a, to: .columns, in: tall, innerGap: 8, minimumWidth: 150, minimumHeight: 140))
    _ = b
}

@Test func insertFallsBackToPerpendicularOrientationWhenAxisIsTooNarrow() throws {
    let a = UUID(), b = UUID()
    var tree = LayoutTree()
    tree.insert(a)
    let narrow = Rect(x: 0, y: 0, width: 400, height: 300)
    // Columns need 2 * 200 + 8 = 408 pt, which does not fit in 400 pt. Rows need 2 * 140 + 8 = 288 pt and do fit.
    tree.insert(b, targeting: a, orientation: nil, in: narrow, innerGap: 8, minimumWidth: 200, minimumHeight: 140)
    guard case let .split(orient, ratio, first, second) = tree.root else { Issue.record("expected split"); return }
    #expect(orient == .rows)
    #expect(almost(ratio, 0.5))
    #expect(first == .leaf(a))
    #expect(second == .leaf(b))
    let frames = tree.frames(in: narrow, innerGap: 8, minimumWidth: 200, minimumHeight: 140)
    #expect(try #require(frames[a]?.height) >= 140 - 0.01)
    #expect(try #require(frames[b]?.height) >= 140 - 0.01)
}

@Test func insertKeepsNaturalOrientationWhenItFits() throws {
    let a = UUID(), b = UUID(), c = UUID()
    var tree = LayoutTree()
    tree.insert(a)
    let roomy = Rect(x: 0, y: 0, width: 1000, height: 600)
    tree.insert(b, targeting: a, orientation: nil, in: roomy, innerGap: 8, minimumWidth: 200, minimumHeight: 140)
    guard case let .split(orient, _, _, _) = tree.root else { Issue.record("expected split"); return }
    #expect(orient == .columns)
    // b sits in the right column at depth 1; the natural next split there is rows, which also fits.
    tree.insert(c, targeting: b, orientation: nil, in: roomy, innerGap: 8, minimumWidth: 200, minimumHeight: 140)
    let frames = tree.frames(in: roomy, innerGap: 8, minimumWidth: 200, minimumHeight: 140)
    #expect(try #require(frames[a]?.height) > 500)
    #expect(try #require(frames[b]?.width) > 400)
    #expect(try abs(#require(frames[b]?.height) - #require(frames[c]?.height)) < 0.5)
}

@Test func insertRetargetsToALargerLeafWhenFocusedRegionIsTooSmall() throws {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    // Left column (248 wide) is split into two 296-high windows; neither orientation fits there
    // with a 200 × 200 minimum and 8 pt gaps (columns need 408 wide, rows need 408 tall). The large right leaf (744 × 600) can take the split.
    let smallLeft = LayoutNode.split(orientation: .rows, ratio: 0.5, first: .leaf(a), second: .leaf(b))
    var tree = LayoutTree(root: .split(orientation: .columns, ratio: 0.25, first: smallLeft, second: .leaf(c)))
    let area = Rect(x: 0, y: 0, width: 1000, height: 600)
    tree.insert(d, targeting: a, orientation: nil, in: area, innerGap: 8, minimumWidth: 200, minimumHeight: 200)

    let frames = tree.frames(in: area, innerGap: 8, minimumWidth: 200, minimumHeight: 200)
    // The focused tiny leaf is untouched instead of being split into unusable slivers.
    #expect(try almost(#require(frames[a]?.width), 248))
    #expect(try almost(#require(frames[a]?.height), 296))
    // New window split the large right leaf horizontally (rows); both halves satisfy the minimums.
    #expect(try #require(frames[c]?.width) >= 200 && #require(frames[d]?.width) >= 200)
    #expect(try #require(frames[c]?.height) >= 140 && #require(frames[d]?.height) >= 140)
    #expect(try almost(#require(frames[c]?.width), #require(frames[d]?.width)))
    #expect(try almost(#require(frames[c]?.height) + 8 + #require(frames[d]?.height), #require(frames[b]?.maxY) - #require(frames[a]?.minY)))
    #expect(try #require(frames[c]?.minX) >= #require(frames[a]?.maxX))
    _ = b
}

@Test func dragSnapUsesWindowFrameForEdgesAndCorners() {
    let d = DisplayInfo(id: 1, name: "Test", frame: Rect(x: 0, y: 0, width: 1470, height: 956),
                        visibleFrame: Rect(x: 0, y: 33, width: 1470, height: 843), isPrimary: true)
    // A typical 700x500 window.
    func frame(x: Double, y: Double) -> Rect { Rect(x: x, y: y, width: 700, height: 500) }

    // Window top-left touches the screen's top-left corner; pointer is on the title bar inside it.
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 3, y: 36), pointer: CGPoint(x: 180, y: 55), in: d) == .topLeftQuarter)
    // Top-right corner.
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 767, y: 36), pointer: CGPoint(x: 900, y: 55), in: d) == .topRightQuarter)
    // Top edge centre → fill, even though the pointer is below the menu bar.
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 385, y: 34), pointer: CGPoint(x: 500, y: 55), in: d) == .fill)
    // Left edge only → left half. The pointer is well inside the window (title-bar grab offset).
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 5, y: 200), pointer: CGPoint(x: 250, y: 220), in: d) == .leftHalf)
    // Right edge only → right half.
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 760, y: 200), pointer: CGPoint(x: 800, y: 220), in: d) == .rightHalf)
    // Bottom-left and bottom-right corners.
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 2, y: 380), pointer: CGPoint(x: 120, y: 500), in: d) == .bottomLeftQuarter)
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 768, y: 380), pointer: CGPoint(x: 1000, y: 500), in: d) == .bottomRightQuarter)
    // Bottom centre is not a snap zone (avoids fighting the Dock).
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 385, y: 380), pointer: CGPoint(x: 600, y: 500), in: d) == nil)
    // Interior → no snap.
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 385, y: 200), pointer: CGPoint(x: 500, y: 220), in: d) == nil)
    // Right edge near top but window top does NOT reach the top: still right half, not a quarter.
    #expect(SnapEngine.dragSnapPreset(windowFrame: frame(x: 767, y: 120), pointer: CGPoint(x: 900, y: 140), in: d) == .rightHalf)
}

@Test func dragSnapOversizedWindowFallsBackToPointer() {
    let d = DisplayInfo(id: 1, name: "Test", frame: Rect(x: 0, y: 0, width: 1470, height: 956),
                        visibleFrame: Rect(x: 0, y: 33, width: 1470, height: 843), isPrimary: true)
    let huge = Rect(x: -20, y: 20, width: 1600, height: 900)
    #expect(SnapEngine.dragSnapPreset(windowFrame: huge, pointer: CGPoint(x: 2, y: 500), in: d) == .leftHalf)
    #expect(SnapEngine.dragSnapPreset(windowFrame: huge, pointer: CGPoint(x: 1468, y: 500), in: d) == .rightHalf)
    #expect(SnapEngine.dragSnapPreset(windowFrame: huge, pointer: CGPoint(x: 735, y: 35), in: d) == .fill)
    #expect(SnapEngine.dragSnapPreset(windowFrame: huge, pointer: CGPoint(x: 735, y: 500), in: d) == nil)
}

@Test func dragSnapIgnoresEdgesAWindowAlreadyTouchedAtDragStart() {
    let d = DisplayInfo(id: 1, name: "Test", frame: Rect(x: 0, y: 0, width: 1470, height: 956),
                        visibleFrame: Rect(x: 0, y: 33, width: 1470, height: 843), isPrimary: true)
    let rightHalf = Rect(x: 735, y: 41, width: 727, height: 827)
    let leftHalf = Rect(x: 8, y: 41, width: 727, height: 827)
    let fill = Rect(x: 8, y: 41, width: 1454, height: 827)

    // A right half is already full-height (touches top, bottom and right). Dragging it left must
    // yield a left half — the pre-existing top/bottom contact is not corner intent.
    #expect(SnapEngine.dragSnapPreset(windowFrame: leftHalf, pointer: CGPoint(x: 100, y: 467), in: d,
                                      baselineFrame: rightHalf, dragStartPointer: CGPoint(x: 1098, y: 467)) == .leftHalf)

    // Pulling a right half down toward the bottom-right corner expresses bottom + right intent.
    #expect(SnapEngine.dragSnapPreset(windowFrame: rightHalf, pointer: CGPoint(x: 1400, y: 900), in: d,
                                      baselineFrame: rightHalf, dragStartPointer: CGPoint(x: 1098, y: 467)) == .bottomRightQuarter)

    // Pushing a filled window to the left edge gives a left half, not a top-left quarter.
    #expect(SnapEngine.dragSnapPreset(windowFrame: fill, pointer: CGPoint(x: 20, y: 53), in: d,
                                      baselineFrame: fill, dragStartPointer: CGPoint(x: 735, y: 53)) == .leftHalf)

    // Dragging a right half up-left into the top-left corner gives the top-left quarter.
    #expect(SnapEngine.dragSnapPreset(windowFrame: leftHalf, pointer: CGPoint(x: 30, y: 40), in: d,
                                      baselineFrame: rightHalf, dragStartPointer: CGPoint(x: 1098, y: 467)) == .topLeftQuarter)

    // Sliding a left half horizontally across to the right edge gives a right half (not a quarter):
    // the pointer did not move upward toward the top zone.
    #expect(SnapEngine.dragSnapPreset(windowFrame: rightHalf, pointer: CGPoint(x: 1400, y: 467), in: d,
                                      baselineFrame: leftHalf, dragStartPointer: CGPoint(x: 371, y: 467)) == .rightHalf)

    // Sliding a top-left quarter rightwards at the same height gives a right half; moving up into
    // the top zone while doing so expresses a top-right quarter.
    let topLeftQuarter = Rect(x: 8, y: 41, width: 727, height: 413.5)
    let topRightQuarter = Rect(x: 735, y: 41, width: 727, height: 413.5)
    #expect(SnapEngine.dragSnapPreset(windowFrame: topRightQuarter, pointer: CGPoint(x: 1400, y: 53), in: d,
                                      baselineFrame: topLeftQuarter, dragStartPointer: CGPoint(x: 371, y: 53)) == .rightHalf)
    #expect(SnapEngine.dragSnapPreset(windowFrame: topRightQuarter, pointer: CGPoint(x: 1400, y: 40), in: d,
                                      baselineFrame: topLeftQuarter, dragStartPointer: CGPoint(x: 371, y: 70)) == .topRightQuarter)
}

@Test func standardConfigurationDefaultsToFourPointOuterMargin() {
    let config = SnapConfiguration()
    #expect(config.innerGap == 8)
    #expect(config.outerGap == 4)
    let d = display(width: 1000, height: 600)
    // 1000 x 600 visible frame inset by 4 pt → 992 x 592; left half reserves 4 pt for the shared gap.
    #expect(rectEquals(SnapEngine.rect(for: .leftHalf, in: d, configuration: config),
                       Rect(x: 4, y: 4, width: 492, height: 592)))
}

@Test func windowSearchMatchesTitleAppAndFuzzySubsequences() {
    #expect(WindowSearch.score(query: "safari", title: "Apple", appName: "Safari") != nil)
    #expect(WindowSearch.score(query: "sfr", title: "Safari — Start Page", appName: "Safari") != nil)
    #expect(WindowSearch.score(query: "start", title: "Safari — Start Page", appName: "Safari") != nil)
    #expect(WindowSearch.score(query: "zzzz", title: "Safari — Start Page", appName: "Safari") == nil)
    #expect(WindowSearch.score(query: "", title: "Anything", appName: "X") == 0)
    // Exact prefix outranks a looser subsequence match.
    let exact = WindowSearch.score(query: "term", title: "Terminal", appName: "Ghostty") ?? 0
    let fuzzy = WindowSearch.score(query: "term", title: "The Eternal Morning", appName: "Notes") ?? 0
    #expect(exact > fuzzy && fuzzy > 0)
}

@Test func windowSearchSupportsPinyinFullAndInitials() {
    let forms = WindowSearch.pinyinForms(of: "备忘录")
    #expect(forms.joined.contains("beiwanglu"))
    #expect(forms.initials.contains("bwl"))
    #expect(WindowSearch.score(query: "beiwang", title: "备忘录", appName: "备忘录") != nil)
    #expect(WindowSearch.score(query: "bwl", title: "备忘录", appName: "备忘录") != nil)
    #expect(WindowSearch.score(query: "备忘录", title: "备忘录", appName: "备忘录") != nil)
    #expect(WindowSearch.score(query: "xyz", title: "备忘录", appName: "备忘录") == nil)
}

@Test func windowSearchRankOrdersRelevantMatchesFirst() {
    let a = SearchCandidate(id: UUID(), title: "New Tab - Brave", appName: "Brave Browser")
    let b = SearchCandidate(id: UUID(), title: "冒险 — Notes", appName: "Notes")
    let c = SearchCandidate(id: UUID(), title: "Terminal — zsh", appName: "Ghostty")
    let ranked = WindowSearch.rank(query: "term", candidates: [a, b, c])
    #expect(ranked.map(\.id) == [c.id])
    let pinyin = WindowSearch.rank(query: "mx", candidates: [a, b, c])
    #expect(pinyin.map(\.id) == [b.id])
    // Empty query preserves caller order (MRU order in the switcher).
    #expect(WindowSearch.rank(query: "   ", candidates: [a, b, c]).map(\.id) == [a.id, b.id, c.id])
}

@Test func groupingWindowsSharesOneSlotAndSwitchesActiveTab() throws {
    let ids = (0 ..< 4).map { _ in UUID() }
    var tree = try #require(LayoutTree(balancedWindows: ids))
    let grouped = tree.group([ids[0], ids[1]], active: ids[0])
    #expect(grouped)
    #expect(tree.tabGroup(containing: ids[1])?.members == [ids[0], ids[1]])
    #expect(tree.tabGroup(containing: ids[1])?.active == ids[0])

    let area = Rect(x: 0, y: 0, width: 1000, height: 600)
    var frames = tree.frames(in: area, innerGap: 0)
    // Group occupies the left half; only the active member gets a frame.
    #expect(try rectEquals(#require(frames[ids[0]]), Rect(x: 0, y: 0, width: 500, height: 600)))
    #expect(frames[ids[1]] == nil)
    #expect(try rectEquals(#require(frames[ids[2]]), Rect(x: 500, y: 0, width: 500, height: 300)))
    let slots = tree.slots(in: area, innerGap: 0)
    #expect(slots.count == 3)
    #expect(slots.contains { if case let .tabs(group) = $0.content { return group.members == [ids[0], ids[1]] } else { return false } })

    let switched = tree.setActiveTab(ids[1])
    #expect(switched)
    frames = tree.frames(in: area, innerGap: 0)
    #expect(frames[ids[0]] == nil)
    #expect(try rectEquals(#require(frames[ids[1]]), Rect(x: 0, y: 0, width: 500, height: 600)))

    let reordered = tree.reorderTabs(containing: ids[1], order: [ids[1], ids[0]])
    #expect(reordered)
    #expect(tree.tabGroup(containing: ids[0])?.members == [ids[1], ids[0]])
    let badReorder = tree.reorderTabs(containing: ids[0], order: [ids[0]])
    #expect(!badReorder)
}

@Test func splitOutTabSplitsRegionAndKeepsRemainingTabsGrouped() throws {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    var tree = try #require(LayoutTree(balancedWindows: [a, b, c, d]))
    let grouped = tree.group([a, b], active: a)
    #expect(grouped)
    // Group [a,b] is the left half. Split b out: remaining a (leaf) + b side-by-side in the left half.
    let didSplit = tree.splitOutTab(b)
    #expect(didSplit)
    let area = Rect(x: 0, y: 0, width: 1000, height: 600)
    let frames = tree.frames(in: area, innerGap: 0)
    #expect(try rectEquals(#require(frames[a]), Rect(x: 0, y: 0, width: 250, height: 600)))
    #expect(try rectEquals(#require(frames[b]), Rect(x: 250, y: 0, width: 250, height: 600)))
    #expect(try rectEquals(#require(frames[c]), Rect(x: 500, y: 0, width: 500, height: 300)))
    #expect(tree.tabGroup(containing: a) == nil)
    #expect(tree.windows.count == 4)
    _ = c; _ = d
}

@Test func mergingIntoAnExistingTabGroupKeepsAllMembers() throws {
    let a = UUID(), b = UUID(), c = UUID()
    var tree = try #require(LayoutTree(balancedWindows: [a, b, c]))
    let firstGroup = tree.group([a, b], active: a)
    #expect(firstGroup)
    let merged = tree.group([a, b, c], active: c)
    #expect(merged)
    guard let group = tree.tabGroup(containing: a) else { Issue.record("expected merged tabs"); return }
    #expect(group.members == [a, b, c])
    #expect(group.active == c)
    #expect(tree.windows.count == 3)
    let slots = tree.slots(in: Rect(x: 0, y: 0, width: 1000, height: 600), innerGap: 0)
    #expect(slots.count == 1)
}

private extension CGRect {
    /// Small test helper so the CGRect round-trip assertion reads clearly.
    var cgRect: CGRect { self }
}

// MARK: - Custom shortcuts

@Test func shortcutDefaultsCoverAllBuiltinsWithoutConflicts() {
    let config = ShortcutConfiguration()
    let targets = ShortcutAction.allCases.map { ShortcutTarget.builtin($0) }
    #expect(ShortcutAction.allCases.count == 26)
    #expect(Set(targets).count == 26)
    for action in ShortcutAction.allCases {
        guard let binding = action.defaultBinding else {
            #expect(action.eighthPreset != nil)
            #expect(config.effectiveBinding(for: .builtin(action)) == nil)
            continue
        }
        #expect(binding.validation == .valid)
        #expect(config.effectiveBinding(for: .builtin(action)) == binding)
        #expect(config.conflict(for: binding, excluding: .builtin(action)) == nil)
    }
    #expect(ShortcutAction.arrowLeft.defaultBinding?.displayGlyph == "⌃⌥←")
    #expect(ShortcutAction.moveRight.defaultBinding?.displayGlyph == "⌃⌥⌘→")
    #expect(ShortcutAction.fill.defaultBinding?.displayGlyph == "⌃⌥F")
    #expect(ShortcutAction.quarterBottomRight.defaultBinding?.displayGlyph == "⌃⌥4")
    #expect(ShortcutAction.toggleFloat.defaultBinding?.displayGlyph == "⇧⌘T")
    #expect(ShortcutAction.toggleOrientation.defaultBinding?.displayGlyph == "⇧⌘Space")
    #expect(ShortcutAction.balance.defaultBinding?.displayGlyph == "⇧⌘R")
}

@Test func shortcutOverridesDisableResetAndRoundTrip() throws {
    var config = ShortcutConfiguration()
    let custom = KeyBinding(keyCode: 0x23, modifiers: [.control, .option]) // ⌃⌥P
    config.set(custom, for: .builtin(.fill))
    config.disable(.builtin(.balance))
    #expect(config.effectiveBinding(for: .builtin(.fill)) == custom)
    #expect(config.effectiveBinding(for: .builtin(.balance)) == nil)
    #expect(config.hasOverride(for: .builtin(.fill)))
    #expect(config.hasOverride(for: .builtin(.balance)))
    #expect(!config.hasOverride(for: .builtin(.toggleFloat)))

    let data = try config.encoded()
    let decoded = try #require(ShortcutConfiguration.decode(from: data))
    #expect(decoded == config)
    #expect(decoded.effectiveBinding(for: .builtin(.fill)) == custom)
    #expect(decoded.effectiveBinding(for: .builtin(.balance)) == nil)

    config.reset(.builtin(.fill))
    #expect(config.effectiveBinding(for: .builtin(.fill)) == ShortcutAction.fill.defaultBinding)
    config.resetAll()
    #expect(config.overrides.isEmpty)
    #expect(config.effectiveBinding(for: .builtin(.balance)) == ShortcutAction.balance.defaultBinding)
}

@Test func shortcutConflictDetectionSkipsDisabledAndExcludedTargets() throws {
    let recipeID = UUID()
    let recipeTarget = ShortcutTarget.recipe(recipeID)
    var config = ShortcutConfiguration()
    let chord = KeyBinding(keyCode: 0x23, modifiers: [.control, .option])
    config.set(chord, for: recipeTarget)
    #expect(config.effectiveBinding(for: recipeTarget) == chord)
    #expect(config.conflict(for: chord, excluding: .builtin(.fill), recipeTargets: [recipeTarget]) == recipeTarget)
    #expect(config.conflict(for: chord, excluding: recipeTarget, recipeTargets: [recipeTarget]) == nil)

    config.disable(.builtin(.toggleFloat))
    let toggleChord = try #require(ShortcutAction.toggleFloat.defaultBinding)
    #expect(config.conflict(for: toggleChord, excluding: .builtin(.fill)) == nil)
    config.set(toggleChord, for: .builtin(.fill))
    #expect(config.conflict(for: toggleChord, excluding: .builtin(.fill)) == nil)
    config.reset(.builtin(.fill))
    config.reset(.builtin(.toggleFloat))
    #expect(config.conflict(for: toggleChord, excluding: .builtin(.fill)) == .builtin(.toggleFloat))
}

@Test func shortcutValidationRejectsUnsafeChords() {
    #expect(KeyBinding(keyCode: 0x03, modifiers: []).validation == .missingPrimaryModifier)
    #expect(KeyBinding(keyCode: 0x03, modifiers: [.shift]).validation == .missingPrimaryModifier)
    #expect(KeyBinding(keyCode: 0x03, modifiers: [.control, .option]).validation == .valid)
    #expect(KeyBinding(keyCode: 53, modifiers: [.control, .option]).validation == .reservedKey)
    #expect(KeyBinding(keyCode: 55, modifiers: [.command]).validation == .reservedKey)
    #expect(KeyBinding(keyCode: 0x0C, modifiers: [.command]).validation == .systemReserved) // ⌘Q
    #expect(KeyBinding(keyCode: 0x31, modifiers: [.command]).validation == .systemReserved) // ⌘Space
    #expect(KeyBinding(keyCode: 0x0C, modifiers: [.control, .option]).validation == .valid)
    #expect(ShortcutValidation.missingPrimaryModifier.message != nil)
}

@Test func shortcutTargetsHaveStableStorageKeysAndPruneDeletedRecipes() {
    let keep = UUID(), drop = UUID()
    #expect(ShortcutTarget.builtin(.arrowLeft).storageKey == "builtin.arrowLeft")
    #expect(ShortcutTarget(storageKey: "builtin.fill") == .builtin(.fill))
    #expect(ShortcutTarget(storageKey: "recipe.\(keep.uuidString)") == .recipe(keep))
    #expect(ShortcutTarget(storageKey: "builtin.nope") == nil)
    #expect(ShortcutTarget(storageKey: "recipe.not-a-uuid") == nil)

    var config = ShortcutConfiguration()
    let chord = KeyBinding(keyCode: 0x23, modifiers: [.control, .option])
    config.set(chord, for: .recipe(keep))
    config.set(chord, for: .recipe(drop))
    config.set(chord, for: .builtin(.fill))
    config.pruneRecipeOverrides(validIDs: [keep])
    #expect(config.overrides["recipe.\(keep.uuidString)"] == .custom(chord))
    #expect(config.overrides["recipe.\(drop.uuidString)"] == nil)
    #expect(config.overrides["builtin.fill"] == .custom(chord))
}

// MARK: - Layout recipes

private func testDisplay(id: UInt32 = 1, name: String = "Test Display", primary: Bool = true,
                         frame: Rect = Rect(x: 0, y: 0, width: 1000, height: 600),
                         visible: Rect? = nil) -> DisplayInfo
{
    DisplayInfo(id: id, name: name, frame: frame, visibleFrame: visible ?? frame, isPrimary: primary)
}

private func makePlacement(app: String = "app.one", appName: String = "App One", title: String,
                           index: Int = 0, display: DisplayReference? = nil,
                           frame: NormalizedRect = NormalizedRect(x: 0, y: 0, width: 0.5, height: 1)) -> Placement
{
    Placement(matcher: WindowMatcher(bundleIdentifier: app, appName: appName, title: title, windowIndex: index),
              display: display ?? DisplayReference(id: 1, name: "Test Display", isPrimary: true),
              normalizedFrame: frame)
}

@Test func normalizedRectCapturesMapsAndClamps() {
    let usable = Rect(x: 0, y: 0, width: 1000, height: 600)
    let n = NormalizedRect(clamping: Rect(x: 250, y: 150, width: 500, height: 300), in: usable)
    #expect(almost(n.x, 0.25) && almost(n.y, 0.25) && almost(n.width, 0.5) && almost(n.height, 0.5))
    let target = n.rect(in: Rect(x: 10, y: 20, width: 800, height: 400))
    #expect(rectEquals(target, Rect(x: 210, y: 120, width: 400, height: 200)))

    let partial = NormalizedRect(clamping: Rect(x: -100, y: -50, width: 400, height: 300), in: usable)
    #expect(almost(partial.x, 0) && almost(partial.y, 0) && almost(partial.width, 0.3))
    let mapped = partial.rect(in: usable)
    #expect(mapped.x >= 0 && mapped.y >= 0 && mapped.x + mapped.width <= 1000 && mapped.y + mapped.height <= 600)
    #expect(rectEquals(mapped, Rect(x: 0, y: 0, width: 300, height: 250), 0.001))
}

@Test func layoutPlannerMatchesExactTitlesFirstThenAppFallback() {
    let display = testDisplay()
    let a = UUID(), b = UUID(), extra = UUID()
    let recipe = LayoutRecipe(name: "Work", placements: [
        makePlacement(title: "Doc A", index: 0, frame: NormalizedRect(x: 0, y: 0, width: 0.5, height: 1)),
        makePlacement(title: "Doc B", index: 1, frame: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1))
    ])
    let candidates = [
        RecipeCandidate(id: b, bundleIdentifier: "app.one", appName: "App One", title: "Doc B"),
        RecipeCandidate(id: extra, bundleIdentifier: "app.two", appName: "Extra", title: "Other"),
        RecipeCandidate(id: a, bundleIdentifier: "app.one", appName: "App One", title: "Doc A")
    ]
    let plan = LayoutRecipePlanner.plan(recipe: recipe, candidates: candidates, displays: [display], configuration: SnapConfiguration(outerGap: 0))
    #expect(plan.moves.count == 2)
    #expect(plan.missing.isEmpty)
    #expect(plan.moves[0].windowID == a && plan.moves[0].matchReason == .exactTitle)
    #expect(plan.moves[1].windowID == b && plan.moves[1].matchReason == .exactTitle)
    #expect(rectEquals(plan.moves[1].target, Rect(x: 500, y: 0, width: 500, height: 600)))
    #expect(plan.warnings.isEmpty)
}

@Test func layoutPlannerFallsBackWithinTheSameAppAndNeverReusesAWindow() {
    let display = testDisplay()
    let first = UUID(), second = UUID()
    let recipe = LayoutRecipe(name: "Fallback", placements: [
        makePlacement(title: "Old One", index: 0),
        makePlacement(title: "Old Two", index: 1)
    ])
    let candidates = [
        RecipeCandidate(id: second, bundleIdentifier: "app.one", appName: "App One", title: "New Two"),
        RecipeCandidate(id: first, bundleIdentifier: "app.one", appName: "App One", title: "New One")
    ]
    let plan = LayoutRecipePlanner.plan(recipe: recipe, candidates: candidates, displays: [display], configuration: SnapConfiguration(outerGap: 0))
    #expect(plan.moves.count == 2)
    #expect(plan.moves[0].windowID == second && plan.moves[0].matchReason == .appIndex)
    #expect(plan.moves[1].windowID == first && plan.moves[1].matchReason == .appRecent)

    // Only one same-app window exists for two placements: it is claimed once, the other is missing.
    let duplicateTitle = LayoutRecipe(name: "Duplicate", placements: [
        makePlacement(title: "Same", index: 0),
        makePlacement(title: "Same", index: 1)
    ])
    let one = UUID()
    let plan2 = LayoutRecipePlanner.plan(recipe: duplicateTitle,
                                         candidates: [RecipeCandidate(id: one, bundleIdentifier: "app.one", appName: "App One", title: "Same")],
                                         displays: [display], configuration: SnapConfiguration(outerGap: 0))
    #expect(plan2.moves.count == 1 && plan2.moves[0].windowID == one && plan2.moves[0].matchReason == .exactTitle)
    #expect(plan2.missing.count == 1 && plan2.missing[0].reason == .missingWindow)
    #expect(plan2.missing[0].placementID == duplicateTitle.placements[1].id)
}

@Test func layoutPlannerLeavesExtrasAndMinimizedWindowsAloneAndReportsMissing() {
    let display = testDisplay()
    let visible = UUID(), minimized = UUID(), extra = UUID()
    let recipe = LayoutRecipe(name: "Missing", placements: [
        makePlacement(title: "Gone", index: 0),
        makePlacement(app: "app.two", appName: "App Two", title: "Also Gone", index: 0)
    ])
    let candidates = [
        RecipeCandidate(id: visible, bundleIdentifier: "app.one", appName: "App One", title: "Gone"),
        RecipeCandidate(id: minimized, bundleIdentifier: "app.two", appName: "App Two", title: "Also Gone", isMinimized: true),
        RecipeCandidate(id: extra, bundleIdentifier: "app.three", appName: "Extra", title: "Untouched")
    ]
    let plan = LayoutRecipePlanner.plan(recipe: recipe, candidates: candidates, displays: [display], configuration: SnapConfiguration(outerGap: 0))
    #expect(plan.moves.count == 1 && plan.moves[0].windowID == visible)
    #expect(!plan.moves.contains { $0.windowID == minimized || $0.windowID == extra })
    #expect(plan.missing.count == 1 && plan.missing[0].reason == .missingWindow)
    #expect(plan.missing[0].placementID == recipe.placements[1].id)
}

@Test func layoutPlannerResolvesDisplaysByIDNameAndPrimaryFallback() {
    let primary = testDisplay(id: 1, name: "Built-in", primary: true, frame: Rect(x: 0, y: 0, width: 1000, height: 600),
                              visible: Rect(x: 0, y: 25, width: 1000, height: 575))
    let secondary = testDisplay(id: 2, name: "Studio", primary: false, frame: Rect(x: 1000, y: 0, width: 800, height: 600))
    let windowID = UUID()
    let candidate = [RecipeCandidate(id: windowID, bundleIdentifier: "app.one", appName: "App One", title: "Doc")]

    // Exact name fallback when the display id changes.
    let byName = LayoutRecipe(name: "Name", placements: [
        makePlacement(title: "Doc", display: DisplayReference(id: 99, name: "Studio", isPrimary: false),
                      frame: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1))
    ])
    let planName = LayoutRecipePlanner.plan(
        recipe: byName,
        candidates: candidate,
        displays: [primary, secondary],
        configuration: SnapConfiguration(outerGap: 0)
    )
    #expect(planName.moves.count == 1 && planName.moves[0].displayID == 2)
    #expect(rectEquals(planName.moves[0].target, Rect(x: 1400, y: 0, width: 400, height: 600)))

    // A single-display recipe falls back to the current primary display.
    let fallback = LayoutRecipe(name: "Single", placements: [
        makePlacement(title: "Doc", display: DisplayReference(id: 77, name: "Old Projector", isPrimary: false))
    ])
    let planFallback = LayoutRecipePlanner.plan(
        recipe: fallback,
        candidates: candidate,
        displays: [primary],
        configuration: SnapConfiguration(outerGap: 0)
    )
    #expect(planFallback.moves.count == 1 && planFallback.moves[0].displayID == 1)

    // A missing secondary display in a multi-display recipe is skipped with a warning.
    let multi = LayoutRecipe(name: "Multi", placements: [
        makePlacement(title: "Doc", display: DisplayReference(id: 1, name: "Built-in", isPrimary: true)),
        makePlacement(title: "Doc", display: DisplayReference(id: 3, name: "Gone", isPrimary: false))
    ])
    let planMulti = LayoutRecipePlanner.plan(recipe: multi, candidates: candidate, displays: [primary], configuration: SnapConfiguration(outerGap: 0))
    #expect(planMulti.moves.count == 1 && planMulti.moves[0].displayID == 1)
    #expect(planMulti.missing.count == 1 && planMulti.missing[0].reason == .missingDisplay)
    #expect(planMulti.warnings.count == 1)
}

@Test func layoutPlannerMapsNormalizedFramesIntoCurrentUsableArea() {
    let primary = testDisplay(id: 1, visible: Rect(x: 0, y: 25, width: 1000, height: 675))
    let id = UUID()
    let recipe = LayoutRecipe(name: "Gaps", placements: [
        makePlacement(title: "Doc", frame: NormalizedRect(x: 0, y: 0, width: 0.5, height: 1))
    ])
    let plan = LayoutRecipePlanner.plan(recipe: recipe,
                                        candidates: [RecipeCandidate(id: id, bundleIdentifier: "app.one", appName: "App One", title: "Doc")],
                                        displays: [primary], configuration: SnapConfiguration(innerGap: 8, outerGap: 10))
    // usable = (10, 35, 980, 655)
    #expect(rectEquals(plan.moves[0].target, Rect(x: 10, y: 35, width: 490, height: 655)))
}

@Test func layoutRecipeCodableRoundTripAndNameRules() throws {
    let recipe = LayoutRecipe(name: "Work · Day", placements: [
        makePlacement(title: "Doc", frame: NormalizedRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
    ])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(recipe)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(LayoutRecipe.self, from: data)
    #expect(decoded.id == recipe.id && decoded.name == recipe.name && decoded.schemaVersion == 1)
    #expect(decoded.placements.count == 1 && decoded.placements[0].normalizedFrame == recipe.placements[0].normalizedFrame)
    #expect(decoded.placements[0].matcher == recipe.placements[0].matcher)

    #expect(LayoutRecipeName.normalized("  Work  ") == "Work")
    #expect(LayoutRecipeName.normalized("   ") == nil)
    #expect(LayoutRecipeName.normalized("a/b") == nil)
    #expect(LayoutRecipeName.normalized("bad\nname") == nil)
    #expect(LayoutRecipeName.normalized(String(repeating: "x", count: 49)) == nil)
    #expect(LayoutRecipeName.slug(for: "Work · Day") == "work-day")
    #expect(LayoutRecipeName.slug(for: "设计") == "layout")
    #expect(LayoutRecipeName.matches("work", "Work"))
}

// MARK: - Login agent, exclusions, recipe launching

@Test func launchAgentPlistHasExpectedShape() throws {
    let plist = LaunchAgentPlist.propertyList(executablePath: "/Applications/Windowry.app/Contents/MacOS/Windowry")
    #expect(plist["Label"] as? String == "io.github.nomorebits.windowry")
    #expect(plist["ProgramArguments"] as? [String] == ["/Applications/Windowry.app/Contents/MacOS/Windowry"])
    #expect(plist["RunAtLoad"] as? Bool == true)
    #expect(plist["LimitLoadToSessionType"] as? String == "Aqua")
    let data = try LaunchAgentPlist.data(executablePath: "/tmp/Windowry")
    let decoded = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    #expect(decoded?["Label"] as? String == "io.github.nomorebits.windowry")
}

@Test func exclusionRulesValidateAndMatch() {
    let anyApp = ExclusionRule(bundleIdentifier: nil, appName: "Any App", titlePattern: "^Picture-in-Picture$")
    let bundleOnly = ExclusionRule(bundleIdentifier: "com.example.helper", appName: "Helper", titlePattern: nil)
    let invalid = ExclusionRule(bundleIdentifier: nil, appName: "Any App", titlePattern: "[")
    let empty = ExclusionRule(bundleIdentifier: nil, appName: "Any App", titlePattern: nil)
    let long = ExclusionRule(bundleIdentifier: nil, appName: "Any App", titlePattern: String(repeating: "a", count: 257))
    #expect(WindowExclusionEngine.validate(anyApp) == nil)
    #expect(WindowExclusionEngine.validate(bundleOnly) == nil)
    #expect(WindowExclusionEngine.validate(invalid) != nil)
    #expect(WindowExclusionEngine.validate(empty) != nil)
    #expect(WindowExclusionEngine.validate(long) != nil)

    let engine = WindowExclusionEngine(rules: [anyApp, bundleOnly])
    #expect(engine.isExcluded(bundleIdentifier: "com.other", title: "picture-in-picture"))
    #expect(!engine.isExcluded(bundleIdentifier: "com.other", title: "Picture-in-Picture — extra"))
    #expect(engine.isExcluded(bundleIdentifier: "com.example.helper", title: "anything"))
    #expect(!engine.isExcluded(bundleIdentifier: "com.example.other", title: "anything"))
    #expect(engine.matchCount(among: [
        ExclusionCandidate(bundleIdentifier: "com.example.helper", title: "A"),
        ExclusionCandidate(bundleIdentifier: "com.other", title: "Picture-in-Picture"),
        ExclusionCandidate(bundleIdentifier: "com.other", title: "Docs")
    ]) == 2)

    var disabled = bundleOnly
    disabled.enabled = false
    #expect(!WindowExclusionEngine(rules: [disabled]).isExcluded(bundleIdentifier: "com.example.helper", title: "anything"))
    #expect(WindowExclusionEngine.previewCount(for: disabled, among: [ExclusionCandidate(bundleIdentifier: "com.example.helper", title: "x")]) == 1)
}

@Test func legacyExclusionsMigrateToBundleRules() {
    let migrated = ExclusionRule.migrated(from: ["com.a", "com.b"]) { bundle in bundle == "com.a" ? "App A" : nil }
    #expect(migrated.count == 2)
    #expect(migrated[0].appName == "App A" && migrated[0].bundleIdentifier == "com.a" && migrated[0].titlePattern == nil && migrated[0].enabled)
    #expect(migrated[1].appName == "com.b")
}

@Test func layoutRecipeLaunchFlagIsOptionalAndRoundTrips() throws {
    let legacyJSON = Data("""
    {"schemaVersion":1,"id":"11111111-1111-1111-1111-111111111111","name":"Old","placements":[]}
    """.utf8)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let legacy = try decoder.decode(LayoutRecipe.self, from: legacyJSON)
    #expect(legacy.launchMissingApps == false)

    let recipe = LayoutRecipe(name: "Launch", launchMissingApps: true, placements: [makePlacement(title: "Doc")])
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoded = try decoder.decode(LayoutRecipe.self, from: encoder.encode(recipe))
    #expect(decoded.launchMissingApps == true)
    #expect(decoded.name == "Launch")
    #expect(decoded.id == recipe.id)
}

// MARK: - Capture signatures

@Test func thumbnailDecisionsAvoidUnnecessaryCapturesAndHandlePermissionChanges() {
    let id = UUID()
    let initial = ThumbnailChange.signatures(for: [(id: id, pid: 2, title: "Doc", width: 400, height: 300, isMinimized: false)])
    #expect(ThumbnailChange.decision(current: initial, captured: [:], screenRecording: true) == .capture)
    let captured = [id: initial[0]]
    #expect(ThumbnailChange.decision(current: initial, captured: captured, screenRecording: true) == .unchanged)
    let changed = ThumbnailChange.signatures(for: [(id: id, pid: 2, title: "Doc", width: 500, height: 300, isMinimized: false)])
    #expect(ThumbnailChange.decision(current: changed, captured: captured, screenRecording: true) == .capture)
    #expect(ThumbnailChange.changedSignatures(current: changed, captured: captured).map(\.id) == [id])
    let minimized = ThumbnailChange.signatures(for: [(id: id, pid: 2, title: "Doc", width: 0, height: 0, isMinimized: true)])
    #expect(ThumbnailChange.decision(current: minimized, captured: captured, screenRecording: true) == .capture)
    #expect(ThumbnailChange.decision(current: initial, captured: captured, screenRecording: false) == .clearIcons)
    #expect(ThumbnailChange.decision(current: [], captured: captured, screenRecording: true) == .capture)
}

@Test func recipeIndicesSurviveEarlierClaimsAndMissingSlots() {
    let candidates = (0 ..< 3).map { RecipeCandidate(id: UUID(), bundleIdentifier: "app.one", appName: "One", title: "New \($0)") }
    for indices in [[0, 1, 2], [4, 1, 2], [0, 1, -1]] {
        let recipe = LayoutRecipe(name: "Work", placements: indices.map { makePlacement(title: "", index: $0) })
        let plan = LayoutRecipePlanner.plan(recipe: recipe, candidates: candidates, displays: [testDisplay()], configuration: SnapConfiguration())
        #expect(plan.moves.map(\.windowID) == candidates.map(\.id))
    }
}

@Test func searchIndexPreservesOrderAcrossQueries() {
    let candidates = ["备忘录", "Notes", "Notes"].map { SearchCandidate(id: UUID(), title: $0, appName: "Editor") }
    let index = WindowSearch.Index(candidates)
    #expect(index.rank(query: "bwl") == [candidates[0]])
    #expect(index.rank(query: "notes") == Array(candidates.dropFirst()))
    #expect(index.rank(query: " ") == candidates)
}

@Test func snapDestinationsShareGapsWhileKeepingOuterMargins() {
    let d = display(width: 1000, height: 700)
    let config = SnapConfiguration(innerGap: 12, outerGap: 16)
    let left = SnapEngine.rect(for: .leftTwoThirds, in: d, configuration: config)
    let right = SnapEngine.rect(for: .rightThird, in: d, configuration: config)
    let top = SnapEngine.rect(for: .topLeftQuarter, in: d, configuration: config)
    let bottom = SnapEngine.rect(for: .bottomLeftQuarter, in: d, configuration: config)
    #expect(almost(right.minX - left.maxX, 12))
    #expect(almost(bottom.minY - top.maxY, 12))
    #expect(almost(left.minX, 16))
    #expect(almost(right.maxX, 984))
    #expect(almost(top.minY, 16))
    #expect(almost(bottom.maxY, 684))
}

@Test func edgeEighthUsesPointerColumnAndSupportsOffsetDisplays() {
    let frame = Rect(x: -1200, y: -400, width: 1200, height: 800)
    let visible = Rect(x: -1200, y: -376, width: 1200, height: 746)
    let d = DisplayInfo(id: 2, name: "External", frame: frame, visibleFrame: visible, isPrimary: false)
    for column in 0 ..< 4 {
        let x = Double(-1050 + column * 300)
        #expect(SnapEngine.edgeEighth(at: CGPoint(x: x, y: -387), in: d) == SnapPreset.eighths[column])
        #expect(SnapEngine.edgeEighth(at: CGPoint(x: x, y: 385), in: d) == SnapPreset.eighths[4 + column])
    }
    #expect(SnapEngine.edgeEighth(at: CGPoint(x: -600, y: 0), in: d) == nil)
    #expect(SnapEngine.edgeEighth(at: CGPoint(x: 0, y: 385), in: d) == .bottomEighth4)
    #expect(SnapEngine.edgeEighth(at: CGPoint(x: 1, y: 385), in: d) == nil)
}

@Test func mediaRowShortcutsKeepTheirBindingsAndShowFunctionKeyGuidance() {
    let f8 = KeyBinding(keyCode: 100, modifiers: [.control, .shift])
    #expect(f8.validation == .valid)
    #expect(f8.usesTopRowFunctionKey)
    #expect(!KeyBinding(keyCode: 40, modifiers: [.control, .shift]).usesTopRowFunctionKey)
    #expect(!KeyBinding(keyCode: 105, modifiers: [.control]).usesTopRowFunctionKey)
}

@Test func matchingPresetsUseEachDisplaysOwnSpacing() {
    let external = testDisplay(id: 2, name: "External", primary: false,
                               frame: Rect(x: -1440, y: -140, width: 1440, height: 900))
    let internalDisplay = testDisplay()
    let compact = SnapConfiguration(innerGap: 8, outerGap: 4)
    let roomy = SnapConfiguration(innerGap: 16, outerGap: 24)
    for (d, config) in [(internalDisplay, compact), (external, roomy)] {
        let first = SnapEngine.rect(for: .topEighth1, in: d, configuration: config)
        let next = SnapEngine.rect(for: .topEighth2, in: d, configuration: config)
        #expect(almost(first.minX, d.visibleFrame.minX + config.outerGap))
        #expect(almost(first.minY, d.visibleFrame.minY + config.outerGap))
        #expect(almost(next.minX - first.maxX, config.innerGap))
    }
}
