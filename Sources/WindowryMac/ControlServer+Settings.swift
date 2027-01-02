// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Darwin
import Foundation
import OSLog
import WindowryKit

@MainActor
extension ControlServer {
    func dockPreview(_ coordinator: WindowryCoordinator, args: [String], json: Bool) -> ControlResponse {
        let prefs = coordinator.preferences
        func snapshot() -> [String: Any] {
            [
                "enabled": prefs.dockPreviewEnabled,
                "size": prefs.dockPreviewSize.rawValue,
                "onlyMultiWindow": prefs.dockPreviewOnlyMultiWindow,
                "clickAction": prefs.dockClickAction.rawValue
            ]
        }
        func summary() -> String {
            let size = prefs.dockPreviewSize.title
            let multi = prefs.dockPreviewOnlyMultiWindow ? "on" : "off"
            return "Dock Preview: \(prefs.dockPreviewEnabled ? "on" : "off") · size \(size) · "
                + "only multi-window apps: \(multi) · Dock click: \(prefs.dockClickAction.title)"
        }
        func parseSwitch(_ raw: String) -> Bool? {
            switch raw.lowercased() {
            case "on", "enable", "enabled", "true", "1", "yes": return true
            case "off", "disable", "disabled", "false", "0", "no": return false
            default: return nil
            }
        }
        guard let first = args.first?.lowercased() else {
            return respondJSON(snapshot(), human: summary(), json: json)
        }
        if args.count == 1 {
            switch first {
            case "status":
                return respondJSON(snapshot(), human: summary(), json: json)
            case "on", "off", "enable", "enabled", "disable", "disabled", "true", "false", "1", "0", "yes", "no":
                guard let enabled = parseSwitch(first) else { break }
                prefs.dockPreviewEnabled = enabled
                return respondJSON(snapshot(), human: summary(), json: json)
            default:
                break
            }
        }
        let value = args.count > 1 ? args[1].lowercased() : ""
        switch first {
        case "size":
            let size: DockPreviewSize? = switch value {
            case "small", "compact", "s": .compact
            case "medium", "standard", "regular", "m": .standard
            case "large", "big", "l": .large
            default: nil
            }
            guard let size else {
                return ControlResponse(ok: false, error: "Unknown Dock preview size '\(value)'. Use small, medium or large.")
            }
            prefs.dockPreviewSize = size
        case "only-multi", "only-multi-window", "multi":
            guard let enabled = parseSwitch(value) else {
                return ControlResponse(ok: false, error: "dock-preview only-multi expects on or off.")
            }
            prefs.dockPreviewOnlyMultiWindow = enabled
        case "click", "click-action":
            let action: DockClickAction? = switch value {
            case "none", "off", "default": DockClickAction.none
            case "minimize-current", "minimizecurrent", "current": DockClickAction.minimizeCurrent
            case "minimize-single", "minimizesinglewindow", "single": DockClickAction.minimizeSingleWindow
            default: nil
            }
            guard let action else {
                return ControlResponse(ok: false, error: "Unknown Dock click action '\(value)'. Use none, minimize-current or minimize-single.")
            }
            prefs.dockClickAction = action
        default:
            return ControlResponse(
                ok: false,
                error: "dock-preview expects status, on, off, size small|medium|large, only-multi on|off, or click none|minimize-current|minimize-single."
            )
        }
        return respondJSON(snapshot(), human: summary(), json: json)
    }

    func launchAtLoginResponse(_ manager: LaunchAtLoginManager, json: Bool) -> ControlResponse {
        let object: [String: Any] = [
            "enabled": manager.isEnabled,
            "status": manager.status.title,
            "path": manager.executablePath,
            "lastError": manager.lastError ?? NSNull()
        ]
        var human = "Launch at login: \(manager.status.title)"
        if let error = manager.lastError { human += " — \(error)" }
        return respondJSON(object, human: human, json: json)
    }

    // MARK: - Exclusions

    func exclusionsCommand(_ coordinator: WindowryCoordinator, args: [String], json: Bool) -> ControlResponse {
        guard let sub = args.first?.lowercased() else {
            return ControlResponse(ok: false, error: "exclusions expects list or test <bundle-id> <title>.")
        }
        let candidates = coordinator.registry.windows.map { ExclusionCandidate(bundleIdentifier: $0.bundleIdentifier, title: $0.title) }
        switch sub {
        case "list":
            let rules = coordinator.preferences.exclusionRules
            let items: [[String: Any]] = rules.map { rule in
                [
                    "id": rule.id.uuidString,
                    "enabled": rule.enabled,
                    "bundleIdentifier": rule.bundleIdentifier ?? NSNull(),
                    "appName": rule.appName,
                    "titlePattern": rule.normalizedTitlePattern ?? NSNull(),
                    "matches": WindowExclusionEngine.previewCount(for: rule, among: candidates)
                ]
            }
            var lines: [String] = []
            if rules.isEmpty { lines.append("No exclusion rules.") }
            for rule in rules {
                let matches = WindowExclusionEngine.previewCount(for: rule, among: candidates)
                lines.append("\(rule.enabled ? "on " : "off") \(rule.summary) · \(matches) match\(matches == 1 ? "" : "es")")
            }
            lines.append("Hide excluded windows in Switcher/Dock Previews: \(coordinator.preferences.hideExcludedFromOverviews ? "on" : "off")")
            return respondJSON(["rules": items, "hideExcludedFromOverviews": coordinator.preferences.hideExcludedFromOverviews],
                               human: lines.joined(separator: "\n"), json: json)
        case "test":
            guard args.count >= 3 else {
                return ControlResponse(ok: false, error: "exclusions test needs a bundle id and a window title (use \"\" for an empty title).")
            }
            let bundleID = args[1]
            let title = args[2]
            let engine = WindowExclusionEngine(rules: coordinator.preferences.exclusionRules)
            let rule = engine.matchingRule(bundleIdentifier: bundleID, title: title)
            let object: [String: Any] = [
                "excluded": rule != nil,
                "rule": rule.map { ["id": $0.id.uuidString, "summary": $0.summary] } ?? NSNull()
            ]
            let human = rule.map { "Excluded by rule: \($0.summary)" } ?? "Not excluded."
            return respondJSON(object, human: human, json: json)
        default:
            return ControlResponse(ok: false, error: "Unknown exclusions subcommand '\(sub)'. Use list or test.")
        }
    }
}
