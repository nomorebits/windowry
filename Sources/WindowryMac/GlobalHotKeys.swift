// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Carbon.HIToolbox
import Foundation
import OSLog
import WindowryKit

/// Data-driven system-wide shortcut registry using Carbon's RegisterEventHotKey.
///
/// Carbon hotkeys need no Accessibility permission and cost nothing while idle. The active set is
/// rebuilt whenever the user's `ShortcutConfiguration` changes; registration failures are returned
/// per target so Settings can explain that macOS or another app already owns the chord.
@MainActor
final class GlobalHotKeyCenter {
    var onAction: ((ShortcutTarget) -> Void)?

    private static let signature: OSType = 0x574E_5259 // 'WNRY'
    private var registrations: [UInt32: (target: ShortcutTarget, ref: EventHotKeyRef)] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?
    private let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "hotkeys")

    init() {
        installHandler()
    }

    isolated deinit {
        for registration in registrations.values {
            UnregisterEventHotKey(registration.ref)
        }
        if let handler {
            RemoveEventHandler(handler)
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard result == noErr else { return result }
            let center = Unmanaged<GlobalHotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated {
                center.fire(id: hotKeyID.id)
            }
            return noErr
        }, 1, &eventType, userData, &handler)
        if status != noErr {
            log.error("InstallEventHandler failed: \(status)")
        } else {
            log.notice("Hotkey event handler installed")
        }
    }

    /// Re-registers every effective built-in binding plus any recipe targets that have a custom
    /// binding. Returns targets whose `RegisterEventHotKey` call failed.
    @discardableResult
    func apply(configuration: ShortcutConfiguration, mode: Preferences.ManagementMode,
               recipeTargets: [ShortcutTarget] = []) -> [ShortcutTarget: OSStatus]
    {
        unregisterAll()
        var failures: [ShortcutTarget: OSStatus] = [:]
        var targets: [ShortcutTarget] = ShortcutAction.allCases.filter(mode.acceptsShortcut).map { .builtin($0) }
        targets.append(contentsOf: recipeTargets)
        for target in targets {
            guard let binding = configuration.effectiveBinding(for: target) else { continue }
            let status = register(binding, target: target)
            if status != noErr {
                failures[target] = status
                log.error("RegisterEventHotKey failed (\(status)) for \(target.storageKey, privacy: .public)")
            }
        }
        return failures
    }

    /// Temporarily releases every chord (used while the Settings recorder is listening, so an
    /// already-assigned Windowry shortcut cannot fire instead of reaching the recorder).
    func suspend() {
        unregisterAll()
    }

    private func unregisterAll() {
        for registration in registrations.values {
            UnregisterEventHotKey(registration.ref)
        }
        registrations.removeAll()
    }

    private func register(_ binding: KeyBinding, target: ShortcutTarget) -> OSStatus {
        let id = nextID
        nextID += 1
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(binding.keyCode, binding.modifiers.carbonFlags, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            return status == noErr ? OSStatus(paramErr) : status
        }
        registrations[id] = (target, ref)
        log
            .notice(
                "Registered hotkey id \(id) \(target.storageKey, privacy: .public) keyCode \(binding.keyCode) modifiers \(binding.modifiers.rawValue)"
            )
        return noErr
    }

    private func fire(id: UInt32) {
        guard let registration = registrations[id] else { return }
        log.notice("Hotkey fired id \(id) \(registration.target.storageKey, privacy: .public)")
        onAction?(registration.target)
    }
}

private extension ShortcutModifiers {
    var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.control) { flags |= UInt32(controlKey) }
        if contains(.option) { flags |= UInt32(optionKey) }
        if contains(.shift) { flags |= UInt32(shiftKey) }
        if contains(.command) { flags |= UInt32(cmdKey) }
        return flags
    }
}
