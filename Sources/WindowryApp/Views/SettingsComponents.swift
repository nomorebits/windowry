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
struct SettingsInfoButton<Content: View>: View {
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
                .foregroundStyle(Color.settingsDetail)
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
