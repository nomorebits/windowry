// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation

/// A rectangle expressed as fractions (0...1) of a display's current usable area.
public struct NormalizedRect: Codable, Equatable, Sendable {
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

    /// Captures `rect` relative to `usable`, clamped so a restored window is always fully on-screen.
    public init(clamping rect: Rect, in usable: Rect) {
        let uw = max(1, usable.width)
        let uh = max(1, usable.height)
        let source = rect.intersectionArea(with: usable) > 0 ? rect : usable
        let x0 = min(max(0, (source.x - usable.x) / uw), 1)
        let y0 = min(max(0, (source.y - usable.y) / uh), 1)
        let x1 = min(max(x0, (source.x + source.width - usable.x) / uw), 1)
        let y1 = min(max(y0, (source.y + source.height - usable.y) / uh), 1)
        let minW = min(1, max(0.05, 120 / uw))
        let minH = min(1, max(0.05, 80 / uh))
        var w = max(minW, x1 - x0)
        var h = max(minH, y1 - y0)
        var outX = x0
        var outY = y0
        if outX + w > 1 { outX = max(0, 1 - w) }
        if outY + h > 1 { outY = max(0, 1 - h) }
        if outX + w > 1 { w = max(0, 1 - outX) }
        if outY + h > 1 { h = max(0, 1 - outY) }
        self.init(x: outX.rounded(toPlaces: 6), y: outY.rounded(toPlaces: 6),
                  width: w.rounded(toPlaces: 6), height: h.rounded(toPlaces: 6))
    }

    /// Maps the fractions into a target display's usable area and clamps to its bounds.
    public func rect(in usable: Rect) -> Rect {
        let clamped = NormalizedRect(x: min(max(0, x), 1), y: min(max(0, y), 1),
                                     width: min(max(0.01, width), 1), height: min(max(0.01, height), 1))
        var target = Rect(x: usable.x + clamped.x * usable.width,
                          y: usable.y + clamped.y * usable.height,
                          width: clamped.width * usable.width,
                          height: clamped.height * usable.height)
        if target.x < usable.x { target.x = usable.x }
        if target.y < usable.y { target.y = usable.y }
        if target.x + target.width > usable.x + usable.width {
            target.width = max(1, usable.x + usable.width - target.x)
        }
        if target.y + target.height > usable.y + usable.height {
            target.height = max(1, usable.y + usable.height - target.y)
        }
        return target
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10, Double(places))
        return (self * factor).rounded() / factor
    }
}

public struct DisplayReference: Codable, Equatable, Sendable {
    public var id: UInt32
    public var name: String
    public var isPrimary: Bool

    public init(id: UInt32, name: String, isPrimary: Bool) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
    }

    public init(display: DisplayInfo) {
        self.init(id: display.id, name: display.name, isPrimary: display.isPrimary)
    }
}

public struct WindowMatcher: Codable, Equatable, Sendable {
    public var bundleIdentifier: String
    public var appName: String
    public var title: String
    public var windowIndex: Int

    public init(bundleIdentifier: String, appName: String, title: String, windowIndex: Int) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.title = title
        self.windowIndex = windowIndex
    }
}

public struct Placement: Codable, Equatable, Sendable {
    public var id: UUID
    public var matcher: WindowMatcher
    public var display: DisplayReference
    public var normalizedFrame: NormalizedRect

    public init(id: UUID = UUID(), matcher: WindowMatcher, display: DisplayReference, normalizedFrame: NormalizedRect) {
        self.id = id
        self.matcher = matcher
        self.display = display
        self.normalizedFrame = normalizedFrame
    }
}

/// A saved, local arrangement of window placements. Versioned so future formats can be rejected safely.
public struct LayoutRecipe: Codable, Equatable, Sendable, Identifiable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date
    /// When true, applying the recipe may launch apps for missing window slots (opt-in per recipe).
    public var launchMissingApps: Bool
    public var placements: [Placement]

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), updatedAt: Date = Date(), launchMissingApps: Bool = false,
                placements: [Placement])
    {
        schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.launchMissingApps = launchMissingApps
        self.placements = placements
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, createdAt, updatedAt, launchMissingApps, placements
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        launchMissingApps = try container.decodeIfPresent(Bool.self, forKey: .launchMissingApps) ?? false
        placements = try container.decodeIfPresent([Placement].self, forKey: .placements) ?? []
    }
}

public enum LayoutRecipeName {
    public static let maximumLength = 48

    /// Trimmed display name, or nil when empty, too long or containing control characters/slashes.
    public static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximumLength, !trimmed.contains("/"), !trimmed.contains(":"), !trimmed.contains("\n"),
              !trimmed.contains("\r"), !trimmed.contains("\0"),
              trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else { return nil }
        return trimmed
    }

    public static func slug(for name: String) -> String {
        var result = ""
        var lastWasDash = false
        for scalar in name.lowercased().unicodeScalars {
            if (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57) {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash, !result.isEmpty {
                result.append("-")
                lastWasDash = true
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        return result.isEmpty ? "layout" : String(result.prefix(40))
    }

    public static func matches(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}

// MARK: - Planning

public struct RecipeCandidate: Equatable, Sendable {
    public let id: UUID
    public let bundleIdentifier: String
    public let appName: String
    public let title: String
    public let isMinimized: Bool

    public init(id: UUID, bundleIdentifier: String, appName: String, title: String, isMinimized: Bool = false) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.title = title
        self.isMinimized = isMinimized
    }
}

public enum MatchReason: String, Codable, Equatable, Sendable {
    case exactTitle
    case appIndex
    case appRecent
}

public struct PlannedMove: Equatable, Sendable {
    public let placementID: UUID
    public let windowID: UUID
    public let bundleIdentifier: String
    public let appName: String
    public let windowTitle: String
    public let target: Rect
    public let displayID: UInt32
    public let matchReason: MatchReason
}

public enum MissingReason: String, Codable, Equatable, Sendable {
    case missingWindow
    case missingDisplay
}

public struct MissingPlacement: Equatable, Sendable {
    public let placementID: UUID
    public let bundleIdentifier: String
    public let appName: String
    public let title: String
    public let displayName: String
    public let reason: MissingReason
}

public struct LayoutPlan: Equatable, Sendable {
    public let recipeID: UUID
    public let recipeName: String
    public let moves: [PlannedMove]
    public let missing: [MissingPlacement]
    public let warnings: [String]

    public var isEmpty: Bool { moves.isEmpty }
}

/// Pure, deterministic matcher: exact titles first, then same-app fallback. No AX/AppKit access.
public enum LayoutRecipePlanner {
    public static func plan(recipe: LayoutRecipe, candidates: [RecipeCandidate], displays: [DisplayInfo],
                            configuration: SnapConfiguration, displayConfigurations: [UInt32: SnapConfiguration] = [:],
                            fit: (UUID, DisplayInfo, Rect) -> Rect = { _, _, frame in frame }) -> LayoutPlan
    {
        let available = candidates.filter { !$0.isMinimized }
        var resolvedDisplays: [UUID: DisplayInfo] = [:]
        var missing: [MissingPlacement] = []
        var warnings: [String] = []
        let singleDisplayRecipe = Set(recipe.placements.map(\.display.id)).count <= 1

        for placement in recipe.placements {
            if let display = resolveDisplay(placement.display, displays: displays, allowPrimaryFallback: singleDisplayRecipe) {
                resolvedDisplays[placement.id] = display
            } else {
                missing.append(MissingPlacement(placementID: placement.id, bundleIdentifier: placement.matcher.bundleIdentifier,
                                                appName: placement.matcher.appName, title: placement.matcher.title,
                                                displayName: placement.display.name, reason: .missingDisplay))
                let skipped = placement.matcher.title.isEmpty ? placement.matcher.appName : placement.matcher.title
                let warning = "Display “\(placement.display.name)” is not connected; skipped “\(skipped)”."
                if !warnings.contains(warning) { warnings.append(warning) }
            }
        }

        var claimed = Set<UUID>()
        var matched: [UUID: (RecipeCandidate, MatchReason)] = [:]

        // Pass 1 — exact title matches for every placement with an available display.
        for placement in recipe.placements where resolvedDisplays[placement.id] != nil {
            let wanted = normalizedTitle(placement.matcher.title)
            guard !wanted.isEmpty else { continue }
            if let candidate = available.first(where: {
                !claimed.contains($0.id) && $0.bundleIdentifier == placement.matcher.bundleIdentifier && normalizedTitle($0.title) == wanted
            }) {
                claimed.insert(candidate.id)
                matched[placement.id] = (candidate, .exactTitle)
            }
        }

        // Indices refer to the original MRU list. Reserve valid slots before filling gaps.
        let byApp = Dictionary(grouping: available, by: \.bundleIdentifier)
        for placement in recipe.placements where resolvedDisplays[placement.id] != nil && matched[placement.id] == nil {
            let index = placement.matcher.windowIndex
            guard let app = byApp[placement.matcher.bundleIdentifier], app.indices.contains(index),
                  !claimed.contains(app[index].id) else { continue }
            let hasChoice = app.contains { $0.id != app[index].id && !claimed.contains($0.id) }
            claimed.insert(app[index].id)
            matched[placement.id] = (app[index], hasChoice ? .appIndex : .appRecent)
        }

        // Only unmatched placements may take the most recent remaining window.
        for placement in recipe.placements where resolvedDisplays[placement.id] != nil && matched[placement.id] == nil {
            if let candidate = byApp[placement.matcher.bundleIdentifier]?.first(where: { !claimed.contains($0.id) }) {
                claimed.insert(candidate.id)
                matched[placement.id] = (candidate, .appRecent)
            } else {
                missing.append(MissingPlacement(placementID: placement.id, bundleIdentifier: placement.matcher.bundleIdentifier,
                                                appName: placement.matcher.appName, title: placement.matcher.title,
                                                displayName: placement.display.name, reason: .missingWindow))
            }
        }

        var moves: [PlannedMove] = []
        for placement in recipe.placements {
            guard let display = resolvedDisplays[placement.id], let hit = matched[placement.id] else { continue }
            let usable = SnapEngine.availableRect(for: display, configuration: displayConfigurations[display.id] ?? configuration)
            let target = fit(hit.0.id, display, placement.normalizedFrame.rect(in: usable))
            moves.append(PlannedMove(placementID: placement.id, windowID: hit.0.id, bundleIdentifier: hit.0.bundleIdentifier,
                                     appName: hit.0.appName, windowTitle: hit.0.title, target: target,
                                     displayID: display.id, matchReason: hit.1))
        }
        if recipe.placements.isEmpty {
            warnings.append("Recipe has no placements.")
        }
        return LayoutPlan(recipeID: recipe.id, recipeName: recipe.name, moves: moves, missing: missing, warnings: warnings)
    }

    private static func normalizedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func resolveDisplay(_ reference: DisplayReference, displays: [DisplayInfo], allowPrimaryFallback: Bool) -> DisplayInfo? {
        if let byID = displays.first(where: { $0.id == reference.id }) { return byID }
        if let byName = displays.first(where: { $0.name == reference.name }) { return byName }
        if reference.isPrimary || allowPrimaryFallback {
            return displays.first(where: \.isPrimary) ?? displays.first
        }
        return nil
    }
}
