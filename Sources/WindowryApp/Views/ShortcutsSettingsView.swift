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

struct ShortcutsSettingsView: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var coordinator: WindowryCoordinator
    @ObservedObject var shortcutRecorder: ShortcutRecorderModel
    @Binding var showResetShortcuts: Bool

    var body: some View {
        shortcutsCard
    }

    // MARK: Shortcuts

    private var shortcutsCard: some View {
        SettingsCard(title: "Global Shortcuts") {
            HStack(alignment: .top, spacing: UISpace.related) {
                Text("Click a shortcut to record a new one. Esc cancels · Delete clears.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsInfoButton(label: "About global shortcuts", help: "How shortcut recording and registration work") {
                    Text("Global Shortcuts").font(WindowryDesign.heading)
                    Text(
                        "Click any shortcut to record a new combination. Press Esc to cancel, or Delete to disable a built-in "
                            + "command or clear a recipe shortcut."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                    Text(
                        "Arrow shortcuts follow the current mode. Shortcuts are registered with Carbon, so they need no extra "
                            + "permission and cost nothing while idle."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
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
                                .foregroundStyle(Color.settingsDetail)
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
                            .foregroundStyle(Color.settingsDetail)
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
                        .foregroundStyle(Color.settingsDetail)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: UISpace.tight)
                if config.hasOverride(for: target) {
                    Button {
                        shortcutRecorder.reset(target)
                    } label: {
                        Image(systemName: isRecipe ? "xmark.circle" : "arrow.uturn.backward")
                            .font(WindowryDesign.symbol)
                            .foregroundStyle(Color.settingsDetail)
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
                    .foregroundStyle(Color.settingsDetail)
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
}
