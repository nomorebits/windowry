// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import OSLog
import SwiftUI
import WindowryKit

@MainActor struct DockPlacement {
    let dockListFrame: CGRect?
    private func screen(forAnchorCocoa anchor: CGRect) -> NSScreen? {
        let center = NSPoint(x: anchor.midX, y: anchor.midY)
        return NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) }
            ?? NSScreen.screens.first { $0.frame.intersects(anchor) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    func maxPanelWidth(for anchorAX: CGRect) -> CGFloat {
        let anchor = Displays.cocoaRect(fromAX: anchorAX)
        let screenWidth = screen(forAnchorCocoa: anchor)?.frame.width ?? 1470
        if let dock = dockListFrame, dock.width < dock.height, let bounds = screen(forAnchorCocoa: anchor)?.frame {
            return max(1, max(bounds.maxX - anchor.maxX, anchor.minX - bounds.minX) - 2 * UISpace.related)
        }
        return max(1, screenWidth - 2 * UISpace.group)
    }

    func frame(anchor: DockItem, size: CGSize) -> CGRect {
        let anchorCocoa = Displays.cocoaRect(fromAX: anchor.frame)
        let bounds = screen(forAnchorCocoa: anchorCocoa)?.frame ?? anchorCocoa.insetBy(dx: -1200, dy: -900)
        let list = dockListFrame ?? anchor.frame
        let horizontal = list.width >= list.height
        let gap = UISpace.related
        var origin: CGPoint
        if horizontal {
            origin = CGPoint(x: anchorCocoa.midX - size.width / 2, y: anchorCocoa.maxY + gap)
            if origin.y + size.height > bounds.maxY - UISpace.related {
                origin.y = anchorCocoa.minY - size.height - gap
            }
        } else {
            let dockOnLeft = anchorCocoa.midX < bounds.midX
            origin = CGPoint(
                x: dockOnLeft ? anchorCocoa.maxX + gap : anchorCocoa.minX - size.width - gap,
                y: anchorCocoa.midY - size.height / 2
            )
            if dockOnLeft, origin.x + size.width > bounds.maxX - UISpace.related {
                origin.x = anchorCocoa.minX - size.width - gap
            }
            if !dockOnLeft, origin.x < bounds.minX + UISpace.related {
                origin.x = anchorCocoa.maxX + gap
            }
        }
        origin.x = max(bounds.minX + UISpace.related, min(origin.x, bounds.maxX - size.width - UISpace.related))
        origin.y = max(bounds.minY + UISpace.related, min(origin.y, bounds.maxY - size.height - UISpace.related))
        return NSRect(origin: origin, size: size)
    }
}
