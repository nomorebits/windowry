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

@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var selectedSection: SettingsView.SettingsSection = .general
}

/// Sidebar-driven settings window. Each feature gets a stable section with its own scroll.
struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var coordinator: WindowryCoordinator
    @ObservedObject var macOSTiling: MacOSTilingManager
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @StateObject private var shortcutRecorder = ShortcutRecorderModel()
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject var navigation: SettingsNavigation
    @State private var hoveredSection: SettingsSection?
    @State private var exclusions = ExclusionEditorState()
    @State private var showResetScreenRecording = false
    @State private var showResetShortcuts = false
    @State private var layouts = LayoutEditorState()
    @State private var copiedVersionInfo = false

    enum SettingsSection: String, CaseIterable, Identifiable {
        case general, windows, switcher, dock, layouts, shortcuts, about

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "General"
            case .windows: return "Windows"
            case .switcher: return "Switcher"
            case .dock: return "Dock"
            case .layouts: return "Layouts"
            case .shortcuts: return "Shortcuts"
            case .about: return "About"
            }
        }

        var subtitle: String {
            switch self {
            case .general: return "Startup and permissions."
            case .windows: return "How windows are arranged, spaced and snapped."
            case .switcher: return "Switch between open windows by sight."
            case .dock: return "Hover previews and Dock click behaviour."
            case .layouts: return "Save and restore arrangements as local recipes."
            case .shortcuts: return "System-wide keyboard shortcuts for Windowry commands."
            case .about: return "Version, updates and project links."
            }
        }

        var symbolName: String {
            switch self {
            case .general: return "gearshape"
            case .windows: return "macwindow"
            case .switcher: return "rectangle.stack"
            case .dock: return "dock.rectangle"
            case .layouts: return "square.grid.2x2"
            case .shortcuts: return "keyboard"
            case .about: return "info.circle"
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if reduceTransparency || contrast == .increased {
                sidebar
                    .padding(UISpace.related)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .overlay(alignment: .trailing) { Divider() }
            } else {
                sidebar
                    .glassEffect(.regular, in: .rect(cornerRadius: WindowryDesign.panelRadius + UISpace.related))
                    .padding(UISpace.related)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.72))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: UISpace.group) {
                    sectionHeader
                    detailContent
                }
                .padding(.horizontal, UISpace.page)
                .padding(.vertical, UISpace.section)
                .frame(maxWidth: WindowryDesign.detailWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .id(navigation.selectedSection)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        }
        .frame(minWidth: WindowryDesign.settingsMinimum.width, minHeight: WindowryDesign.settingsMinimum.height)
        .onAppear {
            macOSTiling.refresh()
            launchAtLogin.refresh()
            let titles = Dictionary(uniqueKeysWithValues: coordinator.layoutRecipes.map { ($0.id, $0.name) })
            shortcutRecorder.attach(preferences: preferences, recipeTitles: titles)
            shortcutRecorder.onRecordingChanged = { [weak coordinator] recording in
                coordinator?.setShortcutRecording(recording)
            }
        }
        .onReceive(coordinator.$layoutRecipes) { recipes in
            shortcutRecorder.updateRecipeTitles(Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0.name) }))
        }
        .onChange(of: navigation.selectedSection) { _, newValue in
            // Leaving the Shortcuts section must never leave global hotkeys suspended.
            if newValue != .shortcuts { shortcutRecorder.cancelAll() }
        }
        .onChange(of: layouts.newLayoutName) { _, newValue in
            // When overwriting an existing recipe, mirror its launch preference before the user saves.
            guard let name = LayoutRecipeName.normalized(newValue),
                  let existing = coordinator.layoutRecipes.first(where: { LayoutRecipeName.matches($0.name, name) })
            else { return }
            layouts.newLayoutOpensApps = existing.launchMissingApps
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if shortcutRecorder.recordingTarget != nil { shortcutRecorder.cancelRecording() }
        }
        .onDisappear {
            shortcutRecorder.cancelAll()
        }
        .alert("Reset all shortcuts?", isPresented: $showResetShortcuts) {
            Button("Reset All", role: .destructive) { shortcutRecorder.resetAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Built-in shortcuts return to their defaults. Any recipe shortcuts are removed.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            macOSTiling.refresh()
            launchAtLogin.refresh()
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: UISpace.row) {
                Image(nsImage: windowryAppIcon())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    Text("Windowry")
                        .font(WindowryDesign.brand)
                    Text("Version \(WindowryBuild.version)")
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(Color.settingsDetail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, UISpace.group)
            .padding(.top, UISpace.group)
            .padding(.bottom, UISpace.group)

            VStack(spacing: UISpace.tight) {
                ForEach(SettingsSection.allCases) { section in
                    sidebarButton(section)
                }
            }
            .padding(.horizontal, UISpace.related)

            Spacer(minLength: UISpace.group)
        }
        .frame(width: WindowryDesign.sidebarWidth - 2 * UISpace.related)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func sidebarButton(_ section: SettingsSection) -> some View {
        let isSelected = navigation.selectedSection == section
        let isHovered = hoveredSection == section
        let showsWarning = section == .general && !permissions.accessibilityTrusted
        return Button { navigation.selectedSection = section } label: {
            HStack(spacing: UISpace.related) {
                Image(systemName: section.symbolName)
                    .font(WindowryDesign.heading)
                    .frame(width: 20)
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                Text(section.title)
                    .font(.body.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(Color.primary)
                Spacer(minLength: UISpace.tight)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.bold())
                        .accessibilityHidden(true)
                }
                if showsWarning {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(WindowryDesign.heading)
                        .foregroundStyle(Color.primary)
                        .accessibilityLabel("Accessibility access needed")
                }
            }
            .padding(.horizontal, UISpace.related)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(isHovered ? 0.07 : 0))
                    .overlay {
                        if isSelected, contrast == .increased {
                            RoundedRectangle(cornerRadius: WindowryDesign.itemRadius).strokeBorder(Color.primary, lineWidth: 1)
                        }
                    }
            )
            .contentShape(RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredSection = section
            } else if hoveredSection == section {
                hoveredSection = nil
            }
        }
        .accessibilityLabel(section.title)
        .accessibilityValue(showsWarning ? "Accessibility access needed" : "")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: Section content

    private var sectionHeader: some View {
        VStack(alignment: .leading, spacing: UISpace.tight) {
            Text(navigation.selectedSection.title)
                .font(WindowryDesign.pageTitle)
                .accessibilityAddTraits(.isHeader)
            Text(navigation.selectedSection.subtitle)
                .font(WindowryDesign.detail)
                .foregroundStyle(Color.settingsDetail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch navigation.selectedSection {
        case .general:
            GeneralSettingsView(
                preferences: preferences,
                permissions: permissions,
                launchAtLogin: launchAtLogin,
                showResetScreenRecording: $showResetScreenRecording
            )
        case .windows:
            WindowsSettingsView(
                preferences: preferences,
                permissions: permissions,
                coordinator: coordinator,
                macOSTiling: macOSTiling,
                exclusions: exclusions
            )
        case .switcher:
            SwitcherSettingsView(
                preferences: preferences,
                permissions: permissions
            )
        case .dock:
            DockSettingsView(
                preferences: preferences,
                permissions: permissions
            )
        case .layouts:
            LayoutsSettingsView(
                permissions: permissions,
                coordinator: coordinator,
                layouts: layouts
            )
        case .shortcuts:
            ShortcutsSettingsView(
                preferences: preferences,
                coordinator: coordinator,
                shortcutRecorder: shortcutRecorder,
                showResetShortcuts: $showResetShortcuts
            )
        case .about:
            AboutSettingsView(
                copiedVersionInfo: $copiedVersionInfo
            )
        }
    }
}
