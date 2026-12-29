// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import QuartzCore

/// Translucent accent preview shown over the snap target while a window is dragged to a screen edge.
@MainActor
final class SnapPreviewOverlay {
    private var panel: NSPanel?
    private let innerBorder = CALayer()

    func show(axFrame: CGRect, cornerRadius: CGFloat = WindowryDesign.cardRadius) {
        let cocoa = Displays.cocoaRect(fromAX: axFrame)
        guard cocoa.width > 4, cocoa.height > 4 else {
            hide()
            return
        }
        let panel = panel ?? makePanel()
        if panel.frame != cocoa { panel.setFrame(cocoa, display: false) }
        if let layer = panel.contentView?.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.cornerRadius = cornerRadius
            layer.cornerCurve = .continuous
            let workspace = NSWorkspace.shared
            layer.borderWidth = workspace.accessibilityDisplayShouldIncreaseContrast ? 3 : 1.5
            layer.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor
            let opaque = workspace.accessibilityDisplayShouldReduceTransparency
            layer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(opaque ? 0 : 0.10).cgColor
            let inset = layer.borderWidth + 1
            innerBorder.frame = layer.bounds.insetBy(dx: inset, dy: inset)
            innerBorder.cornerRadius = max(0, cornerRadius - inset)
            innerBorder.cornerCurve = .continuous
            innerBorder.borderWidth = 1
            innerBorder.borderColor = NSColor.white.withAlphaComponent(workspace.accessibilityDisplayShouldIncreaseContrast ? 0.9 : 0.36).cgColor
            innerBorder.isHidden = layer.bounds.width < inset * 2 + 2 || layer.bounds.height < inset * 2 + 2
            CATransaction.commit()
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        if let panel, panel.isVisible { panel.orderOut(nil) }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.level = .floating
        let view = NSView(frame: .zero)
        view.wantsLayer = true
        view.layer?.addSublayer(innerBorder)
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        self.panel = panel
        return panel
    }
}
