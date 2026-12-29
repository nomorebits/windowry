// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import AppKit
import Foundation
import Testing
import WindowryKit
@testable import WindowryMac

private let monitor = DisplayInfo(id: 2, name: "Left", frame: Rect(x: -1501, y: -303, width: 1501, height: 963),
                                  visibleFrame: Rect(x: -1488, y: -277, width: 1487, height: 897), isPrimary: false)

@Test(arguments: SnapPreset.allCases)
func suggestionsCoverOnlyTheRemainder(_ preset: SnapPreset) {
    let configuration = SnapConfiguration(innerGap: 0, outerGap: 13)
    let cells = [preset] + SnapSuggestionLayout.remaining(after: preset)
    let bounds = SnapEngine.availableRect(for: monitor, configuration: configuration)
    let frames = cells.map { SnapEngine.rect(for: $0, in: monitor, configuration: configuration) }
    #expect(abs(frames.reduce(0) { $0 + $1.area } - bounds.area) < 0.001)
    for (index, frame) in frames.enumerated() {
        #expect(abs(frame.intersectionArea(with: bounds) - frame.area) < 0.001)
        for other in frames.dropFirst(index + 1) {
            #expect(frame.intersectionArea(with: other) < 0.001)
        }
    }
}

@Test func suggestionOrderAndExistingOccupants() {
    #expect(SnapSuggestionLayout.remaining(after: .leftHalf) == [.rightHalf])
    #expect(SnapSuggestionLayout.remaining(after: .bottomHalf) == [.topHalf])
    #expect(SnapSuggestionLayout.remaining(after: .centerThird) == [.leftThird, .rightThird])
    #expect(SnapSuggestionLayout.remaining(after: .leftTwoThirds) == [.rightThird])
    #expect(SnapSuggestionLayout.remaining(after: .bottomRightQuarter) == [.topLeftQuarter, .topRightQuarter, .bottomLeftQuarter])
    #expect(SnapSuggestionLayout.remaining(after: .fill).isEmpty)
    let frame = SnapEngine.rect(for: .rightThird, in: monitor).cgRect
    #expect(SnapSuggestionLayout.matches(frame.integral, target: frame))
    #expect(!SnapSuggestionLayout.matches(frame.offsetBy(dx: 4, dy: 0), target: frame))
}

@Test func suggestionDisplayScope() {
    let right = DisplayInfo(id: 1, name: "Right", frame: Rect(x: 0, y: 0, width: 1024, height: 768),
                            visibleFrame: Rect(x: 0, y: 24, width: 1024, height: 744), isPrimary: true)
    let screens = [right, monitor]
    let crossing = CGRect(x: -300, y: 70, width: 400, height: 400)
    #expect(SnapSuggestionLayout.includes(frame: crossing, on: monitor, screens: screens, acrossDisplays: false))
    #expect(!SnapSuggestionLayout.includes(frame: crossing, on: right, screens: screens, acrossDisplays: false))
    #expect(SnapSuggestionLayout.includes(frame: crossing, on: right, screens: screens, acrossDisplays: true))
    #expect(!SnapSuggestionLayout.includes(frame: .zero, on: right, screens: screens, acrossDisplays: false))
    #expect(SnapSuggestionLayout.includes(frame: .zero, on: monitor, screens: [monitor], acrossDisplays: false))
}

@Test func suggestionPagesAreBoundedAndReachable() throws {
    #expect(SnapSuggestionLayout(available: .zero, count: 1) == nil)
    #expect(SnapSuggestionLayout(available: CGSize(width: 600, height: 400), count: 0) == nil)
    for size in [CGSize(width: 240, height: 216), CGSize(width: 420, height: 330), CGSize(width: 2500, height: 1600)] {
        let layout = try #require(SnapSuggestionLayout(available: size, count: 101))
        #expect(layout.size.width <= size.width && layout.size.height <= size.height)
        #expect((1 ... 12).contains(layout.capacity))
        var selected = 0
        for _ in 0 ..< 101 { selected = layout.nextIndex(from: selected, key: 124, count: 101) }
        #expect(selected == 100)
        #expect(layout.nextIndex(from: 0, key: 123, count: 101) == 0)
        #expect(layout.nextIndex(from: selected, key: 126, count: 101) == selected - layout.columns)
        #expect(layout.nextIndex(from: 0, key: 125, count: 101) == layout.columns)
    }
}

@MainActor @Test func suggestionPreferencesRoundTrip() throws {
    let suite = "WindowrySuggestionTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let original = Preferences(defaults: defaults)
    #expect(original.snapSuggestionsEnabled && original.continueSnapSuggestions)
    #expect(!original.suggestMinimizedWindows && !original.suggestOtherDisplays)
    original.snapSuggestionsEnabled = false
    original.continueSnapSuggestions = false
    original.suggestOtherDisplays = true
    original.suggestMinimizedWindows = true
    let restored = Preferences(defaults: defaults)
    #expect(!restored.snapSuggestionsEnabled && !restored.continueSnapSuggestions)
    #expect(restored.suggestMinimizedWindows && restored.suggestOtherDisplays)
}

@Test func previewGridUsesDestinationShape() throws {
    let half = try #require(SnapSuggestionLayout(available: CGSize(width: 720, height: 850), count: 6))
    let quarter = try #require(SnapSuggestionLayout(available: CGSize(width: 720, height: 420), count: 6))
    #expect(half.columns == 2 && half.rows == 3)
    #expect(quarter.columns == 3 && quarter.rows == 2)
    #expect(half.cardSize.width > quarter.cardSize.width)
    #expect(half.nextIndex(from: 1, key: 125, count: 6) == 3)
    #expect(quarter.nextIndex(from: 1, key: 125, count: 6) == 4)
}

@Test func previewGridFitsCompactAndWideDestinations() throws {
    for size in [CGSize(width: 240, height: 216), CGSize(width: 450, height: 400),
                 CGSize(width: 1450, height: 420), CGSize(width: 2500, height: 1600)]
    {
        for count in 1 ... 16 {
            let grid = try #require(SnapSuggestionLayout(available: size, count: count))
            #expect(grid.size == size)
            let width = CGFloat(grid.columns) * grid.cardSize.width + CGFloat(grid.columns - 1) * UISpace.row
            let height = CGFloat(grid.rows) * (grid.cardSize.height + UISpace.row) + WindowryDesign.target
            #expect(width + 2 * UISpace.group <= grid.size.width + 0.001)
            #expect(height + 2 * UISpace.group <= grid.size.height + 0.001)
            #expect(grid.cardSize.width >= 156 && grid.cardSize.height >= 128)
        }
    }
}

@Test(arguments: [0.0, 4.0, 17.0, 48.0])
func suggestionsRespectOuterMarginExactlyOnce(_ gap: Double) throws {
    let config = SnapConfiguration(outerGap: gap)
    let snapped = SnapEngine.rect(for: .leftHalf, in: monitor, configuration: config)
    let destination = SnapEngine.rect(for: .rightHalf, in: monitor, configuration: config)
    let layout = try #require(SnapSuggestionLayout(available: destination.cgRect.size, count: 6))
    #expect(snapped.minX == monitor.visibleFrame.minX + gap)
    #expect(destination.minX - snapped.maxX == config.innerGap)
    #expect(destination.minX + layout.size.width == monitor.visibleFrame.maxX - gap)
    #expect(destination.minY == monitor.visibleFrame.minY + gap)
    #expect(destination.minY + layout.size.height == monitor.visibleFrame.maxY - gap)
}

@MainActor @Test func pointerAndKeyboardShareOneSelectionAcrossPages() throws {
    let layout = try #require(SnapSuggestionLayout(available: CGSize(width: 450, height: 400), count: 7))
    let model = SnapSuggestionModel(layout: layout, destination: .leftHalf, count: 7)
    let items = (0 ..< 7).map { index in
        let record = WindowRegistry.WindowRecord(id: UUID(), pid: getpid(), bundleIdentifier: "test", appName: "Editor",
                                                 title: "Window \(index)", frame: .zero, isMinimized: false,
                                                 element: AXUIElementCreateApplication(getpid()))
        return SnapSuggestionModel.Item(record, icon: NSImage(), thumbnail: nil)
    }
    #expect(layout.capacity == 4)
    model.items = Array(items.prefix(4))
    let point = CGPoint(x: 40, y: 60)
    model.pointerMoved(to: point)
    #expect(model.selected == 0)
    for (index, item) in items.enumerated() {
        item.hitFrame = CGRect(x: 30 + (index % 4 - 2) * 100, y: 50, width: 80, height: 80)
    }
    #expect(items[0].isSelected)
    model.pointerMoved(to: CGPoint(x: 40, y: 60))
    #expect(items[2].isSelected && !items[0].isSelected)
    #expect(model.selected == 2)
    model.selected = layout.nextIndex(from: model.selected, key: 125, count: model.count)
    #expect(model.page == 1)
    model.items = Array(items.suffix(3))
    #expect(items[4].isSelected)
    model.pointerMoved(to: point)
    #expect(model.selected == 4)
    items[6].hitFrame = CGRect(x: 130, y: 50, width: 80, height: 80)
    model.pointerMoved(to: CGPoint(x: 150, y: 60))
    #expect(model.selected == 6)
    model.pointerMoved(to: CGPoint(x: 40, y: 60))
    #expect(model.selected == 6)
    model.selected = layout.nextIndex(from: model.selected, key: 123, count: model.count)
    model.pointerMoved(to: CGPoint(x: 40, y: 60))
    #expect(model.selected == 5)
    #expect(items[5].isSelected && !items[6].isSelected)
}

@Test func suggestionPollingSlowsOnlyAfterPointerSettles() {
    #expect(SuggestionPointerRate.interval(sinceMovement: .milliseconds(149)) == 1.0 / 60)
    #expect(SuggestionPointerRate.interval(sinceMovement: .milliseconds(150)) == 1.0 / 15)
    #expect(SuggestionPointerRate.interval(sinceMovement: .seconds(10)) == 1.0 / 15)
    #expect(SuggestionPointerRate.interval(sinceMovement: .zero) == 1.0 / 60)
}
