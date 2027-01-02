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

struct AboutSettingsView: View {
    @Binding var copiedVersionInfo: Bool

    var body: some View {
        aboutSection
    }

    // MARK: About

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: UISpace.group) {
            SettingsCard(title: "Application") {
                HStack(spacing: UISpace.row) {
                    Image(nsImage: windowryAppIcon())
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: UISpace.tight) {
                        Text("Windowry")
                            .font(WindowryDesign.brand)
                        Text("Version \(WindowryBuild.version)")
                            .foregroundStyle(Color.settingsDetail)
                    }
                    Spacer(minLength: 0)
                    Button(copiedVersionInfo ? "Copied" : "Copy Version Info") {
                        copyVersionInfo()
                    }
                    .help("Copies the app version, build and macOS version for a bug report.")
                }
                Text("Windowry is a free, open-source window manager for macOS. It runs locally, with no accounts or telemetry.")
                    .font(WindowryDesign.detail)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: UISpace.group) {
                    Label("macOS 26+", systemImage: "desktopcomputer")
                    Label("Universal", systemImage: "cpu")
                    Label("GPL-3.0-or-later", systemImage: "scalemass")
                }
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
                Divider()
                HStack(spacing: UISpace.row) {
                    Button("Check for Releases…") {
                        NSWorkspace.shared.open(WindowryProject.releasesURL)
                    }
                    Text("Opens GitHub in your browser. Windowry doesn’t check for updates in the background.")
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(Color.settingsDetail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            SettingsCard(title: "Project links") {
                projectLink("Windowry Website", symbol: "globe", url: WindowryProject.websiteURL)
                Divider()
                projectLink("Project on GitHub", symbol: "chevron.left.forwardslash.chevron.right", url: WindowryProject.repositoryURL)
                Divider()
                projectLink("Report an Issue", symbol: "exclamationmark.bubble", url: WindowryProject.issuesURL)
                Divider()
                projectLink("Privacy Policy", symbol: "hand.raised", url: WindowryProject.privacyURL)
            }
            SettingsCard(title: "Support Windowry") {
                HStack(spacing: UISpace.row) {
                    Text("If Windowry makes your day easier, you can help fund its development with a tip.")
                        .font(WindowryDesign.detail)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Link(destination: WindowryProject.buyMeACoffeeURL) {
                        Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("Open nomorebits on Buy Me a Coffee in your default browser.")
                }
            }
        }
    }

    private func projectLink(_ title: String, symbol: String, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: UISpace.related) {
                Label(title, systemImage: symbol)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(WindowryDesign.metadata)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: WindowryDesign.target)
            .contentShape(Rectangle())
        }
        .help("Open \(title) in your default browser.")
    }

    private func copyVersionInfo() {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let info = "Windowry \(WindowryBuild.version) (build \(WindowryBuild.build)) | macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(info, forType: .string)
        copiedVersionInfo = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            copiedVersionInfo = false
        }
    }
}
