// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import AppKit
import WindowryKit

public enum WindowBoundary: String, Codable, CaseIterable, Identifiable {
    case free, screen, margin
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .free: "Move freely"
        case .screen: "Keep onscreen"
        case .margin: "Respect outer margin"
        }
    }
}

public enum WindowModifier: String, Codable, CaseIterable, Identifiable {
    case off, controlOption, controlShift, commandOption
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .off: "Off"
        case .controlOption: "Control + Option"
        case .controlShift: "Control + Shift"
        case .commandOption: "Command + Option"
        }
    }

    func matches(_ flags: CGEventFlags) -> Bool {
        let keys = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        switch self {
        case .off: return false
        case .controlOption: return keys == [.maskControl, .maskAlternate]
        case .controlShift: return keys == [.maskControl, .maskShift]
        case .commandOption: return keys == [.maskCommand, .maskAlternate]
        }
    }
}

struct WindowArea {
    let visible: CGRect
    let usable: CGRect
    let minimum: CGSize

    init(display: DisplayInfo, config: SnapConfiguration, boundary: WindowBoundary = .margin) {
        visible = display.visibleFrame.cgRect
        let inset = SnapEngine.availableRect(for: display, configuration: config).cgRect
        usable = boundary == .margin && !inset.isEmpty ? inset : visible
        minimum = CGSize(width: config.minimumWidth, height: config.minimumHeight)
    }

    func requested(_ frame: CGRect) -> CGRect {
        let size = CGSize(width: min(visible.width, max(minimum.width, frame.width)),
                          height: min(visible.height, max(minimum.height, frame.height)))
        return fitted(frame, size: size)
    }

    func fitted(_ target: CGRect, size: CGSize) -> CGRect {
        Self.fit(target: target, size: size, usable: usable, visible: visible)
    }

    static func fit(target: CGRect, size: CGSize, usable: CGRect, visible: CGRect) -> CGRect {
        let horizontal = size.width <= usable.width ? usable : visible
        let vertical = size.height <= usable.height ? usable : visible
        let x = max(horizontal.minX, min(target.minX, horizontal.maxX - size.width))
        let y = max(vertical.minY, min(target.minY, vertical.maxY - size.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    func centered(_ size: CGSize) -> CGRect {
        let frame = CGRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        return fitted(frame, size: size)
    }

    /// Anchor the opposite corner so a resize never inverts the window.
    func dragged(_ initial: CGRect, from start: CGPoint, to point: CGPoint, resizing: Bool, confined: Bool) -> CGRect {
        let dx = (point.x - start.x).rounded()
        let dy = (point.y - start.y).rounded()
        var target = initial.offsetBy(dx: dx, dy: dy)
        if resizing {
            let left = start.x < initial.midX
            let top = start.y < initial.midY
            var width = max(minimum.width, initial.width + (left ? -dx : dx))
            var height = max(minimum.height, initial.height + (top ? -dy : dy))
            if confined {
                let availableWidth = left ? initial.maxX - usable.minX : usable.maxX - initial.minX
                let availableHeight = top ? initial.maxY - usable.minY : usable.maxY - initial.minY
                width = min(width, max(minimum.width, availableWidth))
                height = min(height, max(minimum.height, availableHeight))
            }
            target = CGRect(x: left ? initial.maxX - width : initial.minX, y: top ? initial.maxY - height : initial.minY,
                            width: width, height: height)
            if confined { return requested(target) }
        }
        return confined ? fitted(target, size: target.size) : target
    }
}
