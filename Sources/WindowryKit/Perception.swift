// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation

/// Deterministic, testable signature for one eligible window's thumbnail.
public struct WindowPerceptionSignature: Equatable, Hashable, Sendable {
    public let id: UUID
    public let pid: Int32
    public let isMinimized: Bool
    public let width: Int
    public let height: Int
    public let title: String

    public init(id: UUID, pid: Int32, title: String, width: Double, height: Double, isMinimized: Bool) {
        self.id = id
        self.pid = pid
        self.isMinimized = isMinimized
        self.title = title
        self.width = Int(width.rounded())
        self.height = Int(height.rounded())
    }
}

/// Whether a group of thumbnails needs a new capture, a cache update, or no work at all.
public enum WindowCaptureDecision: Equatable, Sendable {
    case unchanged
    case capture
    case clearIcons
}

public enum ThumbnailChange {
    // Tuple mirrors relevant window-registry fields without linking the pure engine to AppKit.
    // swiftlint:disable:next large_tuple
    public static func signatures(for records: [(id: UUID, pid: Int32, title: String, width: Double, height: Double, isMinimized: Bool)])
        -> [WindowPerceptionSignature]
    {
        records.map { WindowPerceptionSignature(
            id: $0.id,
            pid: $0.pid,
            title: $0.title,
            width: $0.width,
            height: $0.height,
            isMinimized: $0.isMinimized
        ) }
    }

    public static func decision(current: [WindowPerceptionSignature], captured: [UUID: WindowPerceptionSignature],
                                screenRecording: Bool) -> WindowCaptureDecision
    {
        guard screenRecording else { return captured.isEmpty ? .unchanged : .clearIcons }
        let ids = Set(current.map(\.id))
        let stale = captured.filter { !ids.contains($0.key) }
        if !stale.isEmpty { return .capture }
        for signature in current where captured[signature.id] != signature { return .capture }
        return .unchanged
    }

    /// Records that need a fresh frame/icon lookup (capture permission may restrict capture itself).
    public static func changedSignatures(current: [WindowPerceptionSignature],
                                         captured: [UUID: WindowPerceptionSignature]) -> [WindowPerceptionSignature]
    {
        current.filter { captured[$0.id] != $0 }
    }
}
