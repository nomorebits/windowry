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
@Observable
final class ExclusionEditorState {
    var exclusionEditorOpen = false
    var editingExclusionID: UUID?
    var exclusionAppID = ""
    var exclusionAppName = "Any App"
    var exclusionPattern = ""
    var exclusionError: String?
}

struct WindowsSettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var coordinator: WindowryCoordinator
    @ObservedObject var macOSTiling: MacOSTilingManager
    @Bindable var exclusions: ExclusionEditorState

    var body: some View {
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
    }

    // MARK: Windows

    private func gapRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: UISpace.tight) {
            HStack(spacing: UISpace.related) {
                Text(title)
                Spacer(minLength: 0)
                Text("\(Int(value.wrappedValue)) pt")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(Color.settingsDetail)
            }
            Slider(value: value, in: range, step: 1)
                .accessibilityLabel(title)
                .accessibilityValue("\(Int(value.wrappedValue)) points")
                .accessibilityHint(hint)
            Text(hint).font(WindowryDesign.metadata).foregroundStyle(Color.settingsDetail)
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
                        .foregroundStyle(Color.settingsDetail)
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
                .foregroundStyle(Color.settingsDetail)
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
                .foregroundStyle(Color.settingsDetail)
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
                "Drag to a screen edge for halves, a corner for quarters, or the menu bar to fill. "
                    + "Hold Option near the top or bottom edge for eighths. A preview shows the target before you release."
            )
            .font(WindowryDesign.metadata)
            .foregroundStyle(Color.settingsDetail)
            .fixedSize(horizontal: false, vertical: true)
            if preferences.mode == .snap {
                Divider()
                WindowrySwitchRow(title: "Show snap suggestions", isOn: $preferences.snapSuggestionsEnabled)
                Text("After snapping, choose another window to fill the next open space. Press Esc to dismiss.")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(Color.settingsDetail)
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
                .foregroundStyle(Color.settingsDetail)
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
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
            if preferences.mode == .snap {
                WindowrySwitchRow(title: "Center newly opened windows", isOn: $preferences.centerNewWindows)
            }
            Divider()
            Stepper("Minimum width · \(Int(preferences.minimumWidth)) pt", value: $preferences.minimumWidth, in: 120 ... 1600, step: 10)
            Stepper("Minimum height · \(Int(preferences.minimumHeight)) pt", value: $preferences.minimumHeight, in: 80 ... 1200, step: 10)
            Text("Windowry uses these limits when resizing. Apps may require more space. Neighbouring windows keep their sizes.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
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
        let existing = exclusions.editingExclusionID.flatMap { id in preferences.exclusionRules.first(where: { $0.id == id }) }
        return ExclusionRule(id: exclusions.editingExclusionID ?? UUID(), enabled: existing?.enabled ?? true,
                             bundleIdentifier: exclusions.exclusionAppID.isEmpty ? nil : exclusions.exclusionAppID,
                             appName: exclusions.exclusionAppID.isEmpty ? "Any App" : exclusions.exclusionAppName,
                             titlePattern: exclusions.exclusionPattern, createdAt: existing?.createdAt ?? Date())
    }

    private var exclusionsCard: some View {
        SettingsCard(title: "Exclusions") {
            Text(
                "Windows matched by these rules are ignored by Auto Flow, snapping and layout recipes. "
                    + "Changes apply immediately."
            )
            .font(WindowryDesign.metadata)
            .foregroundStyle(Color.settingsDetail)
            .fixedSize(horizontal: false, vertical: true)

            if preferences.exclusionRules.isEmpty {
                Text("No exclusion rules yet. Helper windows, inspectors or picture-in-picture windows can be ignored by app or by title pattern.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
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
            if exclusions.exclusionEditorOpen {
                exclusionEditor
            } else {
                HStack(spacing: UISpace.related) {
                    Button("Add Rule…") { beginExclusionEditor(rule: nil) }
                    Spacer(minLength: 0)
                    Text(
                        "\(preferences.exclusionRules.filter(\.enabled).count) active rule\(preferences.exclusionRules.filter(\.enabled).count == 1 ? "" : "s")"
                    )
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(Color.settingsDetail)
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
                    .foregroundStyle(Color.settingsDetail)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: UISpace.related)
            Text("\(coordinator.exclusionMatchCount(for: rule)) match\(coordinator.exclusionMatchCount(for: rule) == 1 ? "" : "es")")
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
            Button("Edit") { beginExclusionEditor(rule: rule) }
                .controlSize(.small)
            Button("Delete") { deleteExclusion(rule.id) }
                .controlSize(.small)
        }
    }

    private var exclusionEditor: some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            HStack(spacing: UISpace.related) {
                Picker("App", selection: $exclusions.exclusionAppID) {
                    Text("Any app").tag("")
                    ForEach(exclusionApps, id: \.id) { app in
                        Text(app.name).tag(app.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .onChange(of: exclusions.exclusionAppID) { _, newValue in
                    exclusions.exclusionAppName = exclusionApps.first(where: { $0.id == newValue })?.name ?? "Any App"
                    exclusions.exclusionError = nil
                }
                Menu("Pick from an open window…") {
                    ForEach(coordinator.exclusionSeeds()) { seed in
                        Button("\(seed.appName) — \(seed.title.isEmpty ? "(untitled)" : seed.title)") {
                            exclusions.exclusionAppID = seed.bundleIdentifier
                            exclusions.exclusionAppName = seed.appName
                            if !seed.title.isEmpty {
                                exclusions.exclusionPattern = "^" + NSRegularExpression.escapedPattern(for: seed.title) + "$"
                            }
                        }
                    }
                }
                .controlSize(.small)
                .frame(maxWidth: 204)
            }
            TextField("Title pattern (optional regex), e.g. ^Picture-in-Picture$", text: $exclusions.exclusionPattern)
                .textFieldStyle(.roundedBorder)
                .onChange(of: exclusions.exclusionPattern) { _, _ in exclusions.exclusionError = nil }
            if let message = WindowExclusionEngine.validate(exclusionDraft) {
                Text(message).font(WindowryDesign.metadata).foregroundStyle(.primary)
            } else {
                let count = coordinator.exclusionMatchCount(for: exclusionDraft)
                Text(
                    "Matches \(count) open window\(count == 1 ? "" : "s") right now. Leave the title pattern empty to exclude every window of the app. Case-insensitive by default; regex metacharacters are active."
                )
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let error = exclusions.exclusionError {
                Text(error).font(WindowryDesign.metadata).foregroundStyle(.red)
            }
            HStack(spacing: UISpace.related) {
                Button(exclusions.editingExclusionID == nil ? "Add Rule" : "Save Rule") { saveExclusionRule() }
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
        exclusions.exclusionError = nil
        exclusions.editingExclusionID = rule?.id
        exclusions.exclusionAppID = rule?.bundleIdentifier ?? ""
        exclusions.exclusionAppName = rule?.appName ?? "Any App"
        exclusions.exclusionPattern = rule?.titlePattern ?? ""
        exclusions.exclusionEditorOpen = true
    }

    private func closeExclusionEditor() {
        exclusions.exclusionEditorOpen = false
        exclusions.editingExclusionID = nil
        exclusions.exclusionError = nil
        exclusions.exclusionPattern = ""
        exclusions.exclusionAppID = ""
        exclusions.exclusionAppName = "Any App"
    }

    private func saveExclusionRule() {
        let draft = exclusionDraft
        if let error = WindowExclusionEngine.validate(draft) {
            exclusions.exclusionError = error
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
        if exclusions.editingExclusionID == id { closeExclusionEditor() }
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
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                            Text(
                                "Changes apply immediately. Windowry only touches these tiling behaviours; your other macOS window settings are left alone."
                            )
                            .font(WindowryDesign.detail)
                            .foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(macOSTiling.isEnabled
                        ? "On — macOS’s light-gray snap previews appear alongside Windowry’s."
                        : "Off — Windowry alone handles drag-to-edge and drag-to-corner snapping.")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(Color.settingsDetail)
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
}
