// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Combine
import Foundation
import OSLog
import WindowryKit

/// Manages Windowry's per-user LaunchAgent so the app can start quietly at login.
///
/// A user LaunchAgent in ~/Library/LaunchAgents is used instead of SMAppService.mainApp because
/// Windowry is a locally built, self-signed app that may live outside /Applications. The plist is
/// plain XML, contains only the app's executable path, and is written/removed atomically.
@MainActor
public final class LaunchAtLoginManager: ObservableObject {
    public enum Status: Equatable {
        case notRegistered
        case enabled
        case needsUpdate
        case error(String)

        public var isEnabled: Bool { self == .enabled }
        public var title: String {
            switch self {
            case .notRegistered: return "Off"
            case .enabled: return "On"
            case .needsUpdate: return "Needs update"
            case .error: return "Error"
            }
        }
    }

    @Published public private(set) var status: Status = .notRegistered
    @Published public private(set) var lastError: String?

    public let plistURL: URL
    public let executablePath: String
    private let launchAgentsDirectory: URL
    private let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "login")

    public init(home: URL? = nil) {
        let base = home ?? FileManager.default.homeDirectoryForCurrentUser
        launchAgentsDirectory = base.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        plistURL = launchAgentsDirectory.appendingPathComponent("\(LaunchAgentPlist.label).plist")
        executablePath = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .resolvingSymlinksInPath().standardizedFileURL.path
        status = Self.computeStatus(plistURL: plistURL, executablePath: executablePath)
    }

    public var isEnabled: Bool { status == .enabled }

    public func refresh() {
        let newStatus = Self.computeStatus(plistURL: plistURL, executablePath: executablePath)
        if newStatus != status {
            DispatchQueue.main.async { [weak self] in
                guard let self, status != newStatus else { return }
                status = newStatus
            }
        }
    }

    public func reloadNow() {
        status = Self.computeStatus(plistURL: plistURL, executablePath: executablePath)
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Bool {
        lastError = nil
        let ok = enabled ? enable() : disable()
        reloadNow()
        return ok
    }

    public func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Enable / disable

    private func enable() -> Bool {
        do {
            try FileManager.default.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
            let data = try LaunchAgentPlist.data(executablePath: executablePath)
            try data.write(to: plistURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plistURL.path)
        } catch {
            lastError = "Could not write login item: \(error.localizedDescription)"
            return false
        }
        // Replace any stale loaded job before bootstrapping the fresh plist.
        _ = runLaunchctl(["bootout", serviceTarget])
        let result = runLaunchctl(["bootstrap", domainTarget, plistURL.path])
        if result.status != 0 {
            let detail = result.message.isEmpty ? "launchctl exit \(result.status)" : result.message
            lastError = "Could not enable login item: \(detail)"
            try? FileManager.default.removeItem(at: plistURL)
            _ = runLaunchctl(["bootout", serviceTarget])
            log.error("LaunchAgent bootstrap failed: \(result.status, privacy: .public)")
            return false
        }
        log.notice("LaunchAgent enabled at \(self.plistURL.path, privacy: .public)")
        return true
    }

    private func disable() -> Bool {
        let result = runLaunchctl(["bootout", serviceTarget])
        // bootout returns a non-zero status when the job is not loaded; removing the plist still disables it.
        if result.status != 0, FileManager.default.fileExists(atPath: plistURL.path), Self.isLoaded(label: LaunchAgentPlist.label) {
            lastError = "Could not stop login item: \(result.message.isEmpty ? "launchctl exit \(result.status)" : result.message)"
            return false
        }
        do {
            if FileManager.default.fileExists(atPath: plistURL.path) {
                try FileManager.default.removeItem(at: plistURL)
            }
        } catch {
            lastError = "Could not remove login item: \(error.localizedDescription)"
            return false
        }
        log.notice("LaunchAgent disabled")
        return true
    }

    private var domainTarget: String { "gui/\(getuid())" }
    private var serviceTarget: String { "gui/\(getuid())/\(LaunchAgentPlist.label)" }

    private func runLaunchctl(_ arguments: [String]) -> (status: Int32, message: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, message)
    }

    // MARK: - Status

    private static func computeStatus(plistURL: URL, executablePath: String) -> Status {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              plist["Label"] as? String == LaunchAgentPlist.label,
              let args = plist["ProgramArguments"] as? [String],
              let program = args.first
        else {
            return .notRegistered
        }
        guard program == executablePath else { return .needsUpdate }
        return isLoaded(label: LaunchAgentPlist.label) ? .enabled : .notRegistered
    }

    private static func isLoaded(label: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["print", "gui/\(getuid())/\(label)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}
