// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import ApplicationServices

/// Read the catalogue attributes in a single cross-process request per window.
struct WindowSnapshot {
    let title: String
    let frame: CGRect
    let minimized: Bool
    let focused: Bool

    private static let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, "AXFullScreen",
                                     kAXPositionAttribute, kAXSizeAttribute, kAXTitleAttribute, kAXFocusedAttribute]

    static func read(_ element: AXUIElement) -> Self? {
        var raw: CFArray?
        let result = AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &raw)
        guard result != .cannotComplete, result != .invalidUIElement else { return nil }
        if result == .success, let values = raw as? [AnyObject], values.count == attributes.count {
            return decode(values)
        }
        // Some third-party AX providers only implement individual attribute reads.
        return decode(attributes.map { AXUI.copyAttribute(element, $0) ?? NSNull() })
    }

    static func decode(_ values: [AnyObject]) -> Self? {
        guard values.count == attributes.count, values[0] as? String == kAXWindowRole, values[3] as? Bool != true else { return nil }
        let subrole = values[1] as? String ?? ""
        let minimized = values[2] as? Bool ?? false
        // TextEdit and similar apps report minimized document windows as dialogs.
        guard subrole.isEmpty || subrole == kAXStandardWindowSubrole || (minimized && subrole == kAXDialogSubrole) else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        let hasFrame = CFGetTypeID(values[4]) == AXValueGetTypeID() && CFGetTypeID(values[5]) == AXValueGetTypeID()
            && AXValueGetValue(unsafeDowncast(values[4], to: AXValue.self), .cgPoint, &origin)
            && AXValueGetValue(unsafeDowncast(values[5], to: AXValue.self), .cgSize, &size)
        guard minimized || (hasFrame && size.width >= 120 && size.height >= 80) else { return nil }
        return Self(title: values[6] as? String ?? "", frame: hasFrame ? CGRect(origin: origin, size: size) : .zero,
                    minimized: minimized, focused: values[7] as? Bool ?? false)
    }
}
