// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import CoreGraphics
import Foundation

/// A rectangle in AX (top-left origin) global display coordinates.
/// All WindowryKit layout math uses this single coordinate space.
public struct Rect: Equatable, Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.init(x: Double(rect.origin.x), y: Double(rect.origin.y),
                  width: Double(rect.size.width), height: Double(rect.size.height))
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var area: Double { max(0, width) * max(0, height) }

    /// Shrinks the rectangle on every side; width/height never go below zero.
    public func inset(by amount: Double) -> Rect {
        Rect(x: x + amount, y: y + amount,
             width: max(0, width - 2 * amount), height: max(0, height - 2 * amount))
    }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= minX && px <= maxX && py >= minY && py <= maxY
    }

    public func intersectionArea(with other: Rect) -> Double {
        let w = min(maxX, other.maxX) - max(minX, other.minX)
        let h = min(maxY, other.maxY) - max(minY, other.minY)
        return max(0, w) * max(0, h)
    }

    /// Approximate equality used to avoid redundant Accessibility writes.
    public func isApproximatelyEqual(to other: Rect, tolerance: Double = 0.75) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }

    /// AX uses top-left origins; Cocoa screens use bottom-left origins.
    public static func cocoa(fromAX rect: Rect, primaryHeight: Double) -> Rect {
        Rect(x: rect.x, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    public static func ax(fromCocoa rect: Rect, primaryHeight: Double) -> Rect {
        Rect(x: rect.x, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

public enum Direction: String, CaseIterable, Codable, Sendable {
    case left, right, up, down

    public var opposite: Direction {
        switch self {
        case .left: return .right
        case .right: return .left
        case .up: return .down
        case .down: return .up
        }
    }
}

/// A physical display, with frames converted to AX top-left global coordinates.
public struct DisplayInfo: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let name: String
    public var frame: Rect
    public var visibleFrame: Rect
    public var isPrimary: Bool

    public init(id: UInt32, name: String, frame: Rect, visibleFrame: Rect, isPrimary: Bool) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isPrimary = isPrimary
    }
}

/// Spacing and minimum-size constraints for snapping and flow layouts.
public struct SnapConfiguration: Equatable, Sendable, Codable {
    /// Space between adjacent tiled windows.
    public var innerGap: Double
    /// Space kept between the tiled area and the display's visible frame.
    public var outerGap: Double
    public var minimumWidth: Double
    public var minimumHeight: Double

    public init(innerGap: Double = 8, outerGap: Double = 4, minimumWidth: Double = 200, minimumHeight: Double = 140) {
        self.innerGap = innerGap
        self.outerGap = outerGap
        self.minimumWidth = minimumWidth
        self.minimumHeight = minimumHeight
    }

    public static let standard = SnapConfiguration()
}

/// The 18 presets of the 3 × 6 snap grid concept plus Fill.
public enum SnapPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeftQuarter, topRightQuarter, bottomLeftQuarter, bottomRightQuarter
    case leftThird, centerThird, rightThird
    case leftTwoThirds, rightTwoThirds
    case topLeftSixth, topCenterSixth, topRightSixth
    case bottomLeftSixth, bottomCenterSixth, bottomRightSixth
    case topEighth1, topEighth2, topEighth3, topEighth4
    case bottomEighth1, bottomEighth2, bottomEighth3, bottomEighth4
    case fill

    public var id: String { rawValue }

    public static let eighths: [SnapPreset] = [
        .topEighth1,
        .topEighth2,
        .topEighth3,
        .topEighth4,
        .bottomEighth1,
        .bottomEighth2,
        .bottomEighth3,
        .bottomEighth4
    ]
    public var eighthIndex: Int? { Self.eighths.firstIndex(of: self) }

    public var displayName: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeftQuarter: return "Top Left Quarter"
        case .topRightQuarter: return "Top Right Quarter"
        case .bottomLeftQuarter: return "Bottom Left Quarter"
        case .bottomRightQuarter: return "Bottom Right Quarter"
        case .leftThird: return "Left Third"
        case .centerThird: return "Center Third"
        case .rightThird: return "Right Third"
        case .leftTwoThirds: return "Left Two Thirds"
        case .rightTwoThirds: return "Right Two Thirds"
        case .topLeftSixth: return "Top Left Sixth"
        case .topCenterSixth: return "Top Center Sixth"
        case .topRightSixth: return "Top Right Sixth"
        case .bottomLeftSixth: return "Bottom Left Sixth"
        case .bottomCenterSixth: return "Bottom Center Sixth"
        case .bottomRightSixth: return "Bottom Right Sixth"
        case .topEighth1: return "Top Eighth 1"
        case .topEighth2: return "Top Eighth 2"
        case .topEighth3: return "Top Eighth 3"
        case .topEighth4: return "Top Eighth 4"
        case .bottomEighth1: return "Bottom Eighth 1"
        case .bottomEighth2: return "Bottom Eighth 2"
        case .bottomEighth3: return "Bottom Eighth 3"
        case .bottomEighth4: return "Bottom Eighth 4"
        case .fill: return "Fill Screen"
        }
    }
}

/// Pure geometry for the 3 × 6 grid: halves, thirds, quarters, sixths, eighths and fill.
public enum SnapEngine {
    public static func availableRect(for display: DisplayInfo, configuration: SnapConfiguration = .standard) -> Rect {
        display.visibleFrame.inset(by: max(0, configuration.outerGap))
    }

    public static func rect(for preset: SnapPreset,
                            in display: DisplayInfo,
                            configuration: SnapConfiguration = .standard) -> Rect
    {
        let f = availableRect(for: display, configuration: configuration)
        let halfW = f.width / 2
        let halfH = f.height / 2
        let thirdW = f.width / 3
        let twoThirdW = f.width * 2 / 3

        func cell(x offsetX: Double, y offsetY: Double, width: Double, height: Double) -> Rect {
            // Each adjoining cell contributes half the gap. Outside edges keep the full margin.
            let halfGap = max(0, configuration.innerGap) / 2
            let xInset = min(halfGap, width / 3)
            let yInset = min(halfGap, height / 3)
            let leading = offsetX > 0 ? xInset : 0
            let trailing = offsetX + width < f.width - 0.000_001 ? xInset : 0
            let top = offsetY > 0 ? yInset : 0
            let bottom = offsetY + height < f.height - 0.000_001 ? yInset : 0
            return Rect(x: f.x + offsetX + leading, y: f.y + offsetY + top,
                        width: width - leading - trailing, height: height - top - bottom)
        }

        switch preset {
        case .leftHalf: return cell(x: 0, y: 0, width: halfW, height: f.height)
        case .rightHalf: return cell(x: halfW, y: 0, width: halfW, height: f.height)
        case .topHalf: return cell(x: 0, y: 0, width: f.width, height: halfH)
        case .bottomHalf: return cell(x: 0, y: halfH, width: f.width, height: halfH)
        case .topLeftQuarter: return cell(x: 0, y: 0, width: halfW, height: halfH)
        case .topRightQuarter: return cell(x: halfW, y: 0, width: halfW, height: halfH)
        case .bottomLeftQuarter: return cell(x: 0, y: halfH, width: halfW, height: halfH)
        case .bottomRightQuarter: return cell(x: halfW, y: halfH, width: halfW, height: halfH)
        case .leftThird: return cell(x: 0, y: 0, width: thirdW, height: f.height)
        case .centerThird: return cell(x: thirdW, y: 0, width: thirdW, height: f.height)
        case .rightThird: return cell(x: 2 * thirdW, y: 0, width: thirdW, height: f.height)
        case .leftTwoThirds: return cell(x: 0, y: 0, width: twoThirdW, height: f.height)
        case .rightTwoThirds: return cell(x: thirdW, y: 0, width: twoThirdW, height: f.height)
        case .topLeftSixth: return cell(x: 0, y: 0, width: thirdW, height: halfH)
        case .topCenterSixth: return cell(x: thirdW, y: 0, width: thirdW, height: halfH)
        case .topRightSixth: return cell(x: 2 * thirdW, y: 0, width: thirdW, height: halfH)
        case .bottomLeftSixth: return cell(x: 0, y: halfH, width: thirdW, height: halfH)
        case .bottomCenterSixth: return cell(x: thirdW, y: halfH, width: thirdW, height: halfH)
        case .bottomRightSixth: return cell(x: 2 * thirdW, y: halfH, width: thirdW, height: halfH)
        case .topEighth1, .topEighth2, .topEighth3, .topEighth4, .bottomEighth1, .bottomEighth2, .bottomEighth3, .bottomEighth4:
            let index = preset.eighthIndex ?? 0
            let column = f.width / 4
            return cell(x: Double(index % 4) * column, y: index < 4 ? 0 : halfH, width: column, height: halfH)
        case .fill: return f
        }
    }

    /// Equal-width columns separated by the inner gap (used by Snap "Arrange Windows").
    public static func arrangeColumns(count: Int,
                                      in display: DisplayInfo,
                                      configuration: SnapConfiguration = .standard) -> [Rect]
    {
        guard count > 0 else { return [] }
        let f = availableRect(for: display, configuration: configuration)
        let gap = max(0, configuration.innerGap)
        let width = max(0, (f.width - gap * Double(count - 1)) / Double(count))
        return (0 ..< count).map { index in
            Rect(x: f.x + Double(index) * (width + gap), y: f.y, width: width, height: f.height)
        }
    }

    /// Equal-height rows separated by the inner gap.
    public static func arrangeRows(count: Int,
                                   in display: DisplayInfo,
                                   configuration: SnapConfiguration = .standard) -> [Rect]
    {
        guard count > 0 else { return [] }
        let f = availableRect(for: display, configuration: configuration)
        let gap = max(0, configuration.innerGap)
        let height = max(0, (f.height - gap * Double(count - 1)) / Double(count))
        return (0 ..< count).map { index in
            Rect(x: f.x, y: f.y + Double(index) * (height + gap), width: f.width, height: height)
        }
    }
}

public extension SnapEngine {
    /// Option-drag uses the pointer's column at the top or bottom edge.
    static func edgeEighth(at pointer: CGPoint, in display: DisplayInfo, tolerance: Double = 24) -> SnapPreset? {
        let visible = display.visibleFrame
        guard visible.width > 0, visible.height > 0,
              pointer.x >= visible.minX, pointer.x <= visible.maxX,
              pointer.y >= display.frame.minY, pointer.y <= display.frame.maxY else { return nil }
        let edge = min(max(0, tolerance), visible.height / 4)
        let column = min(3, Int((pointer.x - visible.minX) / visible.width * 4))
        if pointer.y <= visible.minY + edge { return SnapPreset.eighths[column] }
        if pointer.y >= visible.maxY - edge { return SnapPreset.eighths[4 + column] }
        return nil
    }

    /// Resolves the snap preview for a window being dragged.
    ///
    /// Hit-testing uses the dragged window's frame so corners trigger even when the pointer sits
    /// on the title bar below the window top. For windows that already touch an edge at drag start
    /// (for example a full-height left/right half), that pre-existing contact must not be mistaken
    /// for intent: such an edge only counts when the pointer deliberately moves toward it / into its
    /// outer zone. Edges newly reached during this drag always count.
    static func dragSnapPreset(windowFrame frame: Rect, pointer: CGPoint?, in display: DisplayInfo,
                               tolerance: Double = 24,
                               baselineFrame: Rect? = nil, dragStartPointer: CGPoint? = nil) -> SnapPreset?
    {
        let visible = display.visibleFrame
        let fits = frame.width <= visible.width + 2 && frame.height <= visible.height + 2
        if fits {
            func touched(_ rect: Rect) -> (left: Bool, right: Bool, top: Bool, bottom: Bool) {
                (rect.minX <= visible.minX + tolerance,
                 rect.maxX >= visible.maxX - tolerance,
                 rect.minY <= visible.minY + tolerance,
                 rect.maxY >= visible.maxY - tolerance)
            }
            let now = touched(frame)
            let was = baselineFrame.map(touched) ?? (false, false, false, false)
            let px = pointer.map { Double($0.x) }
            let py = pointer.map { Double($0.y) }
            let dx = px.map { p in dragStartPointer.map { p - Double($0.x) } ?? 0 } ?? 0
            let dy = py.map { p in dragStartPointer.map { p - Double($0.y) } ?? 0 } ?? 0

            // A previously touched edge needs deliberate movement toward it plus pointer proximity
            // to the outer screen zone. Newly touched edges count immediately.
            func active(_ edge: WritableKeyPath<(left: Bool, right: Bool, top: Bool, bottom: Bool), Bool>,
                        _ pointerNear: Bool, _ movedToward: Bool) -> Bool
            {
                guard now[keyPath: edge] else { return false }
                if !was[keyPath: edge] { return true }
                return pointerNear && movedToward
            }
            let pointerNearLeft = (px ?? .infinity) <= visible.minX + 170
            let pointerNearRight = (px ?? -.infinity) >= visible.maxX - 170
            let pointerNearTop = (py ?? .infinity) <= visible.minY + 110
            let pointerNearBottom = (py ?? -.infinity) >= visible.maxY - 100

            let left = active(\.left, pointerNearLeft, dx < -16)
            let right = active(\.right, pointerNearRight, dx > 16)
            let top = active(\.top, pointerNearTop, dy < -16)
            let bottom = active(\.bottom, pointerNearBottom, dy > 16)

            if top {
                if left, right { return (px ?? frame.midX) < visible.midX ? .topLeftQuarter : .topRightQuarter }
                if left { return .topLeftQuarter }
                if right { return .topRightQuarter }
                return .fill
            }
            if bottom {
                if left, right { return (px ?? frame.midX) < visible.midX ? .bottomLeftQuarter : .bottomRightQuarter }
                if left { return .bottomLeftQuarter }
                if right { return .bottomRightQuarter }
            }
            if left, !right { return .leftHalf }
            if right, !left { return .rightHalf }
            return nil
        }

        // Very large windows already touch multiple edges; use the pointer instead.
        guard let pointer else { return nil }
        let edge = 4.0
        if pointer.y <= visible.minY + edge {
            if pointer.x <= visible.minX + 140 { return .topLeftQuarter }
            if pointer.x >= visible.maxX - 140 { return .topRightQuarter }
            return .fill
        }
        if pointer.x <= visible.minX + edge { return .leftHalf }
        if pointer.x >= visible.maxX - edge { return .rightHalf }
        return nil
    }
}
