// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import SwiftUI
import WindowryKit
import WindowryMac

/// The single "Window arrangement" chooser shared by the Setup Guide and Settings.
///
/// Keeping one view guarantees the same label, options, order, descriptions and help
/// everywhere the setting appears. Only the footnote differs: the guide edits a draft
/// that is applied when setup finishes, while Settings applies changes immediately.
struct WindowArrangementPicker: View {
    @Binding var selection: Preferences.ManagementMode
    /// True while the selection is a draft that will only be applied when setup finishes.
    var appliesOnFinish = false
    @State private var showsHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: UISpace.related) {
            HStack(spacing: UISpace.related) {
                Text("Window arrangement")
                    .font(WindowryDesign.heading)
                Spacer(minLength: 0)
                Button { showsHelp = true } label: {
                    Image(systemName: "info.circle")
                        .font(WindowryDesign.symbol)
                        .foregroundStyle(Color.settingsDetail)
                        .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showsHelp, arrowEdge: .bottom) {
                    helpPopover
                }
                .accessibilityLabel("About window arrangement")
                .help("Learn what Snap Assist, Auto Flow and Off do.")
            }
            Picker("Window arrangement", selection: $selection) {
                ForEach(Preferences.ManagementMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityLabel("Window arrangement")
            .accessibilityHint(appliesOnFinish ? "Applied when you finish setup." : "Changes apply immediately.")
            Text(selection.summary)
                .font(WindowryDesign.detail)
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var helpPopover: some View {
        VStack(alignment: .leading, spacing: UISpace.row) {
            Text("Window arrangement")
                .font(WindowryDesign.heading)
            ForEach(Preferences.ManagementMode.allCases) { mode in
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    Text(mode.title).font(WindowryDesign.heading)
                    Text(mode.summary)
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(Color.settingsDetail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(appliesOnFinish
                ? "Choosing an option doesn’t move any windows. Your selection is applied only when you finish setup."
                : "Changes apply immediately.")
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(UISpace.group)
        .frame(width: WindowryDesign.popoverWidth)
        .presentationBackground(Color(nsColor: .windowBackgroundColor))
    }
}

/// The eight screen positions are ordered left to right in each row.
struct EighthSnapPicker: View {
    let unavailable: Set<SnapPreset>
    let select: (SnapPreset) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: UISpace.tight), count: 4), spacing: UISpace.tight) {
            ForEach(SnapPreset.eighths) { preset in
                Button {
                    select(preset)
                } label: {
                    Text(preset.displayName.replacingOccurrences(of: " Eighth", with: ""))
                        .frame(maxWidth: .infinity, minHeight: WindowryDesign.target)
                }
                .disabled(unavailable.contains(preset))
                .accessibilityLabel(preset.displayName)
            }
        }
        .padding(.vertical, UISpace.related)
        if !unavailable.isEmpty {
            Label("Unavailable slots are below your minimum size or this window cannot resize.", systemImage: "info.circle")
                .font(WindowryDesign.metadata)
                .foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 316, alignment: .leading)
        }
    }
}
