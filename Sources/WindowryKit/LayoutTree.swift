// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation

/// Split direction of a BSP node. `.columns` puts `first` left of `second`;
/// `.rows` puts `first` above `second`.
public enum Orientation: String, CaseIterable, Codable, Sendable {
    case columns
    case rows

    public var perpendicular: Orientation { self == .columns ? .rows : .columns }
}

/// A tab group occupying one layout slot. Only the active member is shown by the layout;
/// the remaining members stay in the model for tab overlays and switching.
public struct TabGroup: Equatable, Codable, Sendable {
    public var members: [UUID]
    public var active: UUID?

    public init(members: [UUID], active: UUID? = nil) {
        self.members = members
        self.active = active ?? members.first
        normalize()
    }

    public mutating func normalize() {
        if members.isEmpty {
            active = nil
        } else if active == nil || !members.contains(active!) {
            active = members.first
        }
    }
}

/// A BSP layout tree. Leaves are windows; splits divide space; tabs share one region.
public indirect enum LayoutNode: Equatable, Codable, Sendable {
    case leaf(UUID)
    case tabs(TabGroup)
    case split(orientation: Orientation, ratio: Double, first: LayoutNode, second: LayoutNode)
}

/// Pure-Swift binary-space-partitioning engine for Auto Flow.
///
/// All operations are value-semantic and deterministic, which keeps the engine fully
/// unit-testable without touching Accessibility or AppKit.
public struct LayoutTree: Equatable, Codable, Sendable {
    public var root: LayoutNode?

    public init(root: LayoutNode? = nil) {
        self.root = root
    }

    /// Builds a balanced BSP tree from a list of windows. The root splits `.columns`,
    /// each level alternates orientation, and the list is halved at every node.
    public init?(balancedWindows windows: [UUID], orientation: Orientation = .columns) {
        guard let node = Self.balancedNode(Array(windows), orientation: orientation, depth: 0) else { return nil }
        root = node
    }

    public var isEmpty: Bool { root == nil }

    /// All windows in visual document order (first before second, tabs in member order).
    public var windows: [UUID] {
        guard let root else { return [] }
        return Self.windows(in: root)
    }

    public func contains(_ window: UUID) -> Bool {
        guard let root else { return false }
        return Self.contains(root, window)
    }

    // MARK: - Construction

    private static func balancedNode(_ windows: [UUID], orientation: Orientation, depth: Int) -> LayoutNode? {
        guard !windows.isEmpty else { return nil }
        if windows.count == 1 { return .leaf(windows[0]) }
        let half = (windows.count + 1) / 2
        let firstWindows = Array(windows[..<half])
        let secondWindows = Array(windows[half...])
        guard let first = balancedNode(firstWindows, orientation: orientation, depth: depth + 1),
              let second = balancedNode(secondWindows, orientation: orientation, depth: depth + 1)
        else {
            return nil
        }
        let orient: Orientation = depth % 2 == 0 ? orientation : orientation.perpendicular
        return .split(orientation: orient, ratio: 0.5, first: first, second: second)
    }

    private static func windows(in node: LayoutNode) -> [UUID] {
        switch node {
        case let .leaf(window):
            return [window]
        case let .tabs(group):
            return group.members
        case let .split(_, _, first, second):
            return windows(in: first) + windows(in: second)
        }
    }

    private static func contains(_ node: LayoutNode, _ window: UUID) -> Bool {
        switch node {
        case let .leaf(existing):
            return existing == window
        case let .tabs(group):
            return group.members.contains(window)
        case let .split(_, _, first, second):
            return contains(first, window) || contains(second, window)
        }
    }

    // MARK: - Insert / remove

    /// Inserts a new window by splitting the focused window's region in half.
    /// Without a rect, orientation defaults to `.columns` at the root and alternates with depth.
    /// With a rect and size constraints, the preferred orientation is used only if both halves
    /// fit; otherwise the perpendicular orientation is tried.
    public mutating func insert(_ window: UUID, targeting focused: UUID? = nil, orientation: Orientation? = nil,
                                in rect: Rect? = nil, innerGap: Double = 0,
                                minimumWidth: Double = 0, minimumHeight: Double = 0)
    {
        guard !contains(window) else { return }
        guard let root else {
            root = .leaf(window)
            return
        }
        let preferredTarget = focused.flatMap { contains($0) ? $0 : nil } ?? windows.last
        if let initialTarget = preferredTarget {
            var target = initialTarget
            var resolved = orientation
            if let rect {
                let gap = max(0, innerGap)
                let minW = max(0, minimumWidth)
                let minH = max(0, minimumHeight)
                let layoutFrames = frames(in: rect, innerGap: gap, minimumWidth: minW, minimumHeight: minH)
                if let targetFrame = layoutFrames[target] {
                    if let explicit = resolved {
                        // Explicit orientation wins; callers use it for deliberate actions.
                        _ = explicit
                    } else {
                        let depth = Self.depth(of: target, in: root) ?? 0
                        let natural: Orientation = depth % 2 == 0 ? .columns : .rows
                        let candidate = Self.fittingOrientation(natural, in: targetFrame, gap: gap,
                                                                minimumWidth: minW, minimumHeight: minH)
                        if Self.orientationFits(candidate, in: targetFrame, gap: gap,
                                                minimumWidth: minW, minimumHeight: minH)
                        {
                            resolved = candidate
                        } else if let choice = Self.bestSplittableLeaf(in: layoutFrames, root: root, near: targetFrame,
                                                                       gap: gap, minimumWidth: minW, minimumHeight: minH)
                        {
                            // The focused region is too small for any split; give the new window a larger region.
                            target = choice.id
                            resolved = choice.orientation
                        } else {
                            // Every region is already at the minimum; keep the focused target as a last resort.
                            resolved = candidate
                        }
                    }
                }
            }
            let result = Self.inserting(window, targeting: target, preferred: resolved, depth: 0, into: root)
            if result.inserted {
                self.root = result.node
                return
            }
        }
        // Fallback: wrap the whole tree in a new split.
        self.root = .split(orientation: orientation ?? .columns, ratio: 0.5, first: root, second: .leaf(window))
    }

    private struct SplittableLeaf {
        let id: UUID
        let orientation: Orientation
        let area: Double
        let distance: Double
    }

    private static func bestSplittableLeaf(in frames: [UUID: Rect], root: LayoutNode, near targetFrame: Rect,
                                           gap: Double, minimumWidth: Double, minimumHeight: Double) -> SplittableLeaf?
    {
        var best: SplittableLeaf?
        for id in frames.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let frame = frames[id] else { continue }
            let depth = depth(of: id, in: root) ?? 0
            let natural: Orientation = depth % 2 == 0 ? .columns : .rows
            let orientation = fittingOrientation(natural, in: frame, gap: gap,
                                                 minimumWidth: minimumWidth, minimumHeight: minimumHeight)
            guard orientationFits(orientation, in: frame, gap: gap,
                                  minimumWidth: minimumWidth, minimumHeight: minimumHeight) else { continue }
            let dx = frame.midX - targetFrame.midX
            let dy = frame.midY - targetFrame.midY
            let choice = SplittableLeaf(id: id, orientation: orientation, area: frame.area, distance: dx * dx + dy * dy)
            guard let current = best else { best = choice; continue }
            if choice.area > current.area + 0.5
                || (abs(choice.area - current.area) <= 0.5 && choice.distance < current.distance - 0.5)
                || (abs(choice.area - current.area) <= 0.5 && abs(choice.distance - current.distance) <= 0.5
                    && choice.id.uuidString < current.id.uuidString)
            {
                best = choice
            }
        }
        return best
    }

    private static func orientationFits(_ orientation: Orientation, in region: Rect, gap: Double,
                                        minimumWidth: Double, minimumHeight: Double) -> Bool
    {
        switch orientation {
        case .columns: return region.width >= 2 * minimumWidth + gap - 0.01
        case .rows: return region.height >= 2 * minimumHeight + gap - 0.01
        }
    }

    private static func depth(of target: UUID, in node: LayoutNode, current: Int = 0) -> Int? {
        switch node {
        case let .leaf(existing):
            return existing == target ? current : nil
        case let .tabs(group):
            return group.members.contains(target) ? current : nil
        case let .split(_, _, first, second):
            return depth(of: target, in: first, current: current + 1) ?? depth(of: target, in: second, current: current + 1)
        }
    }

    private static func fittingOrientation(_ preferred: Orientation, in region: Rect, gap: Double,
                                           minimumWidth: Double, minimumHeight: Double) -> Orientation
    {
        if orientationFits(preferred, in: region, gap: gap, minimumWidth: minimumWidth, minimumHeight: minimumHeight) {
            return preferred
        }
        if orientationFits(preferred.perpendicular, in: region, gap: gap,
                           minimumWidth: minimumWidth, minimumHeight: minimumHeight)
        {
            return preferred.perpendicular
        }
        return preferred
    }

    private static func inserting(_ window: UUID, targeting target: UUID, preferred: Orientation?,
                                  depth: Int, into node: LayoutNode) -> (node: LayoutNode, inserted: Bool)
    {
        switch node {
        case let .leaf(existing):
            guard existing == target else { return (node, false) }
            let orient = preferred ?? (depth % 2 == 0 ? Orientation.columns : Orientation.rows)
            return (.split(orientation: orient, ratio: 0.5, first: .leaf(existing), second: .leaf(window)), true)
        case let .tabs(group):
            guard group.members.contains(target) else { return (node, false) }
            let orient = preferred ?? (depth % 2 == 0 ? Orientation.columns : Orientation.rows)
            return (.split(orientation: orient, ratio: 0.5, first: .tabs(group), second: .leaf(window)), true)
        case let .split(orient, ratio, first, second):
            let left = inserting(window, targeting: target, preferred: preferred, depth: depth + 1, into: first)
            if left.inserted {
                return (.split(orientation: orient, ratio: ratio, first: left.node, second: second), true)
            }
            let right = inserting(window, targeting: target, preferred: preferred, depth: depth + 1, into: second)
            if right.inserted {
                return (.split(orientation: orient, ratio: ratio, first: first, second: right.node), true)
            }
            return (node, false)
        }
    }

    /// Removes a window from its leaf or tab group, collapsing empty parents.
    @discardableResult
    public mutating func remove(_ window: UUID) -> Bool {
        guard let root else { return false }
        let newRoot = Self.removing(window, from: root)
        let changed = newRoot != root
        self.root = newRoot
        return changed
    }

    public mutating func removeAll(notIn keeping: Set<UUID>) {
        for window in windows where !keeping.contains(window) {
            remove(window)
        }
    }

    private static func removing(_ window: UUID, from node: LayoutNode) -> LayoutNode? {
        switch node {
        case let .leaf(existing):
            return existing == window ? nil : node
        case var .tabs(group):
            guard let index = group.members.firstIndex(of: window) else { return node }
            group.members.remove(at: index)
            if group.active == window { group.active = nil }
            group.normalize()
            if group.members.isEmpty { return nil }
            if group.members.count == 1, let only = group.members.first { return .leaf(only) }
            return .tabs(group)
        case let .split(orient, ratio, first, second):
            guard contains(node, window) else { return node }
            let newFirst = removing(window, from: first)
            let newSecond = removing(window, from: second)
            switch (newFirst, newSecond) {
            case let (a?, b?):
                return .split(orientation: orient, ratio: ratio, first: a, second: b)
            case (let a?, nil):
                return a
            case (nil, let b?):
                return b
            case (nil, nil):
                return nil
            }
        }
    }

    // MARK: - Geometry

    /// Computes the frame of every visible leaf / active tab member inside `rect`.
    /// When minimum sizes are given, split ratios are clamped so neither side drops below
    /// them whenever the parent region is large enough to satisfy both.
    public func frames(in rect: Rect, innerGap: Double,
                       minimumWidth: Double = 0, minimumHeight: Double = 0) -> [UUID: Rect]
    {
        var result: [UUID: Rect] = [:]
        if let root {
            Self.fillFrames(root, in: rect, gap: max(0, innerGap),
                            minW: max(0, minimumWidth), minH: max(0, minimumHeight), into: &result)
        }
        return result
    }

    public func frame(of window: UUID, in rect: Rect, innerGap: Double,
                      minimumWidth: Double = 0, minimumHeight: Double = 0) -> Rect?
    {
        frames(in: rect, innerGap: innerGap, minimumWidth: minimumWidth, minimumHeight: minimumHeight)[window]
    }

    private static func fillFrames(_ node: LayoutNode, in rect: Rect, gap: Double,
                                   minW: Double, minH: Double, into result: inout [UUID: Rect])
    {
        switch node {
        case let .leaf(window):
            result[window] = rect
        case let .tabs(group):
            if let active = group.active {
                result[active] = rect
            }
        case let .split(orient, ratio, first, second):
            let base = min(max(ratio, 0.05), 0.95)
            switch orient {
            case .columns:
                let usable = max(0, rect.width - gap)
                let minFraction = usable > 0 ? min(0.5, minW / usable) : 0.5
                let clamped = min(max(base, minFraction), 1 - minFraction)
                let firstWidth = usable * clamped
                let secondWidth = usable - firstWidth
                let a = Rect(x: rect.x, y: rect.y, width: firstWidth, height: rect.height)
                let b = Rect(x: rect.x + firstWidth + gap, y: rect.y, width: secondWidth, height: rect.height)
                fillFrames(first, in: a, gap: gap, minW: minW, minH: minH, into: &result)
                fillFrames(second, in: b, gap: gap, minW: minW, minH: minH, into: &result)
            case .rows:
                let usable = max(0, rect.height - gap)
                let minFraction = usable > 0 ? min(0.5, minH / usable) : 0.5
                let clamped = min(max(base, minFraction), 1 - minFraction)
                let firstHeight = usable * clamped
                let secondHeight = usable - firstHeight
                let a = Rect(x: rect.x, y: rect.y, width: rect.width, height: firstHeight)
                let b = Rect(x: rect.x, y: rect.y + firstHeight + gap, width: rect.width, height: secondHeight)
                fillFrames(first, in: a, gap: gap, minW: minW, minH: minH, into: &result)
                fillFrames(second, in: b, gap: gap, minW: minW, minH: minH, into: &result)
            }
        }
    }

    /// True when changing the nearest split's orientation keeps every window at or above
    /// the given minimum size. Used to refuse splits that would crush windows.
    public func canSetOrientation(around window: UUID, to newOrientation: Orientation,
                                  in rect: Rect, innerGap: Double,
                                  minimumWidth: Double = 0, minimumHeight: Double = 0) -> Bool
    {
        guard let current = orientation(around: window), current != newOrientation else { return false }
        var copy = self
        guard copy.setOrientation(around: window, to: newOrientation) else { return false }
        let tested = copy.frames(in: rect, innerGap: innerGap, minimumWidth: minimumWidth, minimumHeight: minimumHeight)
        return tested.values.allSatisfy { $0.width >= minimumWidth - 0.6 && $0.height >= minimumHeight - 0.6 }
    }

    // MARK: - Focus, move, swap

    /// Finds the nearest visible window in a direction, using the current frames.
    public func focusNeighbor(of window: UUID, direction: Direction,
                              in rect: Rect, innerGap: Double,
                              minimumWidth: Double = 0, minimumHeight: Double = 0) -> UUID?
    {
        let all = frames(in: rect, innerGap: innerGap, minimumWidth: minimumWidth, minimumHeight: minimumHeight)
        guard let current = all[window] else { return nil }
        var best: (id: UUID, overlap: Double, distance: Double)?

        for (id, candidate) in all where id != window {
            let overlap: Double
            let distance: Double
            switch direction {
            case .left:
                guard candidate.midX < current.midX - 1 else { continue }
                overlap = min(candidate.maxY, current.maxY) - max(candidate.minY, current.minY)
                distance = abs(current.minX - candidate.maxX)
            case .right:
                guard candidate.midX > current.midX + 1 else { continue }
                overlap = min(candidate.maxY, current.maxY) - max(candidate.minY, current.minY)
                distance = abs(candidate.minX - current.maxX)
            case .up:
                guard candidate.midY < current.midY - 1 else { continue }
                overlap = min(candidate.maxX, current.maxX) - max(candidate.minX, current.minX)
                distance = abs(current.minY - candidate.maxY)
            case .down:
                guard candidate.midY > current.midY + 1 else { continue }
                overlap = min(candidate.maxX, current.maxX) - max(candidate.minX, current.minX)
                distance = abs(candidate.minY - current.maxY)
            }
            guard overlap > 1 else { continue }
            if let existing = best {
                if overlap > existing.overlap + 0.5 || (abs(overlap - existing.overlap) <= 0.5 && distance < existing.distance) {
                    best = (id, overlap, distance)
                }
            } else {
                best = (id, overlap, distance)
            }
        }
        return best?.id
    }

    /// Swaps the positions of two windows wherever they appear in the tree.
    @discardableResult
    public mutating func swap(_ first: UUID, _ second: UUID) -> Bool {
        guard first != second, let root else { return false }
        self.root = Self.swapping(first, second, in: root)
        return true
    }

    /// Moves a window one slot in a direction by swapping it with its neighbour.
    @discardableResult
    public mutating func move(_ window: UUID, direction: Direction,
                              in rect: Rect, innerGap: Double,
                              minimumWidth: Double = 0, minimumHeight: Double = 0) -> Bool
    {
        guard let neighbor = focusNeighbor(of: window, direction: direction, in: rect, innerGap: innerGap,
                                           minimumWidth: minimumWidth, minimumHeight: minimumHeight)
        else {
            return false
        }
        return swap(window, neighbor)
    }

    private static func swapping(_ a: UUID, _ b: UUID, in node: LayoutNode) -> LayoutNode {
        switch node {
        case let .leaf(existing):
            if existing == a { return .leaf(b) }
            if existing == b { return .leaf(a) }
            return node
        case var .tabs(group):
            group.members = group.members.map { member in
                if member == a { return b }
                if member == b { return a }
                return member
            }
            if group.active == a { group.active = b } else if group.active == b { group.active = a }
            return .tabs(group)
        case let .split(orient, ratio, first, second):
            return .split(orientation: orient, ratio: ratio,
                          first: swapping(a, b, in: first), second: swapping(a, b, in: second))
        }
    }

    // MARK: - Whole-layout operations

    /// Rotates the BSP layout 90° while keeping every window attached to its region.
    public mutating func rotate(clockwise: Bool) {
        guard let root else { return }
        self.root = clockwise ? Self.rotatedClockwise(root) : Self.rotatedCounterClockwise(root)
    }

    private static func rotatedClockwise(_ node: LayoutNode) -> LayoutNode {
        switch node {
        case .leaf, .tabs:
            return node
        case let .split(orient, ratio, first, second):
            switch orient {
            case .columns:
                return .split(orientation: .rows, ratio: ratio,
                              first: rotatedClockwise(first), second: rotatedClockwise(second))
            case .rows:
                return .split(orientation: .columns, ratio: ratio,
                              first: rotatedClockwise(second), second: rotatedClockwise(first))
            }
        }
    }

    private static func rotatedCounterClockwise(_ node: LayoutNode) -> LayoutNode {
        switch node {
        case .leaf, .tabs:
            return node
        case let .split(orient, ratio, first, second):
            switch orient {
            case .columns:
                return .split(orientation: .rows, ratio: ratio,
                              first: rotatedCounterClockwise(second), second: rotatedCounterClockwise(first))
            case .rows:
                return .split(orientation: .columns, ratio: ratio,
                              first: rotatedCounterClockwise(first), second: rotatedCounterClockwise(second))
            }
        }
    }

    /// Flips the nearest enclosing split around `window` (swaps its two sides).
    @discardableResult
    public mutating func flip(around window: UUID) -> Bool {
        guard let root, Self.contains(root, window) else { return false }
        let result = Self.flipping(root, around: window)
        guard result.didFlip else { return false }
        self.root = result.node
        return true
    }

    private static func flipping(_ node: LayoutNode, around target: UUID) -> (node: LayoutNode, didFlip: Bool) {
        guard contains(node, target) else { return (node, false) }
        switch node {
        case .leaf, .tabs:
            return (node, false)
        case let .split(orient, ratio, first, second):
            if contains(first, target) {
                let inner = flipping(first, around: target)
                if inner.didFlip {
                    return (.split(orientation: orient, ratio: ratio, first: inner.node, second: second), true)
                }
            }
            if contains(second, target) {
                let inner = flipping(second, around: target)
                if inner.didFlip {
                    return (.split(orientation: orient, ratio: ratio, first: first, second: inner.node), true)
                }
            }
            // This split is the nearest enclosing split for the target.
            return (.split(orientation: orient, ratio: ratio, first: second, second: first), true)
        }
    }

    /// Returns the orientation of the nearest split enclosing `window`.
    public func orientation(around window: UUID) -> Orientation? {
        guard let root, let path = Self.orientationPath(root, target: window) else { return nil }
        return path.first
    }

    private static func orientationPath(_ node: LayoutNode, target: UUID) -> [Orientation]? {
        switch node {
        case let .leaf(existing):
            return existing == target ? [] : nil
        case let .tabs(group):
            return group.members.contains(target) ? [] : nil
        case let .split(orient, _, first, second):
            if let inner = orientationPath(first, target: target) { return inner + [orient] }
            if let inner = orientationPath(second, target: target) { return inner + [orient] }
            return nil
        }
    }

    /// Changes the split orientation of the nearest enclosing split around `window`.
    @discardableResult
    public mutating func setOrientation(around window: UUID, to newOrientation: Orientation) -> Bool {
        guard let root, Self.contains(root, window) else { return false }
        let result = Self.settingOrientation(root, target: window, to: newOrientation)
        guard result.didChange else { return false }
        self.root = result.node
        return true
    }

    private static func settingOrientation(_ node: LayoutNode, target: UUID,
                                           to newOrientation: Orientation) -> (node: LayoutNode, didChange: Bool)
    {
        guard contains(node, target) else { return (node, false) }
        switch node {
        case .leaf, .tabs:
            return (node, false)
        case let .split(orient, ratio, first, second):
            if contains(first, target) {
                let inner = settingOrientation(first, target: target, to: newOrientation)
                if inner.didChange {
                    return (.split(orientation: orient, ratio: ratio, first: inner.node, second: second), true)
                }
            }
            if contains(second, target) {
                let inner = settingOrientation(second, target: target, to: newOrientation)
                if inner.didChange {
                    return (.split(orientation: orient, ratio: ratio, first: first, second: inner.node), true)
                }
            }
            guard orient != newOrientation else { return (node, false) }
            return (.split(orientation: newOrientation, ratio: ratio, first: first, second: second), true)
        }
    }

    /// Sets every split ratio to 50 / 50.
    public mutating func balance() {
        guard let root else { return }
        self.root = Self.balancedRatios(root)
    }

    private static func balancedRatios(_ node: LayoutNode) -> LayoutNode {
        switch node {
        case .leaf, .tabs:
            return node
        case let .split(orient, _, first, second):
            return .split(orientation: orient, ratio: 0.5,
                          first: balancedRatios(first), second: balancedRatios(second))
        }
    }
}

// MARK: - Tab Grouping operations

/// A visible layout slot: either a single window leaf or a tab group sharing one region.
public enum LayoutSlotContent: Equatable, Sendable {
    case leaf(UUID)
    case tabs(TabGroup)
}

public struct LayoutSlot: Equatable, Sendable {
    public let frame: Rect
    public let content: LayoutSlotContent
}

public extension LayoutTree {
    /// Returns every visible leaf and tab group with its frame. Unlike `frames(in:)`, inactive
    /// tab members are included through their group description so callers can position all of them.
    func slots(in rect: Rect, innerGap: Double, minimumWidth: Double = 0, minimumHeight: Double = 0) -> [LayoutSlot] {
        var result: [LayoutSlot] = []
        if let root {
            Self.collectingSlots(root, in: rect, gap: max(0, innerGap),
                                 minW: max(0, minimumWidth), minH: max(0, minimumHeight), into: &result)
        }
        return result
    }

    private static func collectingSlots(_ node: LayoutNode, in rect: Rect, gap: Double,
                                        minW: Double, minH: Double, into result: inout [LayoutSlot])
    {
        switch node {
        case let .leaf(window):
            result.append(LayoutSlot(frame: rect, content: .leaf(window)))
        case let .tabs(group):
            result.append(LayoutSlot(frame: rect, content: .tabs(group)))
        case let .split(orient, ratio, first, second):
            let base = min(max(ratio, 0.05), 0.95)
            switch orient {
            case .columns:
                let usable = max(0, rect.width - gap)
                let minFraction = usable > 0 ? min(0.5, minW / usable) : 0.5
                let clamped = min(max(base, minFraction), 1 - minFraction)
                let firstWidth = usable * clamped
                let secondWidth = usable - firstWidth
                let a = Rect(x: rect.x, y: rect.y, width: firstWidth, height: rect.height)
                let b = Rect(x: rect.x + firstWidth + gap, y: rect.y, width: secondWidth, height: rect.height)
                collectingSlots(first, in: a, gap: gap, minW: minW, minH: minH, into: &result)
                collectingSlots(second, in: b, gap: gap, minW: minW, minH: minH, into: &result)
            case .rows:
                let usable = max(0, rect.height - gap)
                let minFraction = usable > 0 ? min(0.5, minH / usable) : 0.5
                let clamped = min(max(base, minFraction), 1 - minFraction)
                let firstHeight = usable * clamped
                let secondHeight = usable - firstHeight
                let a = Rect(x: rect.x, y: rect.y, width: rect.width, height: firstHeight)
                let b = Rect(x: rect.x, y: rect.y + firstHeight + gap, width: rect.width, height: secondHeight)
                collectingSlots(first, in: a, gap: gap, minW: minW, minH: minH, into: &result)
                collectingSlots(second, in: b, gap: gap, minW: minW, minH: minH, into: &result)
            }
        }
    }

    /// Merges two or more existing windows (leaves or whole tab groups) into one tab group.
    /// The group takes the slot of `active` (or the first member in layout order when nil).
    /// Members keep their layout order; the first member becomes active when none is specified.
    @discardableResult
    mutating func group(_ windowIDs: [UUID], active: UUID? = nil) -> Bool {
        guard let root else { return false }
        var requested = Set(windowIDs.filter { contains($0) })
        // Merging with any tab group pulls in its whole membership so no tab is ever dropped.
        for window in Array(requested) {
            if let existing = tabGroup(containing: window) {
                requested.formUnion(existing.members)
            }
        }
        let members = windows.filter { requested.contains($0) }
        guard members.count >= 2 else { return false }
        let chosenActive = active.flatMap { members.contains($0) ? $0 : nil } ?? members[0]
        let anchor = chosenActive
        for member in members where member != anchor {
            _ = remove(member)
        }
        guard let currentRoot = self.root else { return false }
        let newGroup = TabGroup(members: members, active: chosenActive)
        self.root = Self.replacingSlot(in: currentRoot, containing: anchor, with: .tabs(newGroup))
        _ = root
        return true
    }

    /// Activates a tab member (its frame becomes the visible frame for the group).
    @discardableResult
    mutating func setActiveTab(_ window: UUID) -> Bool {
        guard let root else { return false }
        let result = Self.activatingTab(in: root, window: window)
        guard result.found else { return false }
        self.root = result.node
        return true
    }

    func tabGroup(containing window: UUID) -> TabGroup? {
        guard let root else { return nil }
        return Self.findingTabGroup(in: root, containing: window)
    }

    /// Reorders the tabs of the group containing `window`. `order` must be a permutation of its members.
    @discardableResult
    mutating func reorderTabs(containing window: UUID, order: [UUID]) -> Bool {
        guard let root, let existing = Self.findingTabGroup(in: root, containing: window),
              order.count == existing.members.count, Set(order) == Set(existing.members) else { return false }
        var updated = existing
        updated.members = order
        updated.normalize()
        self.root = Self.replacingTabGroup(in: root, containing: window, with: .tabs(updated))
        return true
    }

    /// Splits one tab out of its group into a new side-by-side pane. The remaining tabs stay grouped
    /// (or become a single leaf when only one remains). The group region is divided `.columns`.
    @discardableResult
    mutating func splitOutTab(_ window: UUID) -> Bool {
        guard let root, let group = Self.findingTabGroup(in: root, containing: window), group.members.count >= 2 else {
            return false
        }
        var remaining = group
        remaining.members.removeAll { $0 == window }
        if remaining.active == window { remaining.active = nil }
        remaining.normalize()
        let remainderNode: LayoutNode = if remaining.members.count == 1, let only = remaining.members.first {
            .leaf(only)
        } else {
            .tabs(remaining)
        }
        let replacement: LayoutNode = .split(orientation: .columns, ratio: 0.5, first: remainderNode, second: .leaf(window))
        self.root = Self.replacingTabGroup(in: root, containing: window, with: replacement)
        return true
    }

    // MARK: Helpers

    private static func replacingSlot(in node: LayoutNode, containing target: UUID, with replacement: LayoutNode) -> LayoutNode {
        switch node {
        case let .leaf(existing):
            return existing == target ? replacement : node
        case let .tabs(group):
            return group.members.contains(target) ? replacement : node
        case let .split(orient, ratio, first, second):
            return .split(orientation: orient, ratio: ratio,
                          first: replacingSlot(in: first, containing: target, with: replacement),
                          second: replacingSlot(in: second, containing: target, with: replacement))
        }
    }

    private static func replacingTabGroup(in node: LayoutNode, containing target: UUID, with replacement: LayoutNode) -> LayoutNode {
        switch node {
        case .leaf:
            return node
        case let .tabs(group):
            return group.members.contains(target) ? replacement : node
        case let .split(orient, ratio, first, second):
            return .split(orientation: orient, ratio: ratio,
                          first: replacingTabGroup(in: first, containing: target, with: replacement),
                          second: replacingTabGroup(in: second, containing: target, with: replacement))
        }
    }

    private static func findingTabGroup(in node: LayoutNode, containing window: UUID) -> TabGroup? {
        switch node {
        case .leaf:
            return nil
        case let .tabs(group):
            return group.members.contains(window) ? group : nil
        case let .split(_, _, first, second):
            return findingTabGroup(in: first, containing: window) ?? findingTabGroup(in: second, containing: window)
        }
    }

    private static func activatingTab(in node: LayoutNode, window: UUID) -> (node: LayoutNode, found: Bool) {
        switch node {
        case .leaf:
            return (node, false)
        case var .tabs(group):
            guard group.members.contains(window) else { return (node, false) }
            group.active = window
            return (.tabs(group), true)
        case let .split(orient, ratio, first, second):
            let left = activatingTab(in: first, window: window)
            if left.found { return (.split(orientation: orient, ratio: ratio, first: left.node, second: second), true) }
            let right = activatingTab(in: second, window: window)
            if right.found { return (.split(orientation: orient, ratio: ratio, first: first, second: right.node), true) }
            return (node, false)
        }
    }
}
