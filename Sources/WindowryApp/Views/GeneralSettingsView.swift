// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Combine
import SwiftUI
import WindowryKit
import WindowryMac

struct GeneralSettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @Binding var showResetScreenRecording: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: UISpace.group) {
            startupCard
            permissionsCard
            SettingsTransfer(preferences: preferences)
        }
    }

    // MARK: General

    private var startupCard: some View {
        SettingsCard(title: "Startup") {
            launchRow
        }
    }

    private var launchRow: some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            HStack(spacing: UISpace.row) {
                Image(systemName: "power")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(launchAtLogin.isEnabled ? Color.accentColor : Color.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    Text("Launch Windowry at login").font(WindowryDesign.heading)
                    Text("Start quietly in the menu bar when you log in · \(launchAtLogin.status.title)")
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(Color.settingsDetail)
                }
                Spacer(minLength: 0)
                Toggle("Launch Windowry at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { newValue in _ = launchAtLogin.setEnabled(newValue) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel("Launch Windowry at login")
            }
            if launchAtLogin.status == .needsUpdate {
                Text("The login item points to an older app location. Switch it off and on again to update it.")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.primary)
                Button("Open Login Items Settings") { launchAtLogin.openLoginItemsSettings() }
                    .controlSize(.small)
            }
            if let error = launchAtLogin.lastError {
                Text(error)
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Login Items Settings") { launchAtLogin.openLoginItemsSettings() }
                    .controlSize(.small)
            }
        }
    }

    // MARK: Permissions

    private var permissionsCard: some View {
        SettingsCard(title: "Permissions") {
            accessibilityPermission
            Divider()
            screenRecordingPermission
            if !permissions.accessibilityTrusted || !permissions.screenRecordingTrusted {
                Divider()
                HStack(spacing: UISpace.related) {
                    Text(Bundle.main.bundleURL.path)
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(Color.settingsDetail)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Bundle.main.bundleURL.path)
                    Spacer(minLength: 0)
                    Button("Reveal Running App") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var accessibilityPermission: some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            HStack(spacing: UISpace.row) {
                Image(systemName: permissions.accessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(permissions.accessibilityTrusted ? Color.green : Color.orange)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    HStack(spacing: UISpace.related) {
                        Text("Accessibility").font(WindowryDesign.heading)
                        SettingsInfoButton(label: "About Accessibility access", help: "Why Windowry needs Accessibility") {
                            Text("Accessibility").font(WindowryDesign.heading)
                            Text(
                                "Windowry reads window positions and moves, resizes or focuses windows only when you ask. "
                                    + "Everything happens locally on your Mac."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                            Text(
                                "If System Settings already shows Windowry enabled after an update, the grant may belong to an older build. "
                                    + "Reset Permission removes the stale record so macOS can prompt again."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(permissions.accessibilityTrusted ? "Granted" : "Unavailable to this copy — required")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(permissions.accessibilityTrusted ? Color.secondary : Color.primary)
                }
                Spacer(minLength: 0)
                if !permissions.accessibilityTrusted {
                    Button("Request Access") { permissions.requestAccessibility() }
                        .buttonStyle(.borderedProminent)
                }
            }
            Text("Used to read window geometry and to move, resize and focus windows locally.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
            if !permissions.accessibilityTrusted {
                Text(
                    "Already enabled? Quit and reopen this copy. If access is still unavailable after an update, remove the old entry and add this app again."
                )
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
            }
            ActionRow {
                Button("Open System Settings") { permissions.openAccessibilitySettings() }
                Button("Refresh") { permissions.refresh() }.accessibilityLabel("Refresh Accessibility status")
                if !permissions.accessibilityTrusted {
                    ResetAccessibilityButton(permissions: permissions)
                }
            }
            .controlSize(.small)
        }
    }

    private var screenRecordingPermission: some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            HStack(spacing: UISpace.row) {
                Image(systemName: permissions.screenRecordingTrusted ? "checkmark.circle.fill" : "circle.dashed")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(permissions.screenRecordingTrusted ? Color.green : Color.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    HStack(spacing: UISpace.related) {
                        Text("Screen Recording").font(WindowryDesign.heading)
                        SettingsInfoButton(label: "About Screen Recording access", help: "What live thumbnails use") {
                            Text("Screen Recording").font(WindowryDesign.heading)
                            Text(
                                "Used only to capture live thumbnails for Snap Suggestions, Window Switcher and Dock Preview on this Mac. "
                                    + "Thumbnails stay in memory and are never saved or uploaded."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                            Text(
                                "Windowry remains fully usable without this permission: cards fall back to app icons and titles. "
                                    + "If macOS asks, quit and reopen Windowry after granting."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(permissions.screenRecordingTrusted ? "Granted" : "Unavailable to this copy — optional")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(Color.settingsDetail)
                }
                Spacer(minLength: 0)
                if !permissions.screenRecordingTrusted {
                    Button(permissions.checkingScreenRecording ? "Checking…" : "Check Access…") { permissions.requestScreenRecording() }
                        .disabled(permissions.checkingScreenRecording)
                        .buttonStyle(.borderedProminent)
                }
            }
            Text(permissions.screenRecordingTrusted
                ? "Used for window thumbnails in Snap Suggestions, Window Switcher and Dock Preview."
                : permissions
                .screenRecordingIssue ??
                "Check Access asks macOS for permission to show previews. It checks for available windows without taking a screenshot.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
            ActionRow {
                Button("Open Screen Recording Settings") { permissions.openScreenRecordingSettings() }
                Button("Refresh") { permissions.refresh() }.accessibilityLabel("Refresh Screen Recording status")
                if !permissions.screenRecordingTrusted {
                    Button("Reset Permission…") { showResetScreenRecording = true }
                        .accessibilityLabel("Reset Screen Recording permission")
                        .disabled(permissions.checkingScreenRecording)
                }
            }
            .controlSize(.small)
            .alert("Reset Screen Recording permission?", isPresented: $showResetScreenRecording) {
                Button("Cancel", role: .cancel) {}
                Button("Reset and Request Access", role: .destructive) { permissions.resetAndRequestScreenRecording() }
            } message: {
                Text("Use this if macOS shows access is on but previews still don’t work after reopening Windowry. "
                    + "This clears only Windowry’s Screen Recording permission and asks again. Accessibility stays unchanged.")
            }
        }
    }
}

struct ResetAccessibilityButton: View {
    @ObservedObject var permissions: PermissionsManager
    @State private var showResetAccessibility = false

    var body: some View {
        VStack(alignment: .leading) {
            Button("Reset Permission…") { showResetAccessibility = true }
                .accessibilityLabel("Reset Accessibility permission")
                .alert("Reset Accessibility permission?", isPresented: $showResetAccessibility) {
                    Button("Cancel", role: .cancel) {}
                    Button("Reset and Request Access", role: .destructive) { permissions.resetAndRequestAccessibility() }
                } message: {
                    Text("This clears Windowry’s Accessibility entry and requests access again. Screen Recording stays unchanged.")
                }
                .disabled(permissions.resettingAccessibility)
            if let issue = permissions.accessibilityIssue {
                Text(issue).font(WindowryDesign.detail).foregroundStyle(Color.settingsDetail)
            }
        }
    }
}
