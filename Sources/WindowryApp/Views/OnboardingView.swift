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

@MainActor func windowryAppIcon() -> NSImage {
    NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
}

struct WindowrySwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: UISpace.related) {
            Text(title).font(.body.weight(.medium))
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

/// Four-step setup: welcome and accessibility → windows → switching and previews → login.
/// Advanced tools are left in Settings; this is the everyday configuration worth doing once.
struct OnboardingView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    let applyMode: (Preferences.ManagementMode) -> Void
    let onFinish: () -> Void
    private let stepCount = 4
    @State private var step = 0
    @State private var selectedMode: Preferences.ManagementMode?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                switch step {
                case 0: welcome
                case 1: windowsStep
                case 2: previewsStep
                default: loginStep
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(step)
            footer
        }
        .padding(UISpace.page)
        .frame(width: WindowryDesign.setupSize.width, height: WindowryDesign.setupSize.height, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: preferences.mode) { _, newValue in
            // If the mode is changed elsewhere (Settings, menu, CLI) while the guide is open,
            // keep the draft in sync; choosing a draft here never writes the preference itself.
            selectedMode = newValue
        }
    }

    // MARK: Layout

    private var header: some View {
        VStack(alignment: .leading, spacing: UISpace.row) {
            HStack(spacing: UISpace.related) {
                Image(nsImage: windowryAppIcon())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                Text("Set up Windowry")
                    .font(WindowryDesign.heading)
                Spacer(minLength: 0)
                Text("Step \(step + 1) of \(stepCount)")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(Color.settingsDetail)
            }
            HStack(spacing: UISpace.related) {
                ForEach(0 ..< stepCount, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? Color.accentColor : Color.primary.opacity(0.11))
                        .frame(height: 4)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.bottom, UISpace.group)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: UISpace.group) {
            stepTitle("Welcome to Windowry",
                      "Snap windows to the edges of your screen, tile them automatically or switch by title.")

            HStack(alignment: .top, spacing: UISpace.row) {
                highlight("wifi.slash", "Local first", "Core features work offline.")
                highlight("eye.slash", "Private", "No tracking or silent uploads.")
                highlight("shippingbox", "Open source", "Free, with every feature included.")
            }

            VStack(alignment: .leading, spacing: UISpace.row) {
                Label("Windowry uses macOS Accessibility to read and arrange other apps’ windows.",
                      systemImage: "lock.shield")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: UISpace.related) {
                    Image(systemName: permissions.accessibilityTrusted ? "checkmark.circle.fill" : "shield")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(permissions.accessibilityTrusted ? Color.green : Color.accentColor)
                    Text(permissions.accessibilityTrusted ? "Accessibility is already enabled." : "Waiting for Accessibility access.")
                        .font(WindowryDesign.detail)
                    Spacer(minLength: 0)
                    if !permissions.accessibilityTrusted {
                        Button("Request Access") { permissions.requestAccessibility() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
                if !permissions.accessibilityTrusted {
                    ActionRow {
                        Button("System Settings") { permissions.openAccessibilitySettings() }.controlSize(.small)
                        Button("Refresh") { permissions.refresh() }.controlSize(.small)
                        ResetAccessibilityButton(permissions: permissions).controlSize(.small)
                    }
                    Text("Already enabled? Quit and reopen Windowry. You can also finish setup and check Settings → General.")
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(Color.settingsDetail)
                }
            }
            .padding(UISpace.group)
            .background(SettingsSurface())
        }
    }

    private func highlight(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            Image(systemName: symbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: UISpace.tight) {
                Text(title).font(WindowryDesign.heading)
                Text(detail)
                    .font(WindowryDesign.detail)
                    .lineLimit(2, reservesSpace: true)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(UISpace.row)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(SettingsSurface())
    }

    private var windowsStep: some View {
        VStack(alignment: .leading, spacing: UISpace.group) {
            stepTitle("How should windows behave?", "Your arrangement takes effect when you finish setup.")

            WindowArrangementPicker(selection: modeBinding, appliesOnFinish: true)
                .padding(UISpace.group)
                .background(SettingsSurface())

            VStack(spacing: UISpace.row) {
                WindowrySwitchRow(title: "Drag windows to edges to snap", isOn: $preferences.dragToEdgeSnapEnabled)
                    .disabled(draftMode == .off)
                if draftMode == .snap {
                    Divider()
                    WindowrySwitchRow(title: "Show Snap Suggestions after snapping a window", isOn: $preferences.snapSuggestionsEnabled)
                }
            }
            .padding(UISpace.group)
            .background(SettingsSurface())

            Text(arrangementHint)
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
        }
    }

    private var arrangementHint: String {
        switch draftMode {
        case .snap: "By default, ⌃⌥← and ⌃⌥→ snap to halves. ⌃⌥F fills the screen."
        case .flow: "Auto Flow uses ⇧⌘T to float a window and ⇧⌘R to balance tiles. Change these in Settings → Shortcuts."
        case .off: "You can turn snapping or tiling back on from the menu bar."
        }
    }

    private var previewsStep: some View {
        VStack(alignment: .leading, spacing: UISpace.group) {
            stepTitle("Switching and previews", "Choose how to find and preview your windows.")

            VStack(alignment: .leading, spacing: UISpace.related) {
                WindowrySwitchRow(title: "Use Windowry’s Window Switcher", isOn: $preferences.switcherEnabled)
                Picker("Switcher style", selection: $preferences.switcherStyle) {
                    ForEach(SwitcherStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Switcher style")
                .pickerStyle(.segmented)
                .disabled(!preferences.switcherEnabled)
                Text(preferences.switcherEnabled ? preferences.switcherStyle
                    .instructions(for: preferences.workspace) : "Windowry’s switching shortcuts are off.")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(Color.settingsDetail)
                Divider()
                WindowrySwitchRow(title: "Show Dock Preview when hovering over an app", isOn: $preferences.dockPreviewEnabled)
            }
            .padding(UISpace.group)
            .background(SettingsSurface())

            screenRecordingSection
        }
        .onAppear { permissions.refresh() }
    }

    private var screenRecordingSection: some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            HStack(spacing: UISpace.related) {
                Label("Screen Recording", systemImage: "rectangle.on.rectangle")
                    .font(WindowryDesign.heading)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if permissions.screenRecordingTrusted {
                    Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Text("Optional").foregroundStyle(Color.settingsDetail)
                }
            }
            Text("Screen Recording lets Snap Suggestions, Window Switcher and Dock Preview show live window thumbnails. Images stay on your Mac.")
                .fixedSize(horizontal: false, vertical: true)
            if !permissions.screenRecordingTrusted {
                Text(permissions.screenRecordingIssue ?? "Prefer app icons instead? Choose Continue without granting access.")
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                ActionRow {
                    Button(permissions.checkingScreenRecording ? "Checking…" : "Request Screen Recording…") {
                        permissions.requestScreenRecording()
                    }
                    .disabled(permissions.checkingScreenRecording)
                    Button("System Settings") { permissions.openScreenRecordingSettings() }
                    Button("Refresh") { permissions.refresh() }.accessibilityLabel("Refresh Screen Recording status")
                }
                .controlSize(.small)
            }
        }
        .font(WindowryDesign.detail)
        .padding(UISpace.group)
        .background(SettingsSurface())
    }

    private var loginStep: some View {
        VStack(alignment: .leading, spacing: UISpace.group) {
            stepTitle("When should Windowry start?", "Choose whether Windowry opens automatically when you log in to your Mac.")

            VStack(alignment: .leading, spacing: UISpace.related) {
                WindowrySwitchRow(title: "Start Windowry at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))
                Text(launchAtLogin.isEnabled
                    ? "Windowry will start quietly in the menu bar."
                    : "Open Windowry from Applications whenever you need it.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                if let error = launchAtLogin.lastError {
                    Text(error).font(WindowryDesign.detail).foregroundStyle(.red)
                }
            }
            .padding(UISpace.group)
            .background(SettingsSurface())

            Text("You can change this later in Windowry → Settings → General.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
        }
        .onAppear { launchAtLogin.refresh() }
    }

    private var draftMode: Preferences.ManagementMode {
        selectedMode ?? preferences.mode
    }

    private var modeBinding: Binding<Preferences.ManagementMode> {
        Binding(get: { draftMode }, set: { selectedMode = $0 })
    }

    private func stepTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            Text(title).font(WindowryDesign.pageTitle)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(WindowryDesign.detail)
                .foregroundStyle(Color.settingsDetail)
        }
    }

    private var footer: some View {
        VStack(spacing: UISpace.row) {
            Divider()
            HStack(spacing: UISpace.related) {
                Spacer(minLength: 0)
                if step > 0 {
                    Button("Back") { step -= 1 }
                }
                Button(step == stepCount - 1 ? "Finish Setup" : "Continue") {
                    if step < stepCount - 1 {
                        step += 1
                    } else {
                        applyMode(draftMode)
                        onFinish()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.top, UISpace.row)
    }
}
