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
@MainActor
final class ControlServer {
    private weak var coordinator: WindowryCoordinator?
    private var listener: DispatchSourceRead?
    private let queue = DispatchQueue(label: "io.github.nomorebits.windowry.control", qos: .userInitiated)
    private nonisolated static let requestLog = Logger(subsystem: "io.github.nomorebits.windowry", category: "control")

    init(coordinator: WindowryCoordinator) {
        self.coordinator = coordinator
    }

    isolated deinit {
        stop()
    }

    func start() {
        guard listener == nil else { return }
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
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            close(fd)
            unlink(path)
            return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setCancelHandler { @Sendable in close(fd) }
        source.setEventHandler { @Sendable [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            guard let self, fcntl(client, F_SETFL, 0) == 0 else {
                close(client)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { self.handle(client: client) }
        }
        listener = source
        source.activate()
    }

    func stop() {
        guard let listener else { return }
        listener.cancel()
        self.listener = nil
        unlink(ControlSocket.path)
    }

    private nonisolated func handle(client: Int32) {
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        let size = socklen_t(MemoryLayout.size(ofValue: timeout))
        guard setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
              setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0,
              let payload = ControlSocket.readMessage(from: client, limit: 1_048_576)
        else {
            close(client)
            return
        }
        guard let request = try? JSONDecoder().decode(ControlRequest.self, from: payload) else {
            Self.finish(ControlResponse(ok: false, error: "Invalid request"), client: client)
            return
        }
        // Only the command needs the main actor. Encode and send the reply off the UI thread.
        Task { @MainActor in
            let response = await self.respond(to: request)
            DispatchQueue.global(qos: .userInitiated).async {
                Self.finish(response, client: client)
            }
        }
    }

    private nonisolated static func finish(_ response: ControlResponse, client: Int32) {
        defer { close(client) }
        guard let payload = try? JSONEncoder().encode(response), ControlSocket.writeMessage(payload, to: client) else {
            requestLog.debug("Could not deliver local control response")
            return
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

    func respondJSON(_ object: [String: Any], human: String, json: Bool) -> ControlResponse {
        guard json else { return ControlResponse(ok: true, output: human) }
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let string = String(data: data, encoding: .utf8)
        {
            return ControlResponse(ok: true, output: string)
        }
        return ControlResponse(ok: true, output: "{}")
    }
}
