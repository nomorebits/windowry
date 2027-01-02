// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import SwiftUI
import WindowryMac

struct SettingsSurface: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let card = RoundedRectangle(cornerRadius: WindowryDesign.cardRadius, style: .continuous)
        card.fill(Color(nsColor: .controlBackgroundColor))
            .overlay(card.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.55 : 0.10), lineWidth: 1))
    }
}

/// Prefer a single row. Keep each control's natural size when the row must wrap.
struct ActionRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: UISpace.related) { content }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: UISpace.related) { content }
        }
    }
}

/// Secondary copy on stable Settings surfaces needs enough contrast in light appearance.
extension Color {
    static var settingsDetail: Color { .primary.opacity(0.8) }
}
