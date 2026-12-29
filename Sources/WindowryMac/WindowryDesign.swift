// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import SwiftUI

/// All custom layout gaps and insets use this scale in macOS points.
/// Native controls, type metrics, strokes and the user's window gaps are independent.
public enum UISpace {
    public static let tight: CGFloat = 4
    public static let related: CGFloat = 8
    public static let row: CGFloat = 12
    public static let group: CGFloat = 16
    public static let section: CGFloat = 20
    public static let page: CGFloat = 24
}

public enum WindowryDesign {
    public static let settingsMinimum = CGSize(width: 780, height: 540)
    public static let settingsDefault = CGSize(width: 880, height: 640)
    public static let setupSize = CGSize(width: 640, height: 540)
    public static let sidebarWidth: CGFloat = 200
    public static let detailWidth: CGFloat = 720
    public static let target: CGFloat = 24
    public static let popoverWidth: CGFloat = 352
    public static let pageTitle = Font.system(.title, design: .rounded, weight: .bold)
    public static let brand = Font.system(.title2, design: .rounded, weight: .bold)
    public static let cardTitle = Font.title3.weight(.semibold)
    public static let heading = Font.headline
    public static let detail = Font.callout
    public static let metadata = Font.caption
    public static let symbol = Font.body.weight(.medium)
    public static let cardRadius: CGFloat = 12
    public static let itemRadius: CGFloat = 8
    public static let panelRadius: CGFloat = 16
}

/// Keep the same dark appearance and accessible fallback in each nonactivating panel.
private struct PanelSurface: ViewModifier {
    enum Style {
        case panel, tabStrip, suggestions, dock
    }

    let radius: CGFloat
    let style: Style
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if opaque || contrast == .increased {
                content
                    .background(Color(white: 0.12), in: shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(contrast == .increased ? 0.75 : 0.18)))
            } else if style == .tabStrip {
                // Regular material avoids glass recomposition during rapid tab changes.
                content
                    .background(.regularMaterial, in: shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.18)))
            } else {
                // Apply glass once to the panel, beneath the changing cards.
                let tint = style == .suggestions ? 0.16 : 0.26
                content
                    .background {
                        shape.fill(.clear).glassEffect(.regular.tint(.black.opacity(tint)), in: shape)
                    }
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.08)],
                                           startPoint: .top, endPoint: .bottom)
                        )
                        .allowsHitTesting(false)
                    }
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }
}

extension View {
    func suggestionSurface() -> some View {
        modifier(PanelSurface(radius: WindowryDesign.panelRadius, style: .suggestions))
    }

    func dockPreviewSurface() -> some View {
        modifier(PanelSurface(radius: WindowryDesign.panelRadius, style: .dock))
    }

    func tabStripSurface() -> some View {
        modifier(PanelSurface(radius: WindowryDesign.cardRadius, style: .tabStrip))
    }

    func windowryPanel(radius: CGFloat = WindowryDesign.panelRadius) -> some View {
        modifier(PanelSurface(radius: radius, style: .panel))
    }
}
