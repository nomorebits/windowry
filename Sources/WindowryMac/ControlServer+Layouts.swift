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
    // MARK: - Layout recipes

    private static let recipeDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private func recipeSummary(_ recipe: LayoutRecipe) -> [String: Any] {
        [
            "id": recipe.id.uuidString,
            "name": recipe.name,
            "placements": recipe.placements.count,
            "displays": Set(recipe.placements.map(\.display.id)).count,
            "launchMissingApps": recipe.launchMissingApps,
            "createdAt": Self.recipeDateFormatter.string(from: recipe.createdAt),
            "updatedAt": Self.recipeDateFormatter.string(from: recipe.updatedAt)
        ]
    }

    func layoutCommand(_ coordinator: WindowryCoordinator, args: [String], json: Bool) async -> ControlResponse {
        guard let sub = args.first?.lowercased() else {
            return ControlResponse(ok: false, error: "layout expects save, list, show, apply, rename or delete.")
        }
        let rest = Array(args.dropFirst())
        let flags = Set(rest.filter { $0.hasPrefix("--") }.map { $0.lowercased() })
        let names = rest.filter { !$0.hasPrefix("--") }
        do {
            switch sub {
            case "save":
                guard names.count == 1 else {
                    return ControlResponse(ok: false, error: "layout save needs one name (quote names containing spaces). Options: --replace.")
                }
                for flag in flags where flag != "--replace" && flag != "--launch-missing" {
                    return ControlResponse(ok: false, error: "Unknown option '\(flag)' for layout save. Options: --replace, --launch-missing.")
                }
                let recipe = try coordinator.saveLayoutRecipe(named: names[0], replace: flags.contains("--replace"),
                                                              launchMissingApps: flags.contains("--launch-missing"))
                return respondJSON(
                    ["layout": recipeSummary(recipe)],
                    human: "Saved layout “\(recipe.name)” (\(recipe.placements.count) windows).",
                    json: json
                )
            case "list":
                guard names.isEmpty else { return ControlResponse(ok: false, error: "layout list takes no arguments.") }
                let summaries = coordinator.layoutRecipes.map { recipeSummary($0) }
                var lines: [String] = []
                if coordinator.layoutRecipes.isEmpty {
                    lines.append("No saved layouts.")
                } else {
                    for recipe in coordinator.layoutRecipes {
                        let count = recipe.placements.count
                        let displays = Set(recipe.placements.map(\.display.id)).count
                        lines.append("\(recipe.name)\t\(count) window\(count == 1 ? "" : "s") · \(displays) display\(displays == 1 ? "" : "s")")
                    }
                }
                for warning in coordinator.layoutWarnings {
                    lines.append("Warning: \(warning)")
                }
                return respondJSON(["layouts": summaries, "warnings": coordinator.layoutWarnings], human: lines.joined(separator: "\n"), json: json)
            case "show":
                guard names.count == 1 else { return ControlResponse(ok: false, error: "layout show needs a name.") }
                let recipe = try coordinator.layoutRecipe(named: names[0])
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(recipe)
                let object = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
                var human = ["Layout “\(recipe.name)” — \(recipe.placements.count) placement\(recipe.placements.count == 1 ? "" : "s")"]
                for placement in recipe.placements {
                    let matcher = placement.matcher
                    let n = placement.normalizedFrame
                    let title = matcher.title.isEmpty ? "(untitled)" : matcher.title
                    human.append(String(
                        format: "  %@ — %@ · %@ · x %.2f y %.2f  %.2f×%.2f",
                        matcher.appName,
                        title,
                        placement.display.name,
                        n.x,
                        n.y,
                        n.width,
                        n.height
                    ))
                }
                return respondJSON(["layout": object], human: human.joined(separator: "\n"), json: json)
            case "apply":
                guard names.count == 1 else {
                    return ControlResponse(ok: false, error: "layout apply needs a name. Options: --dry-run.")
                }
                for flag in flags where flag != "--dry-run" && flag != "--launch" && flag != "--no-launch" {
                    return ControlResponse(ok: false, error: "Unknown option '\(flag)' for layout apply. Options: --dry-run, --launch, --no-launch.")
                }
                if flags.contains("--launch"), flags.contains("--no-launch") {
                    return ControlResponse(ok: false, error: "Use either --launch or --no-launch, not both.")
                }
                let dryRun = flags.contains("--dry-run")
                let launchOverride: Bool? = flags.contains("--launch") ? true : (flags.contains("--no-launch") ? false : nil)
                let report = try await coordinator.applyLayoutRecipe(named: names[0], dryRun: dryRun, launchOverride: launchOverride)
                let displays = Displays.current()
                let displayNames = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.name) })
                let moves: [[String: Any]] = report.plan.moves.map { move in
                    [
                        "window": move.windowID.uuidString,
                        "app": move.appName,
                        "title": move.windowTitle,
                        "display": move.displayID,
                        "displayName": displayNames[move.displayID] ?? "Display \(move.displayID)",
                        "match": move.matchReason.rawValue,
                        "target": ["x": move.target.x, "y": move.target.y, "width": move.target.width, "height": move.target.height]
                    ]
                }
                let missing: [[String: Any]] = report.plan.missing.map { item in
                    [
                        "placement": item.placementID.uuidString,
                        "app": item.appName,
                        "title": item.title,
                        "displayName": item.displayName,
                        "reason": item.reason.rawValue
                    ]
                }
                let warnings = report.plan.warnings + report.failures
                let appReports: [[String: Any]] = report.launchedApps.map { item in
                    ["app": item.appName, "bundleIdentifier": item.bundleIdentifier, "outcome": item.outcome, "detail": item.detail ?? NSNull()]
                }
                let wouldLaunch = report.launchedApps.filter { $0.outcome == "wouldLaunch" }.map(\.appName)
                let object: [String: Any] = [
                    "layout": report.plan.recipeName,
                    "dryRun": dryRun,
                    "moved": report.movedCount,
                    "planned": report.plan.moves.count,
                    "adjustments": report.adjustments,
                    "moves": moves,
                    "missing": missing,
                    "warnings": warnings,
                    "launchedApps": appReports,
                    "wouldLaunch": wouldLaunch,
                    "wouldReopen": report.launchedApps.filter { $0.outcome == "wouldReopen" }.map(\.appName)
                ]
                if !dryRun, report.movedCount == 0 {
                    let reason = report.failures.first ?? "No matching windows were found."
                    return ControlResponse(ok: false, error: "Layout “\(report.plan.recipeName)” did not move any windows. \(reason)")
                }
                var lines: [String] = []
                let count = report.count(dryRun: dryRun)
                let heading = dryRun ? "Would move" : "Moved"
                lines.append("\(heading) \(count) window\(count == 1 ? "" : "s") for layout “\(report.plan.recipeName)”.")
                for move in report.plan.moves {
                    let title = move.windowTitle.isEmpty ? "(untitled)" : move.windowTitle
                    let target = move.target
                    let reason = switch move.matchReason {
                    case .exactTitle: "exact title"
                    case .appIndex: "app fallback (index)"
                    case .appRecent: "app fallback (recent)"
                    }
                    let displayName = displayNames[move.displayID] ?? "Display \(move.displayID)"
                    lines.append(String(format: "  %@ — %@ → %@ · %d,%d %d×%d (%@)", move.appName, title, displayName,
                                        Int(target.x.rounded()), Int(target.y.rounded()), Int(target.width.rounded()), Int(target.height.rounded()),
                                        reason))
                }
                for item in report.plan.missing {
                    let title = item.title.isEmpty ? "(untitled)" : item.title
                    let why = item.reason == .missingDisplay ? "display “\(item.displayName)” not connected" : "window not found"
                    lines.append("  Missing: \(item.appName) — \(title) (\(why))")
                }
                for app in report.launchedApps {
                    switch app.outcome {
                    case "wouldReopen": lines.append("  Would reopen: \(app.appName)")
                    case "reopened": lines.append("  Reopened: \(app.appName)")
                    case "wouldLaunch": lines.append("  Would launch: \(app.appName)")
                    case "launched": lines.append("  Launched: \(app.appName)")
                    case "noWindow": lines.append("  Opened: \(app.appName) (no window appeared within 5 seconds)")
                    case "failed": lines.append("  Launch failed: \(app.appName) — \(app.detail ?? "unknown error")")
                    case "alreadyRunning": lines.append("  Not launched: \(app.appName) is already running")
                    case "excluded": lines.append("  Not launched: \(app.appName) is excluded by a rule")
                    case "notInstalled": lines.append("  Not launched: \(app.appName) is not installed")
                    default: break
                    }
                }
                lines.append(contentsOf: report.adjustments)
                for line in warnings {
                    lines.append("  Warning: \(line)")
                }
                return respondJSON(object, human: lines.joined(separator: "\n"), json: json)
            case "rename":
                guard names.count == 2 else {
                    return ControlResponse(ok: false, error: "layout rename needs the current name and the new name (quote names containing spaces).")
                }
                let recipe = try coordinator.renameLayoutRecipe(named: names[0], to: names[1])
                return respondJSON(["layout": recipeSummary(recipe)], human: "Renamed layout to “\(recipe.name)”.", json: json)
            case "delete":
                guard names.count == 1 else { return ControlResponse(ok: false, error: "layout delete needs a name.") }
                try coordinator.deleteLayoutRecipe(named: names[0])
                return respondJSON(["deleted": names[0]], human: "Deleted layout “\(names[0])”.", json: json)
            default:
                return ControlResponse(ok: false, error: "Unknown layout subcommand '\(sub)'. Use save, list, show, apply, rename or delete.")
            }
        } catch {
            return ControlResponse(ok: false, error: error.localizedDescription)
        }
    }
}
