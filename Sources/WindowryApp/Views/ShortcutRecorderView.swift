// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Combine
import Foundation
import WindowryKit
import WindowryMac

/// State machine for recording a global shortcut in Settings.
///
/// A local key-down monitor is installed only while a row is in recording mode. The first valid
/// chord is written to `Preferences`, which makes the coordinator re-register Carbon hotkeys live.
@MainActor
final class ShortcutRecorderModel: ObservableObject {
    struct PendingConflict: Equatable {
        let target: ShortcutTarget
        let binding: KeyBinding
        let existing: ShortcutTarget
    }

    @Published private(set) var recordingTarget: ShortcutTarget?
    @Published private(set) var pendingConflict: PendingConflict?
    @Published private(set) var notices: [ShortcutTarget: String] = [:]

    /// Told true when recording begins and false when it ends/cancels so the coordinator can
    /// suspend and restore Carbon hotkeys.
    var onRecordingChanged: ((Bool) -> Void)?

    private weak var preferences: Preferences?
    @Published private var recipeTitles: [UUID: String] = [:]
    private var recipeTargets: [ShortcutTarget] = []
    private let captureTap = ShortcutCaptureTap()
    private var keyMonitor: Any?
    private var usingCaptureTap = false

    init() {
        captureTap.onKeyDown = { [weak self] keyCode, modifiers in
            Task { @MainActor [weak self] in
                _ = self?.handleKeyDown(keyCode: keyCode, modifiers: modifiers)
            }
        }
    }

    func attach(preferences: Preferences, recipeTitles: [UUID: String] = [:]) {
        self.preferences = preferences
        self.recipeTitles = recipeTitles
        recipeTargets = recipeTitles.keys.sorted { $0.uuidString < $1.uuidString }.map { .recipe($0) }
    }

    func title(for target: ShortcutTarget) -> String {
        switch target {
        case let .builtin(action): return action.title
        case let .recipe(id): return recipeTitles[id] ?? "Layout recipe"
        }
    }

    func updateRecipeTitles(_ titles: [UUID: String]) {
        recipeTitles = titles
        recipeTargets = titles.keys.sorted { $0.uuidString < $1.uuidString }.map { .recipe($0) }
    }

    func beginRecording(for target: ShortcutTarget) {
        guard let preferences else { return }
        if recordingTarget == target {
            cancelRecording()
            return
        }
        stopMonitor()
        pendingConflict = nil
        notices[target] = nil
        setRecordingTarget(target)
        // A session event tap catches chords even when another app (or macOS) already owns them.
        // If the tap cannot be created, fall back to the local key monitor.
        if captureTap.start() {
            usingCaptureTap = true
        } else {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self else { return event }
                let keyCode = event.keyCode
                let modifiers = Self.modifiers(from: event.modifierFlags)
                let consumed = MainActor.assumeIsolated { self.handleKeyDown(keyCode: keyCode, modifiers: modifiers) }
                return consumed ? nil : event
            }
        }
        _ = preferences
    }

    func cancelRecording() {
        stopMonitor()
        setRecordingTarget(nil)
        pendingConflict = nil
    }

    func cancelAll() {
        stopMonitor()
        setRecordingTarget(nil)
        pendingConflict = nil
    }

    func reset(_ target: ShortcutTarget) {
        guard var config = preferences?.shortcutConfiguration else { return }
        config.reset(target)
        notices[target] = nil
        assign(config)
    }

    func resetAll() {
        guard var config = preferences?.shortcutConfiguration else { return }
        config.resetAll()
        notices.removeAll()
        pendingConflict = nil
        stopMonitor()
        setRecordingTarget(nil)
        assign(config)
    }

    func replaceConflict() {
        guard let conflict = pendingConflict, var config = preferences?.shortcutConfiguration else { return }
        config.disable(conflict.existing)
        if case .recipe = conflict.existing {
            config.reset(conflict.existing)
        }
        config.set(conflict.binding, for: conflict.target)
        notices[conflict.target] = nil
        pendingConflict = nil
        assign(config)
    }

    func cancelConflict() {
        pendingConflict = nil
    }

    func dismissNotice(for target: ShortcutTarget) {
        notices[target] = nil
    }

    private func assign(_ config: ShortcutConfiguration) {
        preferences?.shortcutConfiguration = config
    }

    private func stopMonitor() {
        if usingCaptureTap {
            captureTap.stop()
            usingCaptureTap = false
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }

    private func handleKeyDown(keyCode: UInt16, modifiers: ShortcutModifiers) -> Bool {
        guard let target = recordingTarget, let preferences else { return false }

        // Esc cancels without changing the binding.
        if keyCode == KeyGlyphs.escapeKeyCode {
            cancelRecording()
            return true
        }
        // Delete / Forward Delete clears the binding (disables a built-in; removes a recipe binding).
        if keyCode == 51 || keyCode == 117 {
            var config = preferences.shortcutConfiguration
            if case .builtin = target {
                config.disable(target)
            } else {
                config.reset(target)
            }
            notices[target] = nil
            stopMonitor()
            setRecordingTarget(nil)
            assign(config)
            return true
        }

        let binding = KeyBinding(keyCode: UInt32(keyCode), modifiers: modifiers)
        if let message = binding.validation.message {
            notices[target] = message
            return true
        }
        let config = preferences.shortcutConfiguration
        if let existing = config.conflict(for: binding, excluding: target, recipeTargets: recipeTargets) {
            stopMonitor()
            setRecordingTarget(nil)
            pendingConflict = PendingConflict(target: target, binding: binding, existing: existing)
            return true
        }
        var updated = config
        updated.set(binding, for: target)
        notices[target] = nil
        stopMonitor()
        setRecordingTarget(nil)
        assign(updated)
        return true
    }

    private func setRecordingTarget(_ target: ShortcutTarget?) {
        let wasRecording = recordingTarget != nil
        recordingTarget = target
        let isRecording = target != nil
        if wasRecording != isRecording {
            onRecordingChanged?(isRecording)
        }
    }

    private static func modifiers(from flags: NSEvent.ModifierFlags) -> ShortcutModifiers {
        let relevant = flags.intersection(.deviceIndependentFlagsMask)
        var modifiers: ShortcutModifiers = []
        if relevant.contains(.control) { modifiers.insert(.control) }
        if relevant.contains(.option) { modifiers.insert(.option) }
        if relevant.contains(.shift) { modifiers.insert(.shift) }
        if relevant.contains(.command) { modifiers.insert(.command) }
        return modifiers
    }
}
