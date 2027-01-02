// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import ApplicationServices
import CoreGraphics
import Foundation

/// Thin, defensive wrappers around the Accessibility C API.
/// Every call is synchronous cross-process IPC, so callers keep reads batched and writes minimal.
enum AXUI {
    static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return result == .success ? value : nil
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        copyAttribute(element, attribute) as? String
    }

    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool {
        guard let raw = copyAttribute(element, attribute) else { return false }
        if CFGetTypeID(raw) == CFBooleanGetTypeID() {
            return CFBooleanGetValue(unsafeDowncast(raw, to: CFBoolean.self))
        }
        if let number = raw as? NSNumber {
            return number.boolValue
        }
        return false
    }

    static func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let raw = copyAttribute(element, attribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let value = unsafeDowncast(raw, to: AXValue.self)
        var point = CGPoint.zero
        guard AXValueGetValue(value, .cgPoint, &point) else { return nil }
        return point
    }

    static func size(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let raw = copyAttribute(element, attribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let value = unsafeDowncast(raw, to: AXValue.self)
        var size = CGSize.zero
        guard AXValueGetValue(value, .cgSize, &size) else { return nil }
        return size
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        guard let origin = point(element, kAXPositionAttribute),
              let size = size(element, kAXSizeAttribute) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func focusedWindow(of appElement: AXUIElement) -> AXUIElement? {
        guard let raw = copyAttribute(appElement, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(raw, to: AXUIElement.self)
    }

    static func windows(of appElement: AXUIElement) -> [AXUIElement] {
        (copyAttribute(appElement, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }

    static func windowsIfResponsive(of appElement: AXUIElement) -> [AXUIElement]? {
        var raw: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &raw)
        if result == .cannotComplete { return nil }
        return raw as? [AXUIElement] ?? []
    }

    /// A short messaging timeout keeps one unresponsive app from stalling the whole registry.
    static func setMessagingTimeout(for appElement: AXUIElement, seconds: Float = 0.25) {
        AXUIElementSetMessagingTimeout(appElement, seconds)
    }

    @discardableResult
    static func setPosition(_ point: CGPoint, of element: AXUIElement) -> Bool {
        var origin = point
        guard let value = AXValueCreate(.cgPoint, &origin) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
    }

    static func canResize(_ element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &settable) == .success && settable.boolValue
    }

    /// Writes position → size → position.
    ///
    /// Moving first creates room before growing (macOS can clamp a size that would extend past the
    /// screen from the old position). Resizing after moving can occasionally leave the origin
    /// shifted, so the final position write guarantees the window lands exactly on the target.
    @discardableResult
    static func setFrame(_ frame: CGRect, of element: AXUIElement) -> Bool {
        var size = frame.size
        var origin = frame.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size),
              let originValue = AXValueCreate(.cgPoint, &origin) else { return false }
        _ = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, originValue)
        let sizeResult = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
        let originResult = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, originValue)
        return sizeResult == .success && originResult == .success
    }

    @discardableResult
    static func setMinimized(_ minimized: Bool, of element: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, minimized ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }

    @discardableResult
    static func setFullScreen(_ fullScreen: Bool, of element: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, fullScreen ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }

    @discardableResult
    static func pressCloseButton(of element: AXUIElement) -> Bool {
        guard let raw = copyAttribute(element, kAXCloseButtonAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return false }
        let button = unsafeDowncast(raw, to: AXUIElement.self)
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    @discardableResult
    static func focus(_ element: AXUIElement) -> Bool {
        let focused = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let raised = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        return focused == .success || raised == .success
    }
}
