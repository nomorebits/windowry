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

/// Local control server for the `windowry` CLI. Binds an AF_UNIX socket in
/// ~/Library/Application Support/Windowry/control.sock for local IPC.
final class ControlServer {
    private weak var coordinator: WindowryCoordinator?
    private var serverFD: Int32 = -1
    private var running = false
    private let queue = DispatchQueue(label: "io.github.nomorebits.windowry.control", qos: .userInitiated)
    private let requestLog = Logger(subsystem: "io.github.nomorebits.windowry", category: "control")

    init(coordinator: WindowryCoordinator) {
        self.coordinator = coordinator
    }

    deinit {
        stop()
    }

    func start() {
        guard !running else { return }
        let path = ControlSocket.path
        try? FileManager.default.createDirectory(atPath: ControlSocket.directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd)
            return
        }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            pathBytes.withUnsafeBytes { source in
                destination.copyBytes(from: source)
            }
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                bind(fd, raw, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            return
        }
        chmod(path, 0o600)
        serverFD = fd
        running = true
        requestLog.notice("Control socket listening at \(path, privacy: .public)")
        queue.async { [weak self] in self?.acceptLoop(fd) }
    }

    func stop() {
        running = false
        if serverFD >= 0 {
            close(serverFD)
            serverFD = -1
            unlink(ControlSocket.path)
        }
    }

    private func acceptLoop(_ fd: Int32) {
        requestLog.notice("Accept loop started")
        while running {
            var clientAddress = sockaddr_un()
            var length = socklen_t(MemoryLayout<sockaddr_un>.size)
            let client = withUnsafeMutablePointer(to: &clientAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                    accept(fd, raw, &length)
                }
            }
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            requestLog.notice("Accepted control client \(client)")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handle(client: client)
            }
        }
    }

    private func handle(client: Int32) {
        requestLog.notice("Handling control client \(client)")
        defer { close(client) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while !data.contains(0x0A), data.count < 1_048_576 {
            let count = read(client, &buffer, buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        guard let newline = data.firstIndex(of: 0x0A) else { return }
        let payload = data.subdata(in: data.startIndex ..< newline)
        guard let request = try? JSONDecoder().decode(ControlRequest.self, from: payload) else {
            writeResponse(ControlResponse(ok: false, error: "Invalid request"), to: client)
            return
        }
        requestLog.notice("Received control request \(request.command, privacy: .public)")
        // Commands run on the main actor. The socket queue waits on a semaphore so async work
        // (e.g. layout apply launching apps) never blocks the UI or AX event delivery.
        final class ResponseBox: @unchecked Sendable {
            var value: ControlResponse?
        }
        let box = ResponseBox()
        let semaphore = DispatchSemaphore(value: 0)
        Task { @MainActor [weak self] in
            self?.requestLog.notice("Dispatch control request on main actor: \(request.command, privacy: .public)")
            box.value = await self?.respond(to: request) ?? ControlResponse(ok: false, error: "Windowry is not ready")
            semaphore.signal()
        }
        semaphore.wait()
        requestLog.notice("Completed control request: \(request.command, privacy: .public)")
        writeResponse(box.value ?? ControlResponse(ok: false, error: "Windowry is not ready"), to: client)
    }

    private func writeResponse(_ response: ControlResponse, to client: Int32) {
        var output = (try? JSONEncoder().encode(response)) ?? Data()
        output.append(0x0A)
        output.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                _ = write(client, base, raw.count)
            }
        }
    }

    // MARK: - Commands (on the main actor)

    @MainActor private func queryWindows(_ request: ControlRequest, _ coordinator: WindowryCoordinator) -> ControlResponse {
        let args = request.arguments
        if request.command == "windows" {
            guard args.isEmpty || (args.count == 2 && args.first == "--app") else { return ControlResponse(
                ok: false,
                error: "Use windows [--app NAME]."
            ) }
            return windows(coordinator, json: request.json, filter: args.last)
        }

        guard args.count <= 1, let id = args.isEmpty ? coordinator.registry.focusedWindowID : UUID(uuidString: args[0]),
              coordinator.registry.window(id) != nil
        else { return ControlResponse(
            ok: false,
            error: "No matching window."
        ) }
        return windows(coordinator, json: request.json, only: id)
    }

    @MainActor private func position(_ request: ControlRequest, _ coordinator: WindowryCoordinator) -> ControlResponse {
        let args = request.arguments
        let count = request.command == "resize" ? 2 : request.command == "send" ? 1 : 0
        guard args.count == count || args.count == count + 1,
              let id = args.count == count ? coordinator.registry.focusedWindowID : UUID(uuidString: args[count]),
              let item = coordinator.registry.window(id)
        else { return ControlResponse(
            ok: false,
            error: "Check arguments and window ID."
        ) }
        let success: Bool
        if request.command == "send" {
            guard let target = coordinator.monitors.first(where: { $0.id == args[0] || String($0.display.id) == args[0] })
            else { return ControlResponse(
                ok: false,
                error: "Unknown display."
            ) }
            success = coordinator.moveToDisplay(target.id, window: id)
        } else {
            guard coordinator.canManipulate(item), let display = Displays.display(containing: item.frame) else { return ControlResponse(
                ok: false,
                error: "Select a floating or Snap Assist window."
            ) }
            var size = item.frame.size
            if count == 2 {
                guard let width = Int(args[0]), let height = Int(args[1]), (1 ... 16384).contains(width),
                      (1 ... 16384).contains(height)
                else { return ControlResponse(
                    ok: false,
                    error: "Use resize WIDTH HEIGHT [ID]."
                ) }
                size = CGSize(width: width, height: height)
            }
            let area = WindowArea(display: display, config: coordinator.configuration(for: display, window: id))
            success = coordinator.place(area.centered(size), for: id)
        }
        guard success else { return ControlResponse(ok: false, error: "Window could not be moved.") }
        return respondJSON(["window": id.uuidString], human: "Updated window \(id)", json: request.json)
    }

    @MainActor
    private func respond(to request: ControlRequest) async -> ControlResponse {
        guard let coordinator else { return ControlResponse(ok: false, error: "Windowry is not ready") }
        coordinator.permissions.refresh()
        let args = request.arguments
        switch request.command {
        case "status":
            return status(coordinator, json: request.json)
        case "windows", "inspect": return queryWindows(request, coordinator)
        case "state":
            return respondJSON(
                ["windows": coordinator.registry.windows.count, "displays": coordinator.monitors.count,
                 "mode": coordinator.preferences.mode.rawValue],
                human: "\(coordinator.registry.windows.count) windows · \(coordinator.monitors.count) displays",
                json: request.json
            )
        case "center", "resize", "send":
            return position(request, coordinator)
        case "displays":
            return displays(json: request.json)
        case "mode":
            if let raw = args.first {
                guard let mode = Preferences.ManagementMode(rawValue: raw) else {
                    return ControlResponse(ok: false, error: "Unknown mode '\(raw)'. Use snap, flow or off.")
                }
                coordinator.setMode(mode)
                return respondJSON(["mode": mode.rawValue], human: "Mode: \(mode.title)", json: request.json)
            }
            return respondJSON(["mode": coordinator.preferences.mode.rawValue],
                               human: "Mode: \(coordinator.preferences.mode.title)", json: request.json)
        case "snap":
            guard let raw = args.first, let preset = SnapPreset(rawValue: raw) else {
                return ControlResponse(ok: false, error: "Unknown snap preset '\(args.first ?? "")'.")
            }
            guard let focused = focusedRecord(coordinator) else {
                return ControlResponse(ok: false, error: "No focused window to snap.")
            }
            guard coordinator.snapWindow(focused.id, to: preset) else {
                return ControlResponse(ok: false, error: preset.eighthIndex != nil
                    ? "Could not snap to this eighth. Check the window’s minimum size, resizing support, exclusions and Accessibility."
                    : "Could not snap the window. Check exclusions, Accessibility and window resizing support.")
            }
            return respondJSON(["snapped": preset.rawValue, "window": focused.id.uuidString],
                               human: "Snapped “\(focused.displayTitle)” → \(preset.displayName)", json: request.json)
        case "fill":
            return snapFill(coordinator, json: request.json)
        case "focus":
            guard let raw = args.first else { return ControlResponse(ok: false, error: "focus needs a direction (left|right|up|down) or window id.") }
            if let direction = Direction(rawValue: raw) {
                guard coordinator.focusNeighbor(direction) else {
                    return ControlResponse(ok: false, error: "No tiled neighbour in that direction (Auto Flow only, tiled windows).")
                }
                return respondJSON(["focused": direction.rawValue], human: "Focused neighbour: \(direction.rawValue)", json: request.json)
            }
            if let id = UUID(uuidString: raw), let record = coordinator.registry.window(id) {
                guard coordinator.focusWindow(id) else {
                    return ControlResponse(ok: false, error: "Could not focus “\(record.displayTitle)”.")
                }
                return respondJSON(["focused": record.id.uuidString, "title": record.displayTitle],
                                   human: "Focused “\(record.displayTitle)”", json: request.json)
            }
            return ControlResponse(ok: false, error: "Unknown direction or window id '\(raw)'.")
        case "move":
            guard let raw = args.first, let direction = Direction(rawValue: raw) else {
                return ControlResponse(ok: false, error: "move needs a direction (left|right|up|down).")
            }
            guard coordinator.moveFocused(direction) else {
                return ControlResponse(ok: false, error: "No tiled neighbour to swap with in that direction (Auto Flow only).")
            }
            return respondJSON(["moved": direction.rawValue], human: "Moved focused window \(direction.rawValue).", json: request.json)
        case "balance":
            guard coordinator.balance() else { return ControlResponse(ok: false, error: "Balance is only available in Auto Flow.") }
            return respondJSON(["balanced": true], human: "Balanced Flow windows to 50 / 50.", json: request.json)
        case "rotate":
            let clockwise = (args.first ?? "cw") != "ccw"
            guard coordinator.rotate(clockwise: clockwise) else {
                return ControlResponse(ok: false, error: "Rotate needs an Auto Flow layout on the display.")
            }
            return respondJSON(
                ["rotated": clockwise ? "cw" : "ccw"],
                human: "Rotated layout \(clockwise ? "clockwise" : "counter-clockwise").",
                json: request.json
            )
        case "flip":
            guard coordinator.flipAroundFocused() else {
                return ControlResponse(ok: false, error: "Flip needs a tiled focused window in Auto Flow.")
            }
            return respondJSON(["flipped": true], human: "Flipped around the focused window.", json: request.json)
        case "toggle-float":
            guard coordinator.toggleFloat() else {
                return ControlResponse(ok: false, error: "Toggling float needs a focused window in Auto Flow.")
            }
            return respondJSON(["toggled": "float"], human: "Toggled tiling / floating.", json: request.json)
        case "toggle-orientation":
            guard coordinator.toggleOrientation() else {
                return ControlResponse(ok: false, error: "Cannot toggle orientation: windows would fall below the minimum size (200 × 140 pt).")
            }
            return respondJSON(["toggled": "orientation"], human: "Toggled split orientation.", json: request.json)
        case "dock-preview", "dock":
            return dockPreview(coordinator, args: args, json: request.json)
        case "layout", "layouts":
            return await layoutCommand(coordinator, args: args, json: request.json)
        case "launch-at-login", "login":
            let manager = coordinator.launchAtLogin
            manager.reloadNow()
            let arg = args.first?.lowercased()
            if let arg {
                let enable: Bool? = switch arg {
                case "on", "enable", "enabled", "true", "1": true
                case "off", "disable", "disabled", "false", "0": false
                default: nil
                }
                guard let enable else {
                    if arg == "status" {
                        // handled by the common response below
                    } else {
                        return ControlResponse(ok: false, error: "launch-at-login expects on, off or status.")
                    }
                    return launchAtLoginResponse(manager, json: request.json)
                }
                _ = manager.setEnabled(enable)
                if let error = manager.lastError, !error.isEmpty, !manager.isEnabled {
                    return ControlResponse(ok: false, error: error)
                }
            }
            return launchAtLoginResponse(manager, json: request.json)
        case "exclusions":
            return exclusionsCommand(coordinator, args: args, json: request.json)
        case "refresh":
            coordinator.registry.refresh()
            return respondJSON(["refreshed": true], human: "Refreshed window list.", json: request.json)
        case "macos-tiling":
            if let raw = args.first?.lowercased() {
                let onValues = ["on", "enable", "true", "1"]
                let offValues = ["off", "disable", "false", "0"]
                if onValues.contains(raw) || offValues.contains(raw) {
                    let enabled = onValues.contains(raw)
                    guard coordinator.macOSTiling.setEnabled(enabled) else {
                        return ControlResponse(ok: false, error: coordinator.macOSTiling.lastError ?? "Could not update macOS tiling settings.")
                    }
                    return respondJSON(["macOSTilingEnabled": coordinator.macOSTiling.isEnabled],
                                       human: "macOS built-in drag tiling: \(coordinator.macOSTiling.isEnabled ? "On" : "Off")",
                                       json: request.json)
                }
                guard raw == "status" else {
                    return ControlResponse(ok: false, error: "Use `windowry macos-tiling on|off|status`.")
                }
            }
            coordinator.macOSTiling.reloadNow()
            return respondJSON(["macOSTilingEnabled": coordinator.macOSTiling.isEnabled],
                               human: "macOS built-in drag tiling: \(coordinator.macOSTiling.isEnabled ? "On" : "Off")",
                               json: request.json)
        default:
            return ControlResponse(ok: false, error: "Unknown command '\(request.command)'. Run `windowry --help`.")
        }
    }

    @MainActor
    private func focusedRecord(_ coordinator: WindowryCoordinator) -> WindowRegistry.WindowRecord? {
        coordinator.registry.focusedWindowID.flatMap { coordinator.registry.window($0) }
    }

    @MainActor
    private func snapFill(_ coordinator: WindowryCoordinator, json: Bool) -> ControlResponse {
        guard let focused = focusedRecord(coordinator) else {
            return ControlResponse(ok: false, error: "No focused window to fill.")
        }
        guard coordinator.snapWindow(focused.id, to: .fill) else {
            return ControlResponse(ok: false, error: "Could not fill the screen. Check exclusions, Accessibility and window resizing support.")
        }
        return respondJSON(["snapped": SnapPreset.fill.rawValue, "window": focused.id.uuidString],
                           human: "Filled screen with “\(focused.displayTitle)”", json: json)
    }

    @MainActor
    private func status(_ coordinator: WindowryCoordinator, json: Bool) -> ControlResponse {
        let prefs = coordinator.preferences
        let registry = coordinator.registry
        let focused = focusedRecord(coordinator)
        let visibleCount = registry.windows.filter { !$0.isMinimized }.count
        var object: [String: Any] = [
            "version": windowryVersion,
            "mode": prefs.mode.rawValue,
            "accessibilityTrusted": coordinator.permissions.accessibilityTrusted,
            "screenRecordingTrusted": coordinator.permissions.screenRecordingTrusted,
            "windowCount": visibleCount,
            "flowWindowCount": coordinator.managedFlowWindowCount,
            "macOSTilingEnabled": coordinator.macOSTiling.isEnabled,
            "socket": ControlSocket.path
        ]
        if let focused {
            object["focused"] = ["id": focused.id.uuidString, "app": focused.appName, "title": focused.displayTitle]
        }
        let access = coordinator.permissions.accessibilityTrusted ? "granted" : "not granted"
        let nativeTiling = coordinator.macOSTiling.isEnabled ? "on" : "off"
        var human = "Windowry \(windowryVersion) — mode: \(prefs.mode.title) — Accessibility: \(access) — macOS built-in tiling: \(nativeTiling)"
        human += " — Screen Recording: " + (coordinator.permissions.screenRecordingTrusted ? "granted" : "unavailable")
        human += "\n\(visibleCount) window\(visibleCount == 1 ? "" : "s") visible"
        if prefs.mode == .flow { human += " · \(coordinator.managedFlowWindowCount) managed by Auto Flow" }
        if let focused { human += "\nFocused: \(focused.appName) — \(focused.displayTitle)" }
        return respondJSON(object, human: human, json: json)
    }

    @MainActor
    private func dockPreview(_ coordinator: WindowryCoordinator, args: [String], json: Bool) -> ControlResponse {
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

    @MainActor
    private func launchAtLoginResponse(_ manager: LaunchAtLoginManager, json: Bool) -> ControlResponse {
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

    @MainActor
    private func exclusionsCommand(_ coordinator: WindowryCoordinator, args: [String], json: Bool) -> ControlResponse {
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

    // MARK: - Layout recipes

    private static let recipeDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    @MainActor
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

    @MainActor
    private func layoutCommand(_ coordinator: WindowryCoordinator, args: [String], json: Bool) async -> ControlResponse {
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
                let heading = dryRun ? "Would move" : "Moved"
                lines.append("\(heading) \(report.movedCount) window\(report.movedCount == 1 ? "" : "s") for layout “\(report.plan.recipeName)”.")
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

    @MainActor
    private func windows(_ coordinator: WindowryCoordinator, json: Bool, filter: String? = nil, only: UUID? = nil) -> ControlResponse {
        let registry = coordinator.registry
        let focusedID = registry.focusedWindowID
        let records = registry.windows.filter { record in
            if let only { return record.id == only }
            guard let filter else { return true }
            return record.appName.localizedCaseInsensitiveContains(filter) || record.bundleIdentifier == filter
        }
        let items: [[String: Any]] = records.map { record in
            [
                "id": record.id.uuidString,
                "pid": Int(record.pid),
                "app": record.appName,
                "bundleIdentifier": record.bundleIdentifier,
                "title": record.displayTitle,
                "frame": ["x": record.frame.minX, "y": record.frame.minY, "width": record.frame.width, "height": record.frame.height],
                "minimized": record.isMinimized,
                "focused": record.id == focusedID
            ]
        }
        guard json else {
            var lines = ["ID\tAPP\tTITLE\tFRAME"]
            for record in records {
                let frame = "\(Int(record.frame.minX)),\(Int(record.frame.minY)) \(Int(record.frame.width))×\(Int(record.frame.height))"
                lines.append("\(record.id.uuidString)\t\(record.appName)\t\(record.displayTitle)\t\(frame)")
            }
            return ControlResponse(ok: true, output: lines.joined(separator: "\n"))
        }
        return respondJSON(["windows": items], human: "", json: true)
    }

    @MainActor
    private func displays(json: Bool) -> ControlResponse {
        let all = Displays.current()
        let items: [[String: Any]] = all.map { display in
            [
                "id": Int(display.id), "key": Monitor.key(display.id),
                "name": display.name,
                "primary": display.isPrimary,
                "frame": ["x": display.frame.x, "y": display.frame.y, "width": display.frame.width, "height": display.frame.height],
                "visibleFrame": [
                    "x": display.visibleFrame.x,
                    "y": display.visibleFrame.y,
                    "width": display.visibleFrame.width,
                    "height": display.visibleFrame.height
                ]
            ]
        }
        guard json else {
            let lines = all.map { "\($0.id)\t\($0.name)\($0.isPrimary ? " (primary)" : "")\t\(Int($0.frame.width))×\(Int($0.frame.height))" }
            return ControlResponse(ok: true, output: lines.joined(separator: "\n"))
        }
        return respondJSON(["displays": items], human: "", json: true)
    }

    private func respondJSON(_ object: [String: Any], human: String, json: Bool) -> ControlResponse {
        guard json else { return ControlResponse(ok: true, output: human) }
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let string = String(data: data, encoding: .utf8)
        {
            return ControlResponse(ok: true, output: string)
        }
        return ControlResponse(ok: true, output: "{}")
    }
}
