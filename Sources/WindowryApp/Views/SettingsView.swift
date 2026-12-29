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
    @State private var selectedSection: SettingsSection = .general
    @State private var hoveredSection: SettingsSection?
    @State private var exclusionEditorOpen = false
    @State private var editingExclusionID: UUID?
    @State private var exclusionAppID = ""
    @State private var exclusionAppName = "Any App"
    @State private var exclusionPattern = ""
    @State private var exclusionError: String?
    @State private var showResetScreenRecording = false
    @State private var showResetShortcuts = false
    @State private var newLayoutName = ""
    @State private var newLayoutOpensApps = false
    @State private var layoutMessage: String?
    @State private var pendingReplaceLayout: String?
    @State private var deleteRecipeID: UUID?
    @State private var renameRecipeID: UUID?
    @State private var renameText = ""
    @State private var copiedVersionInfo = false

    private enum SettingsSection: String, CaseIterable, Identifiable {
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
            .id(selectedSection)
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
        .onChange(of: selectedSection) { _, newValue in
            // Leaving the Shortcuts section must never leave global hotkeys suspended.
            if newValue != .shortcuts { shortcutRecorder.cancelAll() }
        }
        .onChange(of: newLayoutName) { _, newValue in
            // When overwriting an existing recipe, mirror its launch preference before the user saves.
            guard let name = LayoutRecipeName.normalized(newValue),
                  let existing = coordinator.layoutRecipes.first(where: { LayoutRecipeName.matches($0.name, name) })
            else { return }
            newLayoutOpensApps = existing.launchMissingApps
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
                        .foregroundStyle(.secondary)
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
        let isSelected = selectedSection == section
        let isHovered = hoveredSection == section
        let showsWarning = section == .general && !permissions.accessibilityTrusted
        return Button { selectedSection = section } label: {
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
            Text(selectedSection.title)
                .font(WindowryDesign.pageTitle)
                .accessibilityAddTraits(.isHeader)
            Text(selectedSection.subtitle)
                .font(WindowryDesign.detail)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedSection {
        case .general:
            VStack(alignment: .leading, spacing: UISpace.group) {
                startupCard
                permissionsCard
                SettingsTransfer(preferences: preferences)
            }
        case .windows:
            VStack(alignment: .leading, spacing: UISpace.group) {
                arrangementCard
                if preferences.mode == .off {
                    pausedNoteCard
                } else {
                    spacingSnappingCard
                    positioningCard
                }
                macOSTilingCard
                exclusionsCard
                WorkspaceSettings(preferences: preferences, coordinator: coordinator)
            }
        case .switcher:
            VStack(spacing: UISpace.group) { switcherCard; InteractionSettings(options: $preferences.workspace, dock: false) }
        case .dock:
            VStack(spacing: UISpace.group) { dockPreviewCard; InteractionSettings(options: $preferences.workspace, dock: true) }
        case .layouts:
            layoutsCard
        case .shortcuts:
            shortcutsCard
        case .about:
            aboutSection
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
                        .foregroundStyle(.secondary)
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

    // MARK: Windows

    private func gapRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: UISpace.tight) {
            HStack(spacing: UISpace.related) {
                Text(title)
                Spacer(minLength: 0)
                Text("\(Int(value.wrappedValue)) pt")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 1)
                .accessibilityLabel(title)
                .accessibilityValue("\(Int(value.wrappedValue)) points")
                .accessibilityHint(hint)
            Text(hint).font(WindowryDesign.metadata).foregroundStyle(.secondary)
        }
    }

    private var modeBinding: Binding<Preferences.ManagementMode> {
        Binding(get: { preferences.mode }, set: { coordinator.setMode($0) })
    }

    private var arrangementCard: some View {
        SettingsCard(title: "Mode") {
            WindowArrangementPicker(selection: modeBinding)

            if preferences.mode == .flow {
                Divider()
                HStack(spacing: UISpace.related) {
                    Image(systemName: "rectangle.split.3x3")
                        .foregroundStyle(Color.accentColor)
                    Text(permissions.accessibilityTrusted
                        ? "Auto Flow is managing \(coordinator.managedFlowWindowCount) window\(coordinator.managedFlowWindowCount == 1 ? "" : "s") "
                        + "in neat, non-overlapping tiles."
                        : "Grant Accessibility access to let Auto Flow arrange windows.")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(.secondary)
                }
            } else if preferences.mode == .snap, !permissions.accessibilityTrusted {
                Divider()
                Label("Accessibility access is needed before Windowry can move windows.", systemImage: "exclamationmark.triangle")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.primary)
            }
        }
    }

    private var pausedNoteCard: some View {
        SettingsCard(title: "Spacing & Snapping") {
            Label("Turn on Snap Assist or Auto Flow to adjust spacing and drag snapping.", systemImage: "pause.circle")
                .font(WindowryDesign.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var spacingPresets: some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            Text("Window spacing").font(WindowryDesign.heading)
            HStack(spacing: UISpace.related) {
                spacingPreset("Flush", gap: 0, margin: 0)
                spacingPreset("Compact", gap: 8, margin: 4)
                spacingPreset("Balanced", gap: 12, margin: 12)
                spacingPreset("Roomy", gap: 16, margin: 24)
            }
            Text("Displays with custom spacing use their own values.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func spacingPreset(_ name: String, gap: Double, margin: Double) -> some View {
        let selected = preferences.innerGap == gap && preferences.outerGap == margin
        return Button {
            preferences.setSpacing(gap: gap, margin: margin)
        } label: {
            Label(name, systemImage: selected ? "checkmark.circle.fill" : "circle")
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("\(Int(gap)) point inner gap and \(Int(margin)) point outer margin")
    }

    private var spacingPreview: some View {
        let shape = RoundedRectangle(cornerRadius: WindowryDesign.itemRadius)
        return HStack(spacing: preferences.innerGap / 2) {
            ForEach(0 ..< 2) { _ in
                RoundedRectangle(cornerRadius: UISpace.tight)
                    .fill(Color.accentColor.opacity(0.25))
                    .overlay {
                        RoundedRectangle(cornerRadius: UISpace.tight)
                            .strokeBorder(Color.accentColor.opacity(0.55))
                    }
            }
        }
        .padding(preferences.outerGap / 2)
        .frame(width: 144, height: 76)
        .background(.primary.opacity(0.06), in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.15)))
        .accessibilityHidden(true)
    }

    private var spacingSnappingCard: some View {
        SettingsCard(title: "Spacing & Snapping") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: UISpace.group) {
                    spacingPresets
                    spacingPreview
                }
                VStack(alignment: .leading, spacing: UISpace.row) {
                    spacingPresets
                    spacingPreview
                }
            }
            gapRow(title: "Inner gap", value: $preferences.innerGap, range: 0 ... 24,
                   hint: "Space between adjacent windows in a layout.")
            gapRow(title: "Outer margin", value: $preferences.outerGap, range: 0 ... 48,
                   hint: "Breathing room around tiled and snapped windows.")
            Divider()
            WindowrySwitchRow(title: "Snap windows dragged to screen edges", isOn: $preferences.dragToEdgeSnapEnabled)
            Text(
                "Drag to a screen edge for halves, a corner for quarters, or the menu bar to fill. Hold Option near the top or bottom edge for eighths. A preview shows the target before you release."
            )
            .font(WindowryDesign.metadata)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            if preferences.mode == .snap {
                Divider()
                WindowrySwitchRow(title: "Show snap suggestions", isOn: $preferences.snapSuggestionsEnabled)
                Text("After snapping, choose another window to fill the next open space. Press Esc to dismiss.")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if preferences.snapSuggestionsEnabled {
                    VStack(alignment: .leading, spacing: UISpace.related) {
                        Toggle("Include minimized windows", isOn: $preferences.suggestMinimizedWindows)
                        Toggle("Suggest windows from other displays", isOn: $preferences.suggestOtherDisplays)
                        Toggle("Continue suggesting until the layout is filled", isOn: $preferences.continueSnapSuggestions)
                    }
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    private var positioningCard: some View {
        SettingsCard(title: "Window Positioning") {
            Picker("Mouse modifier", selection: $preferences.windowModifier) {
                ForEach(WindowModifier.allCases) { Text($0.title).tag($0) }
            }
            Text("Hold the modifier and drag anywhere in a floating window to move it. Right-drag to resize from the nearest corner.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if coordinator.modifierUnavailable {
                Text("Mouse controls are unavailable. Check Accessibility in General, then turn the mouse modifier off and back on.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.red)
            }
            Divider()
            Picker("Floating window boundaries", selection: $preferences.windowBoundary) {
                ForEach(WindowBoundary.allCases) { Text($0.title).tag($0) }
            }
            Text("Applies when you finish dragging a floating window. Snapped windows always stay within the available display area when possible.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if preferences.mode == .snap {
                WindowrySwitchRow(title: "Center newly opened windows", isOn: $preferences.centerNewWindows)
            }
            Divider()
            Stepper("Minimum width · \(Int(preferences.minimumWidth)) pt", value: $preferences.minimumWidth, in: 120 ... 1600, step: 10)
            Stepper("Minimum height · \(Int(preferences.minimumHeight)) pt", value: $preferences.minimumHeight, in: 80 ... 1200, step: 10)
            Text("Windowry uses these limits when resizing. Apps may require more space. Neighbouring windows keep their sizes.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Reset Minimum Sizes") {
                preferences.minimumWidth = 200
                preferences.minimumHeight = 140
            }
            .controlSize(.small)
            .disabled(preferences.minimumWidth == 200 && preferences.minimumHeight == 140)
        }
    }

    // MARK: Exclusions

    private var exclusionApps: [(id: String, name: String)] {
        var seen = Set<String>()
        var result: [(id: String, name: String)] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, !id.isEmpty, seen.insert(id).inserted else { continue }
            result.append((id, app.localizedName ?? id))
        }
        result.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return result
    }

    private var exclusionDraft: ExclusionRule {
        let existing = editingExclusionID.flatMap { id in preferences.exclusionRules.first(where: { $0.id == id }) }
        return ExclusionRule(id: editingExclusionID ?? UUID(), enabled: existing?.enabled ?? true,
                             bundleIdentifier: exclusionAppID.isEmpty ? nil : exclusionAppID,
                             appName: exclusionAppID.isEmpty ? "Any App" : exclusionAppName,
                             titlePattern: exclusionPattern, createdAt: existing?.createdAt ?? Date())
    }

    private var exclusionsCard: some View {
        SettingsCard(title: "Exclusions") {
            Text(
                "Windows matched by these rules are ignored by Auto Flow, snapping and layout recipes. "
                    + "Changes apply immediately."
            )
            .font(WindowryDesign.metadata)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if preferences.exclusionRules.isEmpty {
                Text("No exclusion rules yet. Helper windows, inspectors or picture-in-picture windows can be ignored by app or by title pattern.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Divider()
                VStack(alignment: .leading, spacing: UISpace.related) {
                    ForEach(preferences.exclusionRules) { rule in
                        exclusionRuleRow(rule)
                    }
                }
            }

            Toggle("Also hide excluded windows in Window Switcher and Dock Preview", isOn: $preferences.hideExcludedFromOverviews)
                .toggleStyle(.switch)

            Divider()
            if exclusionEditorOpen {
                exclusionEditor
            } else {
                HStack(spacing: UISpace.related) {
                    Button("Add Rule…") { beginExclusionEditor(rule: nil) }
                    Spacer(minLength: 0)
                    Text(
                        "\(preferences.exclusionRules.filter(\.enabled).count) active rule\(preferences.exclusionRules.filter(\.enabled).count == 1 ? "" : "s")"
                    )
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func exclusionRuleRow(_ rule: ExclusionRule) -> some View {
        HStack(alignment: .center, spacing: UISpace.related) {
            Toggle("Enable rule", isOn: Binding(
                get: { rule.enabled },
                set: { newValue in setExclusionEnabled(rule.id, newValue) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            VStack(alignment: .leading, spacing: UISpace.tight) {
                Text(rule.isAnyApp ? "Any app" : rule.appName)
                    .font(WindowryDesign.heading)
                Text("\(rule.bundleIdentifier ?? "any bundle") · \(rule.normalizedTitlePattern.map { "title matches /\($0)/" } ?? "any title")")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: UISpace.related)
            Text("\(coordinator.exclusionMatchCount(for: rule)) match\(coordinator.exclusionMatchCount(for: rule) == 1 ? "" : "es")")
                .font(WindowryDesign.metadata)
                .foregroundStyle(.secondary)
            Button("Edit") { beginExclusionEditor(rule: rule) }
                .controlSize(.small)
            Button("Delete") { deleteExclusion(rule.id) }
                .controlSize(.small)
        }
    }

    private var exclusionEditor: some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            HStack(spacing: UISpace.related) {
                Picker("App", selection: $exclusionAppID) {
                    Text("Any app").tag("")
                    ForEach(exclusionApps, id: \.id) { app in
                        Text(app.name).tag(app.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .onChange(of: exclusionAppID) { _, newValue in
                    exclusionAppName = exclusionApps.first(where: { $0.id == newValue })?.name ?? "Any App"
                    exclusionError = nil
                }
                Menu("Pick from an open window…") {
                    ForEach(coordinator.exclusionSeeds()) { seed in
                        Button("\(seed.appName) — \(seed.title.isEmpty ? "(untitled)" : seed.title)") {
                            exclusionAppID = seed.bundleIdentifier
                            exclusionAppName = seed.appName
                            if !seed.title.isEmpty {
                                exclusionPattern = "^" + NSRegularExpression.escapedPattern(for: seed.title) + "$"
                            }
                        }
                    }
                }
                .controlSize(.small)
                .frame(maxWidth: 204)
            }
            TextField("Title pattern (optional regex), e.g. ^Picture-in-Picture$", text: $exclusionPattern)
                .textFieldStyle(.roundedBorder)
                .onChange(of: exclusionPattern) { _, _ in exclusionError = nil }
            if let message = WindowExclusionEngine.validate(exclusionDraft) {
                Text(message).font(WindowryDesign.metadata).foregroundStyle(.primary)
            } else {
                let count = coordinator.exclusionMatchCount(for: exclusionDraft)
                Text(
                    "Matches \(count) open window\(count == 1 ? "" : "s") right now. Leave the title pattern empty to exclude every window of the app. Case-insensitive by default; regex metacharacters are active."
                )
                .font(WindowryDesign.metadata)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let exclusionError {
                Text(exclusionError).font(WindowryDesign.metadata).foregroundStyle(.red)
            }
            HStack(spacing: UISpace.related) {
                Button(editingExclusionID == nil ? "Add Rule" : "Save Rule") { saveExclusionRule() }
                    .buttonStyle(.borderedProminent)
                    .disabled(WindowExclusionEngine.validate(exclusionDraft) != nil)
                Button("Cancel") { closeExclusionEditor() }
                Spacer(minLength: 0)
            }
            .controlSize(.small)
        }
        .padding(UISpace.related)
        .background(RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func beginExclusionEditor(rule: ExclusionRule?) {
        exclusionError = nil
        editingExclusionID = rule?.id
        exclusionAppID = rule?.bundleIdentifier ?? ""
        exclusionAppName = rule?.appName ?? "Any App"
        exclusionPattern = rule?.titlePattern ?? ""
        exclusionEditorOpen = true
    }

    private func closeExclusionEditor() {
        exclusionEditorOpen = false
        editingExclusionID = nil
        exclusionError = nil
        exclusionPattern = ""
        exclusionAppID = ""
        exclusionAppName = "Any App"
    }

    private func saveExclusionRule() {
        let draft = exclusionDraft
        if let error = WindowExclusionEngine.validate(draft) {
            exclusionError = error
            return
        }
        var rules = preferences.exclusionRules
        if let index = rules.firstIndex(where: { $0.id == draft.id }) {
            rules[index] = draft
        } else {
            rules.append(draft)
        }
        preferences.exclusionRules = rules
        closeExclusionEditor()
    }

    private func setExclusionEnabled(_ id: UUID, _ enabled: Bool) {
        var rules = preferences.exclusionRules
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].enabled = enabled
        preferences.exclusionRules = rules
    }

    private func deleteExclusion(_ id: UUID) {
        preferences.exclusionRules.removeAll { $0.id == id }
        if editingExclusionID == id { closeExclusionEditor() }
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
                        Text(
                            "\(preferences.workspace.switchKey.rawValue) + Tab opens every window · \(preferences.workspace.appKey.rawValue) + ` opens the current app’s windows."
                        )
                        .font(WindowryDesign.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        Text("While the switcher is open: ⌘W closes, ⌘M minimizes, ⌘H hides the app and ⌘Q quits the selected app.")
                            .font(WindowryDesign.detail)
                            .foregroundStyle(.secondary)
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
                Text(preferences.switcherStyle.summary)
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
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
                            .foregroundStyle(.secondary)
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
                    .foregroundStyle(.secondary)
            }
        }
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
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            Text("Esc or a click elsewhere dismisses the preview.")
                                .font(WindowryDesign.detail)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("Hover a Dock icon to see its windows.")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(.secondary)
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
                        .foregroundStyle(.secondary)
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
                    .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Layout Recipes

    private var layoutsCard: some View {
        SettingsCard(title: "Layout Recipes") {
            HStack(alignment: .top, spacing: UISpace.related) {
                Text("Save the current visible window arrangement as a local JSON recipe, then restore it when you need it.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsInfoButton(label: "About Layout Recipes", help: "How saving, applying and storing layouts works") {
                    Text("Layout Recipes").font(WindowryDesign.heading)
                    Text(
                        "Saving captures the current visible window arrangement as a local JSON file. Applying a recipe "
                            + "moves matching windows. If you enable Open missing apps, Windowry can launch apps or ask running apps to reopen a window."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Text("In Auto Flow, recipe windows become floating so the tiling engine doesn’t undo them.")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(
                        "Layouts live in ~/Library/Application Support/Windowry/Layouts — one readable file each. "
                            + "From Terminal, `windowry layout apply <name> --dry-run` previews every move."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if coordinator.layoutRecipes.isEmpty {
                Text("No saved layouts yet. Arrange your windows, name this one below and save.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Divider()
                VStack(alignment: .leading, spacing: UISpace.related) {
                    ForEach(coordinator.layoutRecipes) { recipe in
                        recipeRow(recipe)
                    }
                }
            }
            if !coordinator.layoutWarnings.isEmpty {
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    ForEach(coordinator.layoutWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(WindowryDesign.metadata)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider()
            HStack(spacing: UISpace.related) {
                TextField("New layout name", text: $newLayoutName)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 128, maxWidth: .infinity)
                    .onSubmit { requestSaveLayout() }
                    .accessibilityLabel("New layout name")
                Button("Save Current Layout") { requestSaveLayout() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!permissions.accessibilityTrusted)
                Button("Reveal Layouts Folder") { coordinator.revealLayoutsFolder() }
            }
            .controlSize(.small)
            HStack(spacing: UISpace.related) {
                Text("Open missing apps when applying this layout")
                Spacer(minLength: 0)
                Toggle("Open missing apps when applying this layout", isOn: $newLayoutOpensApps)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if let layoutMessage {
                Text(layoutMessage)
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert("Replace layout?", isPresented: Binding(
            get: { pendingReplaceLayout != nil },
            set: { if !$0 { pendingReplaceLayout = nil } }
        )) {
            Button("Replace", role: .destructive) {
                if let name = pendingReplaceLayout {
                    pendingReplaceLayout = nil
                    saveCurrentLayout(named: name, replace: true)
                }
            }
            Button("Cancel", role: .cancel) { pendingReplaceLayout = nil }
        } message: {
            Text("A layout named “\(pendingReplaceLayout ?? "")” already exists. Overwrite it with the current arrangement?")
        }
        .alert("Delete layout recipe?", isPresented: Binding(
            get: { deleteRecipeID != nil },
            set: { if !$0 { deleteRecipeID = nil } }
        )) {
            Button("Delete", role: .destructive) {
                deleteRecipe()
            }
            Button("Cancel", role: .cancel) { deleteRecipeID = nil }
        } message: {
            Text("The saved layout file and any shortcut assigned to it will be removed. This cannot be undone.")
        }
    }

    @ViewBuilder
    private func recipeRow(_ recipe: LayoutRecipe) -> some View {
        let count = recipe.placements.count
        let displays = Set(recipe.placements.map(\.display.id)).count
        let countText = "\(count) window\(count == 1 ? "" : "s")"
        let displayText = "\(displays) display\(displays == 1 ? "" : "s")"
        let updatedText = recipe.updatedAt.formatted(date: .abbreviated, time: .shortened)
        if renameRecipeID == recipe.id {
            HStack(spacing: UISpace.related) {
                TextField("Layout name", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                    .onSubmit { commitRename(recipe) }
                Button("Save") { commitRename(recipe) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Cancel") {
                    renameRecipeID = nil
                    layoutMessage = nil
                }
                .controlSize(.small)
                Spacer(minLength: 0)
            }
        } else {
            HStack(alignment: .center, spacing: UISpace.related) {
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    Text(recipe.name)
                        .font(WindowryDesign.heading)
                    Text("\(countText) · \(displayText) · updated \(updatedText)" + (recipe.launchMissingApps ? " · opens missing apps" : ""))
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: UISpace.related)
                Button("Apply") { applyRecipeFromSettings(recipe) }
                    .controlSize(.small)
                    .disabled(!permissions.accessibilityTrusted)
                Button("Rename") {
                    layoutMessage = nil
                    renameText = recipe.name
                    renameRecipeID = recipe.id
                }
                .controlSize(.small)
                Button("Delete") { deleteRecipeID = recipe.id }
                    .controlSize(.small)
            }
        }
    }

    private func requestSaveLayout() {
        guard let name = LayoutRecipeName.normalized(newLayoutName) else {
            layoutMessage = "A layout name must be 1–\(LayoutRecipeName.maximumLength) characters and cannot contain “/”, “:” or control characters."
            return
        }
        if let existing = coordinator.layoutRecipes.first(where: { LayoutRecipeName.matches($0.name, name) }) {
            pendingReplaceLayout = existing.name
            return
        }
        saveCurrentLayout(named: name, replace: false)
    }

    private func saveCurrentLayout(named name: String, replace: Bool) {
        do {
            let recipe = try coordinator.saveLayoutRecipe(named: name, replace: replace, launchMissingApps: newLayoutOpensApps)
            newLayoutName = ""
            layoutMessage = "Saved “\(recipe.name)” (\(recipe.placements.count) windows)."
        } catch {
            layoutMessage = error.localizedDescription
        }
    }

    private func commitRename(_ recipe: LayoutRecipe) {
        do {
            let renamed = try coordinator.renameLayoutRecipe(id: recipe.id, to: renameText)
            renameRecipeID = nil
            layoutMessage = "Renamed layout to “\(renamed.name)”."
        } catch {
            layoutMessage = error.localizedDescription
        }
    }

    private func deleteRecipe() {
        guard let id = deleteRecipeID else { return }
        deleteRecipeID = nil
        do {
            try coordinator.deleteLayoutRecipe(id: id)
            layoutMessage = "Layout deleted."
        } catch {
            layoutMessage = error.localizedDescription
        }
    }

    private func applyRecipeFromSettings(_ recipe: LayoutRecipe) {
        let coordinator = coordinator
        let id = recipe.id
        NSApp.keyWindow?.close()
        Task { @MainActor in
            _ = await coordinator.applyLayoutRecipe(id: id)
        }
    }

    // MARK: macOS built-in tiling

    private var macOSTilingCard: some View {
        SettingsCard(title: "macOS Built-in Tiling") {
            HStack(spacing: UISpace.row) {
                Image(systemName: macOSTiling.isEnabled ? "rectangle.split.2x1" : "checkmark.shield")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(macOSTiling.isEnabled ? Color.orange : Color.green)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    HStack(spacing: UISpace.related) {
                        Text("Built-in drag tiling").font(WindowryDesign.heading)
                        SettingsInfoButton(label: "About macOS built-in drag tiling", help: "Where macOS controls its own drag tiling") {
                            Text("macOS Built-in Tiling").font(WindowryDesign.heading)
                            Text(
                                "Controls macOS’s own drag-to-edge, drag-to-menu-bar and hold-⌥ tiling behaviours, "
                                    + "found in System Settings → Desktop & Dock → Windows."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            Text(
                                "Changes apply immediately. Windowry only touches these tiling behaviours; your other macOS window settings are left alone."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(macOSTiling.isEnabled
                        ? "On — macOS’s light-gray snap previews appear alongside Windowry’s."
                        : "Off — Windowry alone handles drag-to-edge and drag-to-corner snapping.")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Toggle("Built-in drag tiling", isOn: Binding(
                    get: { macOSTiling.isEnabled },
                    set: { newValue in _ = macOSTiling.setEnabled(newValue) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel("macOS built-in drag tiling")
            }
            if let error = macOSTiling.lastError {
                Text(error).font(WindowryDesign.metadata).foregroundStyle(.red)
            }
            HStack(spacing: UISpace.related) {
                Button("Open Desktop & Dock Settings") { macOSTiling.openSystemSettings() }
                Button("Refresh") { macOSTiling.refresh() }
            }
            .controlSize(.small)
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
                        .foregroundStyle(.secondary)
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
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            Text(
                                "If System Settings already shows Windowry enabled after an update, the grant may belong to an older build. "
                                    + "Reset Permission removes the stale record so macOS can prompt again."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !permissions.accessibilityTrusted {
                Text(
                    "Already enabled? Quit and reopen this copy. If access is still unavailable after an update, remove the old entry and add this app again."
                )
                .font(WindowryDesign.metadata)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            ActionRow {
                Button("Open System Settings") { permissions.openAccessibilitySettings() }
                Button("Refresh") { permissions.refresh() }.accessibilityLabel("Refresh Accessibility status")
                if !permissions.accessibilityTrusted {
                    Button("Reset Permission…") { permissions.resetAndRequestAccessibility() }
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
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            Text(
                                "Windowry remains fully usable without this permission: cards fall back to app icons and titles. "
                                    + "If macOS asks, quit and reopen Windowry after granting."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(permissions.screenRecordingTrusted ? "Granted" : "Unavailable to this copy — optional")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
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

    // MARK: Shortcuts

    private var shortcutsCard: some View {
        SettingsCard(title: "Global Shortcuts") {
            HStack(alignment: .top, spacing: UISpace.related) {
                Text("Click a shortcut to record a new one. Esc cancels · Delete clears.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsInfoButton(label: "About global shortcuts", help: "How shortcut recording and registration work") {
                    Text("Global Shortcuts").font(WindowryDesign.heading)
                    Text(
                        "Click any shortcut to record a new combination. Press Esc to cancel, or Delete to disable a built-in "
                            + "command or clear a recipe shortcut."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Text(
                        "Arrow shortcuts follow the current mode. Shortcuts are registered with Carbon, so they need no extra "
                            + "permission and cost nothing while idle."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: UISpace.group) {
                ForEach(ShortcutGroup.allCases, id: \.self) { group in
                    let actions = ShortcutAction.allCases.filter { $0.group == group }
                    if !actions.isEmpty {
                        VStack(alignment: .leading, spacing: UISpace.related) {
                            Text(group.title.uppercased())
                                .font(WindowryDesign.detail.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: UISpace.related) {
                                ForEach(actions, id: \.self) { action in
                                    shortcutRow(for: .builtin(action))
                                }
                            }
                        }
                    }
                }
                if !coordinator.layoutRecipes.isEmpty {
                    VStack(alignment: .leading, spacing: UISpace.related) {
                        Text(ShortcutGroup.layouts.title.uppercased())
                            .font(WindowryDesign.detail.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: UISpace.related) {
                            ForEach(coordinator.layoutRecipes) { recipe in
                                shortcutRow(for: .recipe(recipe.id))
                            }
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: UISpace.related) {
                Button("Reset All Shortcuts") { showResetShortcuts = true }
                    .controlSize(.small)
                    .disabled(preferences.shortcutConfiguration.overrides.isEmpty)
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func shortcutRow(for target: ShortcutTarget) -> some View {
        let config = preferences.shortcutConfiguration
        let binding = config.effectiveBinding(for: target)
        let isRecording = shortcutRecorder.recordingTarget == target
        let conflict = shortcutRecorder.pendingConflict?.target == target ? shortcutRecorder.pendingConflict : nil
        let notice = shortcutRecorder.notices[target]
        let registrationFailed = coordinator.shortcutRegistrationErrors[target] != nil
        var isRecipe: Bool {
            if case .recipe = target { return true }
            return false
        }
        let glyph = isRecording ? "Press keys…" : (binding?.displayGlyph ?? "Disabled")
        let keycapFont: Font = isRecording
            ? .callout.weight(.semibold)
            : .system(.callout, design: .monospaced, weight: .semibold)
        let keycapColor: Color = isRecording ? .accentColor : (binding == nil ? .secondary : .primary)
        let keycapFill: Color = isRecording ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.055)
        let keycapStroke: Color = isRecording
            ? .accentColor
            : (registrationFailed ? Color.orange.opacity(0.8) : Color.primary.opacity(0.09))
        let keycapShape = RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous)

        VStack(alignment: .leading, spacing: UISpace.related) {
            HStack(alignment: .center, spacing: UISpace.group) {
                Button {
                    shortcutRecorder.beginRecording(for: target)
                } label: {
                    Text(glyph)
                        .font(keycapFont)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(keycapColor)
                        .frame(width: 132, height: 28)
                        .background(keycapShape.fill(keycapFill))
                        .overlay(keycapShape.strokeBorder(keycapStroke, lineWidth: isRecording ? 1.4 : 0.8))
                        .contentShape(keycapShape)
                }
                .buttonStyle(.plain)
                .help(isRecording ? "Press a key combination, or Esc to cancel" : "Click to record a shortcut")
                .accessibilityLabel(shortcutTitle(target))
                .accessibilityValue(glyph)
                .accessibilityHint("Activate to record a new shortcut. Press Escape to cancel or Delete to clear.")

                VStack(alignment: .leading, spacing: UISpace.tight) {
                    Text(shortcutTitle(target))
                        .font(WindowryDesign.heading)
                    Text(shortcutDetail(target))
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: UISpace.tight)
                if config.hasOverride(for: target) {
                    Button {
                        shortcutRecorder.reset(target)
                    } label: {
                        Image(systemName: isRecipe ? "xmark.circle" : "arrow.uturn.backward")
                            .font(WindowryDesign.symbol)
                            .foregroundStyle(.secondary)
                            .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isRecipe ? "Remove shortcut" : "Reset to default")
                    .accessibilityLabel(isRecipe ? "Remove shortcut for \(shortcutTitle(target))" : "Reset \(shortcutTitle(target)) to default")
                }
            }

            if let conflict {
                HStack(spacing: UISpace.related) {
                    Text("Already used by “\(shortcutRecorder.title(for: conflict.existing))”.")
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(.primary)
                    Spacer(minLength: UISpace.tight)
                    Button("Replace") { shortcutRecorder.replaceConflict() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("Cancel") { shortcutRecorder.cancelConflict() }
                        .controlSize(.small)
                }

            } else if let notice {
                Text(notice)
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

            } else if registrationFailed {
                Text("Couldn't register — already in use by macOS or another app. Choose another combination or reset.")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if binding?.usesTopRowFunctionKey == true {
                Label("Hold Fn or Globe too if your top row controls media or system features.", systemImage: "info.circle")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func shortcutTitle(_ target: ShortcutTarget) -> String {
        switch target {
        case let .builtin(action): return action.title
        case let .recipe(id):
            return shortcutRecorder.title(for: .recipe(id))
        }
    }

    private func shortcutDetail(_ target: ShortcutTarget) -> String {
        switch target {
        case let .builtin(action): return action.detail
        case let .recipe(id):
            return "Apply layout recipe “\(shortcutRecorder.title(for: .recipe(id)))”"
        }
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
                            .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
                Divider()
                HStack(spacing: UISpace.row) {
                    Button("Check for Releases…") {
                        NSWorkspace.shared.open(WindowryProject.releasesURL)
                    }
                    Text("Opens GitHub in your browser. Windowry doesn’t check for updates in the background.")
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            SettingsCard(title: "Project links") {
                projectLink("Project on GitHub", symbol: "chevron.left.forwardslash.chevron.right", url: WindowryProject.repositoryURL)
                Divider()
                projectLink("Report an Issue", symbol: "exclamationmark.bubble", url: WindowryProject.issuesURL)
                Divider()
                projectLink("Privacy Policy", symbol: "hand.raised", url: WindowryProject.privacyURL)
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

/// Grouped card container used across the settings window.
struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    // swiftformat:enable redundantInit

    var body: some View {
        VStack(alignment: .leading, spacing: UISpace.row) {
            Text(title)
                .font(WindowryDesign.cardTitle)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(UISpace.group)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsSurface())
    }
}

/// Compact ⓘ button that reveals secondary documentation in a popover, keeping cards focused on controls.
private struct SettingsInfoButton<Content: View>: View {
    let label: String
    let help: String
    @ViewBuilder let content: Content
    @State private var showing = false

    init(label: String, help: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.help = help
        self.content = content()
    }

    var body: some View {
        Button { showing = true } label: {
            Image(systemName: "info.circle")
                .font(WindowryDesign.symbol)
                .foregroundStyle(.secondary)
                .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: UISpace.related) {
                content
            }
            .padding(UISpace.group)
            .frame(width: WindowryDesign.popoverWidth, alignment: .leading)
            .presentationBackground(Color(nsColor: .windowBackgroundColor))
        }
        .accessibilityLabel(label)
        .help(help)
    }
}
