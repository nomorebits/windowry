// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Darwin
import Foundation
import WindowryKit

// MARK: - Helpers

func writeStandardError(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

func printUsage() {
    print("""
    windowry \(windowryVersion) — local command line for the Windowry window manager.

    USAGE
      windowry <command> [arguments] [--json]

    COMMANDS
      status                     App version, mode, Accessibility state, focused window
      state                      Count windows and displays
      watch                      Print workspace change notifications until interrupted
      inspect [id]               Show one window (defaults to focused)
      send <display-id> [id]     Move a window to a display
      center [id]                Center a floating window
      resize <width> <height> [id] Resize and center a floating window
      windows [--app name]       List visible standard windows (id, app, title, frame)
      displays                   List displays and their frames
      mode [snap|flow|off]       Read or change the window-management mode
      snap <preset>              Snap the focused window to a preset (see below)
      fill                       Fill the screen with the focused window
      focus <left|right|up|down> Focus a neighbouring window (Auto Flow)
      focus <window-id>          Focus a specific window by id
      move <left|right|up|down>  Move the focused window in the layout (Auto Flow)
      balance                    Balance Auto Flow splits to 50 / 50
      rotate [cw|ccw]            Rotate the Auto Flow layout
      flip                       Flip the nearest split around the focused window
      toggle-float               Toggle tiling / floating for the focused window
      toggle-orientation         Toggle split orientation around the focused window
      refresh                    Refresh the window list from macOS
      macos-tiling [on|off]      Read or toggle macOS's built-in drag tiling
      dock-preview [status|on|off]  Show or toggle Dock hover previews
      launch-at-login [status|on|off]  Start Windowry automatically at login
      exclusions [list|test ...]    Inspect exclusion rules
      dock-preview size <small|medium|large>
      dock-preview only-multi <on|off>
      dock-preview click <none|minimize-current|minimize-single>
      layout save <name> [--replace] [--launch-missing]  Capture arrangement as a recipe (opt-in app launching)
      layout list                      List saved layout recipes
      layout show <name>               Show a recipe's placements
      layout apply <name> [--dry-run] [--launch|--no-launch]  Restore a recipe (optionally launch missing apps)
      layout rename <old> <new>        Rename a saved recipe
      layout delete <name>             Delete a saved recipe
      version | --version        Print the CLI version
      help | --help              Show this help

    SNAP PRESETS
      leftHalf rightHalf topHalf bottomHalf
      topLeftQuarter topRightQuarter bottomLeftQuarter bottomRightQuarter
      leftThird centerThird rightThird leftTwoThirds rightTwoThirds
      topLeftSixth topCenterSixth topRightSixth bottomLeftSixth bottomCenterSixth bottomRightSixth
      fill

    Aliases such as left, right, top, bottom, topLeft, bottomRight and max are accepted.
    Add --json for machine-readable output. The CLI talks only to the running app over a local
    Unix socket (\(ControlSocket.path)); no network is involved.
    """)
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    writeStandardError("windowry: \(message)")
    exit(code)
}

func preset(named raw: String) -> SnapPreset? {
    if let exact = SnapPreset(rawValue: raw) { return exact }
    switch raw.lowercased() {
    case "left", "lefthalf": return .leftHalf
    case "right", "righthalf": return .rightHalf
    case "top", "tophalf": return .topHalf
    case "bottom", "bottomhalf": return .bottomHalf
    case "topleft", "topleftquarter": return .topLeftQuarter
    case "topright", "toprightquarter": return .topRightQuarter
    case "bottomleft", "bottomleftquarter": return .bottomLeftQuarter
    case "bottomright", "bottomrightquarter": return .bottomRightQuarter
    case "center", "centerthird", "middle": return .centerThird
    case "max", "maximize", "full", "fill": return .fill
    default: return nil
    }
}

func makeUnixSocket() -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { fail("could not create local socket") }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = ControlSocket.path
    let bytes = Array(path.utf8CString)
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
        close(fd)
        fail("control socket path is too long")
    }
    withUnsafeMutableBytes(of: &address.sun_path) { destination in
        bytes.withUnsafeBytes { source in destination.copyBytes(from: source) }
    }
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
            connect(fd, raw, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard result == 0 else {
        close(fd)
        fail("Windowry is not running (no control socket at \(path)). Launch Windowry.app first.")
    }
    return fd
}

func send(_ request: ControlRequest) -> ControlResponse {
    let fd = makeUnixSocket()
    defer { close(fd) }
    guard var payload = try? JSONEncoder().encode(request) else { fail("could not encode request") }
    payload.append(0x0A)
    payload.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return }
        var written = 0
        while written < raw.count {
            let count = write(fd, base.advanced(by: written), raw.count - written)
            if count <= 0 { break }
            written += count
        }
    }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while !data.contains(0x0A), data.count < 4_194_304 {
        let count = read(fd, &buffer, buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    guard let newline = data.firstIndex(of: 0x0A),
          let response = try? JSONDecoder().decode(ControlResponse.self, from: data.subdata(in: data.startIndex ..< newline))
    else {
        fail("invalid response from Windowry")
    }
    return response
}

// MARK: - Argument parsing

var arguments = Array(CommandLine.arguments.dropFirst())
let json = arguments.contains("--json")
arguments.removeAll { $0 == "--json" }

guard let first = arguments.first else {
    printUsage()
    exit(0)
}

if first == "--help" || first == "-h" || first == "help" {
    printUsage()
    exit(0)
}

if first == "--version" || first == "version" {
    print("windowry \(windowryVersion)")
    exit(0)
}

var command = first
var commandArguments: [String] = Array(arguments.dropFirst())

switch first.lowercased() {
case "watch":
    let token = DistributedNotificationCenter.default().addObserver(
        forName: Notification.Name("app.windowry.workspace.changed"),
        object: nil,
        queue: .main
    ) { _ in
        let message = json ? #"{"event":"workspaceChanged"}"# : "Workspace changed"
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
    withExtendedLifetime(token) { RunLoop.main.run() }
    exit(0)
case "list":
    command = "windows"
case "state", "inspect", "send", "center", "resize", "status", "windows", "displays", "refresh", "balance", "flip":
    command = first.lowercased()
case "snap":
    guard let raw = commandArguments.first, let resolved = preset(named: raw) else {
        let raw = commandArguments.first ?? ""
        fail("unknown snap preset '\(raw)'. Run `windowry --help` for the list.")
    }
    commandArguments = [resolved.rawValue]
case "fill":
    command = "snap"
    commandArguments = [SnapPreset.fill.rawValue]
case "mode":
    if let raw = commandArguments.first {
        let value = raw.lowercased() == "auto" ? "flow" : raw.lowercased()
        guard ["snap", "flow", "off"].contains(value) else {
            fail("unknown mode '\(raw)'. Use snap, flow or off.")
        }
        commandArguments = [value]
    }
case "focus":
    guard let raw = commandArguments.first else { fail("focus needs a direction (left|right|up|down) or a window id.") }
    if Direction(rawValue: raw) == nil, UUID(uuidString: raw) == nil {
        fail("focus expects left, right, up, down or a window UUID from `windowry windows`.")
    }
    commandArguments = [raw]
case "move":
    guard let raw = commandArguments.first, Direction(rawValue: raw) != nil else {
        fail("move needs a direction: left, right, up or down.")
    }
    commandArguments = [raw]
case "launch-at-login", "login":
    command = "launch-at-login"
    if let raw = commandArguments.first?.lowercased() {
        let allowed = ["on", "off", "enable", "disable", "true", "false", "1", "0", "status"]
        guard allowed.contains(raw) else { fail("launch-at-login expects on, off or status.") }
        commandArguments = [raw]
    }
case "exclusions":
    command = "exclusions"
    guard let sub = commandArguments.first?.lowercased(), ["list", "test"].contains(sub) else {
        fail("exclusions expects list or test <bundle-id> <title>.")
    }
    if sub == "test", commandArguments.count < 3 { fail("exclusions test needs a bundle id and a window title (use \"\" for an empty title).") }
    if sub == "list", commandArguments.count > 1 { fail("exclusions list takes no arguments.") }
    commandArguments = sub == "list" ? ["list"] : ["test"] + Array(commandArguments.dropFirst())
case "dock-preview", "dock":
    command = "dock-preview"
    guard commandArguments.count <= 2 else {
        fail("dock-preview expects status, on, off, size small|medium|large, only-multi on|off, or click none|minimize-current|minimize-single.")
    }
case "layout", "layouts":
    command = "layout"
    guard let sub = commandArguments.first?.lowercased() else {
        fail("layout needs save, list, show, apply, rename or delete.")
    }
    let rest = Array(commandArguments.dropFirst())
    let flags = rest.filter { $0.hasPrefix("--") }
    let names = rest.filter { !$0.hasPrefix("--") }
    switch sub {
    case "save", "apply":
        guard names.count == 1 else { fail("layout \(sub) needs one layout name (use quotes for spaces).") }
        let allowed: Set<String> = sub == "save" ? ["--replace", "--launch-missing"] : ["--dry-run", "--launch", "--no-launch"]
        for flag in flags where !allowed.contains(flag.lowercased()) {
            fail("unknown option '\(flag)' for layout \(sub).")
        }
        commandArguments = [sub, names[0]] + flags
    case "show", "delete":
        guard names.count == 1, flags.isEmpty else { fail("layout \(sub) needs one layout name.") }
        commandArguments = [sub, names[0]]
    case "rename":
        guard names.count == 2, flags.isEmpty else { fail("layout rename needs the current name and the new name.") }
        commandArguments = [sub] + names
    case "list":
        guard flags.isEmpty, names.isEmpty else { fail("layout list takes no arguments.") }
        commandArguments = ["list"]
    default:
        fail("unknown layout subcommand '\(sub)'. Use save, list, show, apply, rename or delete.")
    }
case "macos-tiling", "builtin-tiling":
    command = "macos-tiling"
    if let raw = commandArguments.first?.lowercased() {
        let allowed = ["on", "off", "enable", "disable", "true", "false", "1", "0", "status"]
        guard allowed.contains(raw) else { fail("macos-tiling expects on, off or status.") }
        commandArguments = [raw]
    }
case "rotate":
    let raw = (commandArguments.first ?? "cw").lowercased()
    switch raw {
    case "cw", "clockwise", "right": commandArguments = ["cw"]
    case "ccw", "counterclockwise", "counter-clockwise", "left": commandArguments = ["ccw"]
    default: fail("rotate expects cw or ccw.")
    }
case "toggle-float", "toggle-orientation":
    command = first.lowercased()
case "flow":
    guard let sub = commandArguments.first else { fail("flow needs balance, rotate, flip, toggle-float or toggle-orientation.") }
    let rest = Array(commandArguments.dropFirst())
    switch sub {
    case "balance": command = "balance"; commandArguments = []
    case "flip": command = "flip"; commandArguments = []
    case "rotate": command = "rotate"; commandArguments = rest
    case "toggle-float": command = "toggle-float"; commandArguments = []
    case "toggle-orientation": command = "toggle-orientation"; commandArguments = []
    default: fail("unknown flow subcommand '\(sub)'.")
    }
default:
    fail("unknown command '\(first)'. Run `windowry --help`.")
}

let response = send(ControlRequest(command: command, arguments: commandArguments, json: json))
if response.ok {
    if let output = response.output, !output.isEmpty { print(output) }
    exit(0)
} else {
    fail(response.error ?? "command failed")
}
