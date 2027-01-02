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

struct DockSettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        VStack(spacing: UISpace.group) { dockPreviewCard; InteractionSettings(options: $preferences.workspace, dock: true) }
    }

    // MARK: Dock Preview

    private var dockPreviewCard: some View {
        SettingsCard(title: "Dock Preview") {
            HStack(spacing: UISpace.row) {
                Image(systemName: "dock.rectangle")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(preferences.dockPreviewEnabled ? Color.accentColor : Color.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    HStack(spacing: UISpace.related) {
                        Text("Hover previews").font(WindowryDesign.heading)
                        SettingsInfoButton(label: "About Dock Preview", help: "What hover previews and card actions can do") {
                            Text("Dock Preview").font(WindowryDesign.heading)
                            Text(
                                "Hover a Dock icon to see its windows as cards. Click a card to bring that window forward — "
                                    + "even across Spaces. Use the card buttons to minimize or close, or right-click a card for "
                                    + "Maximize / Restore, Enter Full Screen, Hide App and Quit App."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                            Text("Esc or a click elsewhere dismisses the preview.")
                                .font(WindowryDesign.detail)
                                .foregroundStyle(Color.settingsDetail)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("Hover a Dock icon to see its windows.")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(Color.settingsDetail)
                }
                Spacer(minLength: 0)
                Toggle("Dock hover previews", isOn: $preferences.dockPreviewEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("Dock hover previews")
            }
            if !permissions.accessibilityTrusted {
                HStack(spacing: UISpace.related) {
                    Label("Dock Preview needs Accessibility access to read Dock icons and focus windows.", systemImage: "exclamationmark.triangle")
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: UISpace.related)
                    Button("Open Settings…") { permissions.openAccessibilitySettings() }
                        .controlSize(.small)
                }
            } else if preferences.dockPreviewEnabled, !permissions.screenRecordingTrusted {
                HStack(spacing: UISpace.related) {
                    Label("Optional live thumbnails are off — showing app icons and titles.", systemImage: "photo.on.rectangle")
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(Color.settingsDetail)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: UISpace.related)
                    Button("Enable…") { permissions.requestScreenRecording() }
                        .controlSize(.small)
                        .help("Ask macOS for Screen Recording to show live window thumbnails")
                }
            }

            Divider()
            HStack(spacing: UISpace.related) {
                Text("Preview size").font(WindowryDesign.heading)
                Spacer(minLength: 0)
                Picker("Preview size", selection: $preferences.dockPreviewSize) {
                    ForEach(DockPreviewSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(minWidth: 208, maxWidth: 264)
                .disabled(!preferences.dockPreviewEnabled)
            }
            HStack(spacing: UISpace.related) {
                Text("Only show previews for apps with multiple windows")
                Spacer(minLength: 0)
                Toggle("Only show previews for apps with multiple windows", isOn: $preferences.dockPreviewOnlyMultiWindow)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!preferences.dockPreviewEnabled)
            }

            Divider()
            HStack(spacing: UISpace.related) {
                Text("Click Dock icon").font(WindowryDesign.heading)
                SettingsInfoButton(label: "About Dock click behaviour", help: "How clicking a Dock icon is handled") {
                    Text("Clicking a Dock icon").font(WindowryDesign.heading)
                    Text(
                        "Choose what a plain click on a running app’s Dock icon does. "
                            + "Modifier-clicks (⌘, ⌥, ⌃, ⇧) always keep macOS’s normal meaning, and the Dock’s own "
                            + "right-click menu is never intercepted."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Picker("Click Dock icon", selection: $preferences.dockClickAction) {
                    ForEach(DockClickAction.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(minWidth: 224, maxWidth: 288)
            }
            Text(preferences.dockClickAction.summary)
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
