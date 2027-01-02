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

struct DockItem {
    let title: String
    let frame: CGRect
    let url: URL?

    var key: String {
        if let url { return "url:" + url.standardizedFileURL.path }
        return "title:" + title
    }
}

@MainActor enum DockDiscovery {
    static func snapshot() -> ([DockItem], CGRect?) {
        guard let dock = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.dock" }) else {
            return ([], nil)
        }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUI.setMessagingTimeout(for: app, seconds: 0.15)
        guard let lists = AXUI.copyAttribute(app, kAXChildrenAttribute) as? [AXUIElement] else {
            return ([], nil)
        }
        let displayFrames = Displays.current().map(\.frame)
        var items: [DockItem] = []
        var listFrame: CGRect?
        for list in lists where AXUI.string(list, kAXRoleAttribute) == "AXList" {
            if listFrame == nil { listFrame = AXUI.frame(of: list) }
            guard let entries = AXUI.copyAttribute(list, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for entry in entries {
                guard AXUI.string(entry, kAXRoleAttribute) == "AXDockItem",
                      AXUI.string(entry, kAXSubroleAttribute) == "AXApplicationDockItem",
                      let frame = AXUI.frame(of: entry), frame.width > 8, frame.height > 8
                else { continue }
                // An auto-hidden Dock parks its items just below the screen edge (y == screen height).
                // Ignore off-screen frames so the preview never anchors to an invisible Dock.
                let visible = displayFrames.contains { display in
                    let overlap = display.cgRect.intersection(frame)
                    return overlap.width >= 8 && overlap.height >= frame.height * 0.45
                }
                guard visible else { continue }
                let title = AXUI.string(entry, kAXTitleAttribute) ?? ""
                var url: URL?
                if let raw = AXUI.copyAttribute(entry, kAXURLAttribute), CFGetTypeID(raw) == CFURLGetTypeID() {
                    url = unsafeDowncast(raw, to: CFURL.self) as URL
                }
                items.append(DockItem(title: title, frame: frame, url: url))
            }
        }
        return (items, listFrame)
    }

    static func discoverRunningApplication(for item: DockItem) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        if let url = item.url {
            let target = url.standardizedFileURL.resolvingSymlinksInPath().path
            if let match = apps.first(where: { app in
                guard let path = app.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path else { return false }
                return path == target || path == target + "/" || target == path + "/"
            }) {
                return match
            }
            if let bundleID = Bundle(url: url)?.bundleIdentifier, let match = apps.first(where: { $0.bundleIdentifier == bundleID }) {
                return match
            }
        }
        return apps.first(where: { $0.localizedName == item.title })
    }
}
