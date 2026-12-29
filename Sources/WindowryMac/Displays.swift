// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import CoreGraphics
import Foundation
import WindowryKit

/// Reads the live display arrangement and converts Cocoa bottom-left frames into
/// the AX top-left coordinate space used by WindowryKit.
@MainActor
enum Displays {
    static func primaryHeight() -> Double {
        Double(NSScreen.screens.first?.frame.height ?? 0)
    }

    static func current() -> [DisplayInfo] {
        let screens = NSScreen.screens
        guard let first = screens.first else { return [] }
        let primaryHeight = Double(first.frame.height)
        return screens.enumerated().map { index, screen in
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            let id = number ?? UInt32(index + 1)
            let frame = Rect.ax(fromCocoa: Rect(screen.frame), primaryHeight: primaryHeight)
            let visible = Rect.ax(fromCocoa: Rect(screen.visibleFrame), primaryHeight: primaryHeight)
            return DisplayInfo(id: id, name: screen.localizedName, frame: frame, visibleFrame: visible, isPrimary: index == 0)
        }
    }

    static func display(containing rect: CGRect, in displays: [DisplayInfo]? = nil) -> DisplayInfo? {
        let all = displays ?? current()
        guard !all.isEmpty else { return nil }
        let target = Rect(rect)
        if let best = all.max(by: { $0.frame.intersectionArea(with: target) < $1.frame.intersectionArea(with: target) }),
           best.frame.intersectionArea(with: target) > 0
        {
            return best
        }
        let centerX = target.midX
        let centerY = target.midY
        if let containing = all.first(where: { $0.frame.contains(x: centerX, y: centerY) }) {
            return containing
        }
        return all.first(where: \.isPrimary) ?? all.first
    }

    static func cocoaRect(fromAX rect: CGRect) -> CGRect {
        let height = CGFloat(primaryHeight())
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}
