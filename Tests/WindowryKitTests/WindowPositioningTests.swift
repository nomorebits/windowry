// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import Foundation
import Testing
import WindowryKit
@testable import WindowryMac

private func area(_ boundary: WindowBoundary = .margin, minimum: CGSize = CGSize(width: 200, height: 140)) -> WindowArea {
    let frame = Rect(x: -1470, y: -90, width: 1470, height: 956)
    let visible = Rect(x: -1470, y: -57, width: 1470, height: 843)
    let screen = DisplayInfo(id: 2, name: "Left", frame: frame, visibleFrame: visible, isPrimary: false)
    return WindowArea(display: screen, config: SnapConfiguration(outerGap: 4, minimumWidth: minimum.width, minimumHeight: minimum.height),
                      boundary: boundary)
}

@Test func managedCornerFitsActualMinimumAndKeepsMargins() {
    let bounds = area()
    let slot = CGRect(x: -735, y: 365, width: 731, height: 417)
    #expect(bounds.requested(slot) == slot)
    let actual = bounds.fitted(slot, size: CGSize(width: 900, height: 600))
    #expect(actual == CGRect(x: -904, y: 182, width: 900, height: 600))
    #expect(area(.screen).fitted(slot, size: actual.size) == actual.offsetBy(dx: 4, dy: 4))
}

@Test func minimumsYieldToAvailableDisplay() {
    let bounds = area(minimum: CGSize(width: 1600, height: 1200))
    #expect(bounds.requested(CGRect(x: -900, y: 50, width: 200, height: 200)) == bounds.visible)
    let oversized = CGSize(width: 1900, height: 1400)
    #expect(bounds.centered(oversized).origin == bounds.visible.origin)
}

@Test func centeringUsesVisibleScreenAndPreservesDimensions() {
    let bounds = area()
    let size = CGSize(width: 731, height: 417)
    let frame = bounds.centered(size)
    #expect(frame.size == size)
    #expect(abs(frame.midX - bounds.visible.midX) <= 0.5)
    #expect(abs(frame.midY - bounds.visible.midY) <= 0.5)
}

@Test func draggingUsesPointerDeltaAndOptionalLimits() {
    let bounds = area()
    let initial = CGRect(x: -900, y: 100, width: 440, height: 280)
    let from = CGPoint(x: -800, y: 220)
    let to = CGPoint(x: -100, y: -80)
    #expect(bounds.dragged(initial, from: from, to: to, resizing: false, confined: false) == initial.offsetBy(dx: 700, dy: -300))
    let clipped = bounds.dragged(initial, from: from, to: to, resizing: false, confined: true)
    #expect(clipped.maxX == bounds.usable.maxX)
    #expect(clipped.minY == bounds.usable.minY)
    #expect(clipped.size == initial.size)
}

@Test func cornerResizeKeepsOppositeCornerAnchored() {
    let bounds = area()
    let initial = CGRect(x: -900, y: 100, width: 440, height: 280)
    for x in [initial.minX + 20, initial.maxX - 20] {
        for y in [initial.minY + 20, initial.maxY - 20] {
            let point = CGPoint(x: x, y: y)
            let left = x < initial.midX
            let top = y < initial.midY
            for sign in [-1.0, 1.0] {
                let end = CGPoint(x: x + (left ? 2000 : -2000) * sign, y: y + (top ? 2000 : -2000) * sign)
                let frame = bounds.dragged(initial, from: point, to: end, resizing: true, confined: true)
                #expect(bounds.usable.contains(frame))
                #expect(left ? frame.maxX == initial.maxX : frame.minX == initial.minX)
                #expect(top ? frame.maxY == initial.maxY : frame.minY == initial.minY)
                if sign > 0 { #expect(frame.size == bounds.minimum) }
            }
        }
    }
}

@Test func mouseModifierRequiresExactChord() {
    #expect(!WindowModifier.off.matches([]))
    #expect(!WindowModifier.controlOption.matches([.maskAlternate]))
    #expect(WindowModifier.controlOption.matches([.maskControl, .maskAlternate, .maskAlphaShift]))
    #expect(!WindowModifier.controlOption.matches([.maskControl, .maskAlternate, .maskShift]))
    #expect(WindowModifier.controlShift.matches([.maskControl, .maskShift]))
    #expect(WindowModifier.commandOption.matches([.maskCommand, .maskAlternate]))
}

@MainActor @Test func positioningPreferencesStartInactiveAndPersist() throws {
    let suite = "windowry.test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let prefs = Preferences(defaults: defaults)
    #expect(prefs.windowBoundary == .free)
    #expect(prefs.windowModifier == .off)
    #expect(!prefs.centerNewWindows)
    #expect(prefs.minimumWidth == 200 && prefs.minimumHeight == 140)
    prefs.windowBoundary = .margin
    prefs.windowModifier = .controlOption
    prefs.centerNewWindows = true
    prefs.minimumWidth = 350
    prefs.minimumHeight = 300
    let restored = Preferences(defaults: defaults)
    #expect(restored.minimumWidth == 350 && restored.minimumHeight == 300)
    #expect(restored.windowBoundary == .margin)
    #expect(restored.windowModifier == .controlOption)
    #expect(restored.centerNewWindows)
}
