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

struct SwitcherSettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        VStack(spacing: UISpace.group) { switcherCard; InteractionSettings(
            options: $preferences.workspace,
            dock: false,
            style: preferences.switcherStyle
        ) }
    }

    // MARK: Window Switcher

    private var switcherCard: some View {
        SettingsCard(title: "Window Switcher") {
            WindowrySwitchRow(title: "Enable Windowry switcher", isOn: $preferences.switcherEnabled)
            if preferences.switcherEnabled {
                HStack(spacing: UISpace.related) {
                    Text("Style").font(WindowryDesign.heading)
                    SettingsInfoButton(label: "About Window Switcher shortcuts", help: "Show keys that work while the switcher is open") {
                        Text("Window Switcher").font(WindowryDesign.heading)
                        Text(preferences.workspace.switcherShortcuts)
                            .font(WindowryDesign.detail)
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("While the switcher is open: ⌘W closes, ⌘M minimizes, ⌘H hides the app and ⌘Q quits the selected app.")
                            .font(WindowryDesign.detail)
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Picker("Switcher style", selection: $preferences.switcherStyle) {
                        ForEach(SwitcherStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(minWidth: 228, maxWidth: 336)
                }
                Text(preferences.switcherStyle.instructions(for: preferences.workspace))
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                if !permissions.accessibilityTrusted {
                    HStack(spacing: UISpace.related) {
                        Label("Inactive until Accessibility access is granted.", systemImage: "exclamationmark.triangle")
                            .font(WindowryDesign.metadata)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: UISpace.related)
                        Button("Open Settings…") { permissions.openAccessibilitySettings() }
                            .controlSize(.small)
                    }
                } else if !permissions.screenRecordingTrusted {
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
            } else {
                Text("macOS handles both shortcuts. Other Windowry shortcuts stay active.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
            }
        }
    }
}
