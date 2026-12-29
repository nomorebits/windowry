// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Foundation
import ScreenCaptureKit
import WindowryKit

/// Captures small live thumbnails for the Window Switcher using ScreenCaptureKit.
///
/// Everything stays in memory on this Mac. Requires Screen Recording permission; when it is not
/// granted (or capture fails) the switcher simply shows app icons instead. No continuous capture:
/// one screenshot per visible window when the switcher opens, with a small in-memory cache keyed
/// by window id + frame size + title.
@MainActor
final class WindowThumbnailService {
    private struct Cached {
        let capturedAt = ContinuousClock.now
        let signature: WindowPerceptionSignature
        let image: NSImage
    }

    private var cache: [UUID: Cached] = [:]
    private let permissions: PermissionsManager

    init(permissions: PermissionsManager) {
        self.permissions = permissions
    }

    /// Drop stale pixels even when a document changes without changing its window title.
    func pruneCache(keeping records: [WindowRegistry.WindowRecord], screenRecording: Bool) {
        guard screenRecording else {
            cache.removeAll()
            return
        }
        let live = Set(records.lazy.filter { !$0.isMinimized }.map(\.id))
        let now = ContinuousClock.now
        cache = cache.filter { live.contains($0.key) && $0.value.capturedAt.duration(to: now) < .seconds(3) }
    }

    private func signature(for record: WindowRegistry.WindowRecord) -> WindowPerceptionSignature {
        WindowPerceptionSignature(id: record.id, pid: record.pid, title: record.title, width: record.frame.width,
                                  height: record.frame.height, isMinimized: record.isMinimized)
    }

    func cachedThumbnails(for records: [WindowRegistry.WindowRecord]) -> [UUID: NSImage] {
        var result: [UUID: NSImage] = [:]
        for record in records {
            if let entry = cache[record.id], entry.signature == signature(for: record) {
                result[record.id] = entry.image
            }
        }
        return result
    }

    /// Fetches thumbnails for any records not already cached. Returns window id → image.
    func thumbnails(for records: [WindowRegistry.WindowRecord], longestSide: Double = 440) async -> [UUID: NSImage] {
        let targets = records.filter { !$0.isMinimized && $0.frame.width > 20 && $0.frame.height > 20 }
        guard !targets.isEmpty else { return [:] }
        var results: [UUID: NSImage] = [:]
        var missing: [WindowRegistry.WindowRecord] = []
        for record in targets {
            if let entry = cache[record.id], entry.signature == signature(for: record) {
                results[record.id] = entry.image
            } else {
                missing.append(record)
            }
        }
        guard !Task.isCancelled, !missing.isEmpty, permissions.screenRecordingTrusted else { return results }

        let shareable: SCShareableContent
        do {
            shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            if !Task.isCancelled, PermissionsManager.isAccessDenied(error) {
                permissions.screenRecordingDenied()
                return [:]
            }
            return results
        }

        guard !Task.isCancelled else { return [:] }
        var jobs: [(UUID, SCWindow)] = []
        let windowsByPID = Dictionary(grouping: shareable.windows.filter { $0.windowLayer == 0 }) {
            $0.owningApplication?.processID
        }
        for record in missing {
            if let windows = windowsByPID[record.pid], let match = Self.match(record, among: windows) {
                jobs.append((record.id, match))
            }
        }
        guard !jobs.isEmpty else { return results }

        let captured = await withTaskGroup(of: (UUID, NSImage?).self) { group -> [(UUID, NSImage)] in
            var images: [(UUID, NSImage)] = []
            for (index, job) in jobs.enumerated() {
                guard !Task.isCancelled else { break }
                if index >= 4, let (id, image) = await group.next(), let image {
                    images.append((id, image))
                }
                let (id, scWindow) = job
                group.addTask {
                    guard !Task.isCancelled else { return (id, nil) }
                    let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                    let configuration = SCStreamConfiguration()
                    let scale = min(1.0, longestSide / max(1.0, scWindow.frame.width, scWindow.frame.height))
                    configuration.width = max(2, Int((scWindow.frame.width * scale).rounded()))
                    configuration.height = max(2, Int((scWindow.frame.height * scale).rounded()))
                    configuration.showsCursor = false
                    configuration.capturesAudio = false
                    do {
                        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                        return (id, NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)))
                    } catch {
                        if !Task.isCancelled, await PermissionsManager.isAccessDenied(error) {
                            await self.permissions.screenRecordingDenied()
                        }
                        return (id, nil)
                    }
                }
            }
            for await (id, image) in group {
                if let image { images.append((id, image)) }
            }
            return images
        }

        guard !Task.isCancelled, permissions.screenRecordingTrusted else { return [:] }
        let byID = Dictionary(uniqueKeysWithValues: missing.map { ($0.id, $0) })
        for (id, image) in captured {
            results[id] = image
            if let record = byID[id] {
                cache[id] = Cached(signature: signature(for: record), image: image)
            }
        }
        return results
    }

    /// ScreenCaptureKit windows are matched to Accessibility windows by owning pid, title and size
    /// (multiple untitled windows are disambiguated by closest size).
    private static func match(_ record: WindowRegistry.WindowRecord, among candidates: [SCWindow]) -> SCWindow? {
        guard !candidates.isEmpty else { return nil }
        let title = record.title
        if let sameFrame = candidates.first(where: {
            ($0.title ?? "") == title && Rect($0.frame).isApproximatelyEqual(to: Rect(record.frame))
        }) { return sameFrame }
        let sizeDistance: (SCWindow) -> Double = { window in
            abs(Double(window.frame.width) - Double(record.frame.width)) + abs(Double(window.frame.height) - Double(record.frame.height))
        }
        if let exact = candidates.filter({ ($0.title ?? "") == title && sizeDistance($0) <= 4 }).min(by: { sizeDistance($0) < sizeDistance($1) }) {
            return exact
        }
        if !title.isEmpty, let titleMatch = candidates.filter({ ($0.title ?? "") == title }).min(by: { sizeDistance($0) < sizeDistance($1) }) {
            return titleMatch
        }
        if let closest = candidates.min(by: { sizeDistance($0) < sizeDistance($1) }), sizeDistance(closest) <= 80 {
            return closest
        }
        return nil
    }
}
