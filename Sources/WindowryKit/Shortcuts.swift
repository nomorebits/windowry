// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation

/// Modifier keys for a customizable Windowry shortcut. Kept independent of Carbon/AppKit so the
/// binding model stays pure and testable in `WindowryKit`.
public struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let control = ShortcutModifiers(rawValue: 1 << 0)
    public static let option = ShortcutModifiers(rawValue: 1 << 1)
    public static let shift = ShortcutModifiers(rawValue: 1 << 2)
    public static let command = ShortcutModifiers(rawValue: 1 << 3)

    /// Canonical macOS glyph order: ⌃⌥⇧⌘.
    public var symbols: String {
        var text = ""
        if contains(.control) { text += "⌃" }
        if contains(.option) { text += "⌥" }
        if contains(.shift) { text += "⇧" }
        if contains(.command) { text += "⌘" }
        return text
    }

    /// A global shortcut must include at least one of ⌘, ⌥ or ⌃. Shift alone is not enough.
    public var hasPrimaryModifier: Bool {
        !intersection([.control, .option, .command]).isEmpty
    }
}

public struct KeyBinding: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: ShortcutModifiers

    public init(keyCode: UInt32, modifiers: ShortcutModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var displayGlyph: String {
        modifiers.symbols + KeyGlyphs.label(for: keyCode)
    }

    /// The top row on many Apple keyboards sends media controls unless Fn is held.
    public var usesTopRowFunctionKey: Bool {
        switch keyCode {
        case 96, 97, 98, 99, 100, 101, 103, 109, 111, 118, 120, 122: true
        default: false
        }
    }

    public var validation: ShortcutValidation {
        if keyCode == KeyGlyphs.escapeKeyCode {
            return .reservedKey
        }
        if (54 ... 63).contains(keyCode) {
            return .reservedKey
        }
        guard modifiers.hasPrimaryModifier else {
            return .missingPrimaryModifier
        }
        guard !KeyGlyphs.isCommonSystemShortcut(keyCode: keyCode, modifiers: modifiers) else {
            return .systemReserved
        }
        return .valid
    }
}

public enum ShortcutValidation: Equatable, Sendable {
    case valid
    case missingPrimaryModifier
    case reservedKey
    case systemReserved

    public var message: String? {
        switch self {
        case .valid: return nil
        case .missingPrimaryModifier: return "Include ⌘, ⌥ or ⌃ (Shift alone is not enough)."
        case .reservedKey: return "Esc and modifier keys are reserved. Press Delete to disable or Esc to cancel."
        case .systemReserved: return "That shortcut is reserved by macOS. Choose another combination."
        }
    }
}

/// Stable display labels for Carbon virtual key codes (standard ANSI positions).
public enum KeyGlyphs {
    public static let escapeKeyCode: UInt32 = 53

    private static let names: [UInt32: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z", 0x07: "X",
        0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y",
        0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=",
        0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]", 0x1F: "O", 0x20: "U",
        0x21: "[", 0x22: "I", 0x23: "P", 0x24: "Return", 0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K",
        0x29: ";", 0x2A: "\\", 0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".", 0x30: "Tab",
        0x31: "Space", 0x32: "`", 0x33: "Delete", 0x35: "Esc", 0x36: "Return", 0x37: "⌘",
        0x38: "⇧", 0x39: "Caps Lock", 0x3A: "⌥", 0x3B: "⌃", 0x3C: "⇧", 0x3D: "⌥", 0x3E: "⌃", 0x3F: "Fn",
        0x40: "F17", 0x41: ".", 0x43: "*", 0x45: "+", 0x47: "Clear", 0x48: "Volume Up", 0x49: "Volume Down",
        0x4A: "Mute", 0x4B: "/", 0x4C: "Enter", 0x4E: "-", 0x4F: "F18", 0x50: "F19", 0x51: "=", 0x52: "0",
        0x53: "1", 0x54: "2", 0x55: "3", 0x56: "4", 0x57: "5", 0x58: "6", 0x59: "7", 0x5A: "F20",
        0x5B: "8", 0x5C: "9", 0x60: "F5", 0x61: "F6", 0x62: "F7", 0x63: "F3", 0x64: "F8", 0x65: "F9",
        0x67: "F11", 0x69: "F13", 0x6A: "F16", 0x6B: "F14", 0x6D: "F10", 0x6F: "F12", 0x71: "F15",
        0x72: "Help", 0x73: "Home", 0x74: "Page Up", 0x75: "Forward Delete", 0x76: "F4", 0x77: "End",
        0x78: "F2", 0x79: "Page Down", 0x7A: "F1", 0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑"
    ]

    public static func label(for keyCode: UInt32) -> String {
        names[keyCode] ?? "Key \(keyCode)"
    }

    /// Common system/app chords that should not be taken over globally by a window manager.
    public static func isCommonSystemShortcut(keyCode: UInt32, modifiers: ShortcutModifiers) -> Bool {
        if modifiers == [.command] {
            // Q, H, M, W, Tab, Space, `, A, S, Z, X, C, V — staple system/app shortcuts.
            return [12, 4, 46, 13, 48, 49, 50, 0, 1, 6, 7, 8, 9].contains(keyCode)
        }
        if modifiers == [.command, .option], keyCode == escapeKeyCode { return true }
        return false
    }
}

public enum ShortcutGroup: String, CaseIterable, Sendable {
    case navigation
    case snapAssist
    case autoFlow
    case layouts

    public var title: String {
        switch self {
        case .navigation: return "Snap & Focus"
        case .snapAssist: return "Snap Assist"
        case .autoFlow: return "Auto Flow"
        case .layouts: return "Layouts"
        }
    }
}

/// Every built-in command that can be assigned a global shortcut.
public enum ShortcutAction: String, CaseIterable, Codable, Hashable, Sendable {
    case previousDisplay, nextDisplay
    case topEighth1, topEighth2, topEighth3, topEighth4
    case bottomEighth1, bottomEighth2, bottomEighth3, bottomEighth4
    case arrowLeft, arrowRight, arrowUp, arrowDown
    case fill, quarterTopLeft, quarterTopRight, quarterBottomLeft, quarterBottomRight
    case moveLeft, moveRight, moveUp, moveDown
    case toggleFloat, toggleOrientation, balance

    public var title: String {
        switch self {
        case .topEighth1, .topEighth2, .topEighth3, .topEighth4, .bottomEighth1, .bottomEighth2, .bottomEighth3,
             .bottomEighth4: return eighthPreset?.displayName ?? rawValue
        case .previousDisplay: return "Move to Previous Display"
        case .nextDisplay: return "Move to Next Display"
        case .arrowLeft: return "Arrow Left"
        case .arrowRight: return "Arrow Right"
        case .arrowUp: return "Arrow Up"
        case .arrowDown: return "Arrow Down"
        case .fill: return "Fill Screen"
        case .quarterTopLeft: return "Top-Left Quarter"
        case .quarterTopRight: return "Top-Right Quarter"
        case .quarterBottomLeft: return "Bottom-Left Quarter"
        case .quarterBottomRight: return "Bottom-Right Quarter"
        case .moveLeft: return "Move Window Left"
        case .moveRight: return "Move Window Right"
        case .moveUp: return "Move Window Up"
        case .moveDown: return "Move Window Down"
        case .toggleFloat: return "Toggle Tiling / Floating"
        case .toggleOrientation: return "Toggle Split Orientation"
        case .balance: return "Balance Windows"
        }
    }

    public var detail: String {
        switch self {
        case .topEighth1, .topEighth2, .topEighth3, .topEighth4, .bottomEighth1, .bottomEighth2, .bottomEighth3, .bottomEighth4:
            return "Snap to an eighth of the display"
        case .previousDisplay: return "Move the focused window to the previous display"
        case .nextDisplay: return "Move the focused window to the next display"
        case .arrowLeft: return "Snap left half (Snap Assist) · focus left neighbour (Auto Flow)"
        case .arrowRight: return "Snap right half (Snap Assist) · focus right neighbour (Auto Flow)"
        case .arrowUp: return "Snap top half (Snap Assist) · focus upper neighbour (Auto Flow)"
        case .arrowDown: return "Snap bottom half (Snap Assist) · focus lower neighbour (Auto Flow)"
        case .fill: return "Fill the display's usable area"
        case .quarterTopLeft: return "Snap the focused window to the top-left quarter"
        case .quarterTopRight: return "Snap the focused window to the top-right quarter"
        case .quarterBottomLeft: return "Snap the focused window to the bottom-left quarter"
        case .quarterBottomRight: return "Snap the focused window to the bottom-right quarter"
        case .moveLeft: return "Move the focused window left in the Auto Flow layout"
        case .moveRight: return "Move the focused window right in the Auto Flow layout"
        case .moveUp: return "Move the focused window up in the Auto Flow layout"
        case .moveDown: return "Move the focused window down in the Auto Flow layout"
        case .toggleFloat: return "Toggle tiling / floating (Auto Flow)"
        case .toggleOrientation: return "Toggle split orientation around the focused window (Auto Flow)"
        case .balance: return "Balance Auto Flow splits to 50 / 50"
        }
    }

    public var group: ShortcutGroup {
        switch self {
        case .topEighth1, .topEighth2, .topEighth3, .topEighth4, .bottomEighth1, .bottomEighth2, .bottomEighth3, .bottomEighth4: return .snapAssist
        case .previousDisplay, .nextDisplay, .arrowLeft, .arrowRight, .arrowUp, .arrowDown: return .navigation
        case .fill, .quarterTopLeft, .quarterTopRight, .quarterBottomLeft, .quarterBottomRight: return .snapAssist
        case .moveLeft, .moveRight, .moveUp, .moveDown, .toggleFloat, .toggleOrientation, .balance: return .autoFlow
        }
    }

    public var eighthPreset: SnapPreset? {
        guard let preset = SnapPreset(rawValue: rawValue), preset.eighthIndex != nil else { return nil }
        return preset
    }

    public var defaultBinding: KeyBinding? {
        let controlOption: ShortcutModifiers = [.control, .option]
        let controlOptionCommand: ShortcutModifiers = [.control, .option, .command]
        let shiftCommand: ShortcutModifiers = [.shift, .command]
        switch self {
        case .topEighth1, .topEighth2, .topEighth3, .topEighth4, .bottomEighth1, .bottomEighth2, .bottomEighth3, .bottomEighth4: return nil
        case .previousDisplay: return KeyBinding(keyCode: 33, modifiers: controlOption)
        case .nextDisplay: return KeyBinding(keyCode: 30, modifiers: controlOption)
        case .arrowLeft: return KeyBinding(keyCode: 123, modifiers: controlOption)
        case .arrowRight: return KeyBinding(keyCode: 124, modifiers: controlOption)
        case .arrowDown: return KeyBinding(keyCode: 125, modifiers: controlOption)
        case .arrowUp: return KeyBinding(keyCode: 126, modifiers: controlOption)
        case .moveLeft: return KeyBinding(keyCode: 123, modifiers: controlOptionCommand)
        case .moveRight: return KeyBinding(keyCode: 124, modifiers: controlOptionCommand)
        case .moveDown: return KeyBinding(keyCode: 125, modifiers: controlOptionCommand)
        case .moveUp: return KeyBinding(keyCode: 126, modifiers: controlOptionCommand)
        case .fill: return KeyBinding(keyCode: 0x03, modifiers: controlOption)
        case .quarterTopLeft: return KeyBinding(keyCode: 0x12, modifiers: controlOption)
        case .quarterTopRight: return KeyBinding(keyCode: 0x13, modifiers: controlOption)
        case .quarterBottomLeft: return KeyBinding(keyCode: 0x14, modifiers: controlOption)
        case .quarterBottomRight: return KeyBinding(keyCode: 0x15, modifiers: controlOption)
        case .toggleFloat: return KeyBinding(keyCode: 0x11, modifiers: shiftCommand)
        case .toggleOrientation: return KeyBinding(keyCode: 0x31, modifiers: shiftCommand)
        case .balance: return KeyBinding(keyCode: 0x0F, modifiers: shiftCommand)
        }
    }
}

/// A hotkey can target a built-in command or (later) a saved layout recipe.
public enum ShortcutTarget: Hashable, Sendable {
    case builtin(ShortcutAction)
    case recipe(UUID)

    public var storageKey: String {
        switch self {
        case let .builtin(action): return "builtin.\(action.rawValue)"
        case let .recipe(id): return "recipe.\(id.uuidString)"
        }
    }

    public init?(storageKey: String) {
        if storageKey.hasPrefix("builtin.") {
            let raw = String(storageKey.dropFirst("builtin.".count))
            guard let action = ShortcutAction(rawValue: raw) else { return nil }
            self = .builtin(action)
        } else if storageKey.hasPrefix("recipe.") {
            let raw = String(storageKey.dropFirst("recipe.".count))
            guard let id = UUID(uuidString: raw) else { return nil }
            self = .recipe(id)
        } else {
            return nil
        }
    }
}

public enum ShortcutOverride: Codable, Equatable, Sendable {
    case custom(KeyBinding)
    case disabled
}

/// Persisted shortcut overrides. Absence of an override means "use the built-in default".
/// Recipe targets have no default and only exist when they have a custom binding.
public struct ShortcutConfiguration: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var overrides: [String: ShortcutOverride]

    public init(overrides: [String: ShortcutOverride] = [:]) {
        schemaVersion = 1
        self.overrides = overrides
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, overrides
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        overrides = try container.decodeIfPresent([String: ShortcutOverride].self, forKey: .overrides) ?? [:]
    }

    public func effectiveBinding(for target: ShortcutTarget) -> KeyBinding? {
        switch overrides[target.storageKey] {
        case let .custom(binding): return binding
        case .disabled: return nil
        case nil:
            if case let .builtin(action) = target { return action.defaultBinding }
            return nil
        }
    }

    public func hasOverride(for target: ShortcutTarget) -> Bool {
        overrides[target.storageKey] != nil
    }

    public mutating func set(_ binding: KeyBinding, for target: ShortcutTarget) {
        overrides[target.storageKey] = .custom(binding)
    }

    public mutating func disable(_ target: ShortcutTarget) {
        overrides[target.storageKey] = .disabled
    }

    public mutating func reset(_ target: ShortcutTarget) {
        overrides.removeValue(forKey: target.storageKey)
    }

    /// Clears every built-in override and every recipe binding.
    public mutating func resetAll() {
        overrides.removeAll()
    }

    /// Removes bindings for recipes that no longer exist.
    public mutating func pruneRecipeOverrides(validIDs: Set<UUID>) {
        overrides = overrides.filter { entry in
            let key = entry.key
            guard key.hasPrefix("recipe."), let target = ShortcutTarget(storageKey: key), case let .recipe(id) = target else {
                return true
            }
            return validIDs.contains(id)
        }
    }

    /// Returns the other enabled target already using this exact chord, if any.
    public func conflict(for binding: KeyBinding, excluding target: ShortcutTarget, recipeTargets: [ShortcutTarget] = []) -> ShortcutTarget? {
        var candidates: [ShortcutTarget] = ShortcutAction.allCases.map { .builtin($0) }
        candidates.append(contentsOf: recipeTargets)
        for candidate in candidates where candidate != target {
            if effectiveBinding(for: candidate) == binding {
                return candidate
            }
        }
        return nil
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(from data: Data) -> ShortcutConfiguration? {
        guard let decoded = try? JSONDecoder().decode(ShortcutConfiguration.self, from: data), decoded.schemaVersion <= 1 else {
            return nil
        }
        return decoded
    }
}
