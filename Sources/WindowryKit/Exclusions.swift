// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation

/// A user-defined rule that tells Windowry to ignore matching windows for layout management.
public struct ExclusionRule: Codable, Equatable, Identifiable, Sendable {
    public static let maximumPatternLength = 256

    public var id: UUID
    public var enabled: Bool
    /// Exact app bundle identifier; nil means any app (requires a title pattern).
    public var bundleIdentifier: String?
    public var appName: String
    /// Regular expression applied to the window title; nil/empty means every title.
    public var titlePattern: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), enabled: Bool = true, bundleIdentifier: String? = nil, appName: String = "Any App",
                titlePattern: String? = nil, createdAt: Date = Date())
    {
        self.id = id
        self.enabled = enabled
        self.bundleIdentifier = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.appName = appName
        self.titlePattern = titlePattern?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.createdAt = createdAt
    }

    public var normalizedTitlePattern: String? {
        titlePattern?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    public var isAnyApp: Bool { bundleIdentifier == nil }
    public var matchesAllTitles: Bool { normalizedTitlePattern == nil }

    public var summary: String {
        let app = isAnyApp ? "Any app" : appName
        let title = normalizedTitlePattern.map { "title matches /\($0)/" } ?? "any title"
        return "\(app) — \(title)"
    }

    /// Converts legacy bundle-ID exclusions into enabled bundle-only rules.
    public static func migrated(from bundleIDs: [String], nameForBundle: (String) -> String? = { _ in nil }) -> [ExclusionRule] {
        bundleIDs.map { bundleID in
            ExclusionRule(enabled: true, bundleIdentifier: bundleID, appName: nameForBundle(bundleID) ?? bundleID, titlePattern: nil)
        }
    }
}

/// A window snapshot for exclusion matching/preview.
public struct ExclusionCandidate: Equatable, Sendable {
    public let bundleIdentifier: String
    public let title: String

    public init(bundleIdentifier: String, title: String) {
        self.bundleIdentifier = bundleIdentifier
        self.title = title
    }
}

/// Pure, precompiled rule matcher used by Windowry's management features and Settings preview.
public final class WindowExclusionEngine {
    public let rules: [ExclusionRule]
    private var regexes: [UUID: NSRegularExpression] = [:]

    public init(rules: [ExclusionRule]) {
        self.rules = rules
        let options: NSRegularExpression.Options = [.caseInsensitive]
        for rule in rules where rule.enabled {
            guard let pattern = rule.normalizedTitlePattern else { continue }
            if let regex = try? NSRegularExpression(pattern: pattern, options: options) {
                regexes[rule.id] = regex
            }
        }
    }

    public var activeRuleCount: Int { rules.filter(\.enabled).count }

    /// Returns a readable validation error for a rule, or nil when it is valid.
    public static func validate(_ rule: ExclusionRule) -> String? {
        let pattern = rule.normalizedTitlePattern
        if rule.bundleIdentifier == nil, pattern == nil {
            return "Choose an app or enter a window title pattern."
        }
        if rule.bundleIdentifier == nil, rule.appName == "Any App", pattern == nil {
            return "An “Any app” rule needs a window title pattern."
        }
        if let pattern {
            if pattern.count > ExclusionRule.maximumPatternLength {
                return "Title pattern is too long (maximum \(ExclusionRule.maximumPatternLength) characters)."
            }
            do {
                _ = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            } catch {
                return "Invalid regular expression: \(error.localizedDescription)"
            }
        }
        return nil
    }

    public static func validatePattern(_ pattern: String) -> String? {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count > ExclusionRule.maximumPatternLength {
            return "Title pattern is too long (maximum \(ExclusionRule.maximumPatternLength) characters)."
        }
        do {
            _ = try NSRegularExpression(pattern: trimmed, options: [.caseInsensitive])
            return nil
        } catch {
            return "Invalid regular expression: \(error.localizedDescription)"
        }
    }

    public func matchingRule(bundleIdentifier: String, title: String) -> ExclusionRule? {
        let titleRange = NSRange(title.startIndex..., in: title)
        for rule in rules where rule.enabled {
            if let required = rule.bundleIdentifier, required != bundleIdentifier { continue }
            if rule.normalizedTitlePattern != nil {
                guard let regex = regexes[rule.id], regex.firstMatch(in: title, options: [], range: titleRange) != nil else { continue }
            }
            return rule
        }
        return nil
    }

    public func isExcluded(bundleIdentifier: String, title: String) -> Bool {
        matchingRule(bundleIdentifier: bundleIdentifier, title: title) != nil
    }

    /// Number of distinct windows matched by at least one enabled rule.
    public func matchCount(among candidates: [ExclusionCandidate]) -> Int {
        candidates.filter { isExcluded(bundleIdentifier: $0.bundleIdentifier, title: $0.title) }.count
    }

    /// Count for one candidate rule, including disabled rules (used by the Settings live preview).
    public static func previewCount(for rule: ExclusionRule, among candidates: [ExclusionCandidate]) -> Int {
        var enabled = rule
        enabled.enabled = true
        let engine = WindowExclusionEngine(rules: [enabled])
        return engine.matchCount(among: candidates)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
