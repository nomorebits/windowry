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
        let windowID: CGWindowID
    }

    /// Reuse capture targets separately from pixels. Never extend thumbnail freshness.
    private struct Target {
        let window: SCWindow
        let filter: SCContentFilter
        let signature: WindowPerceptionSignature
        let frame: CGRect
        let discovered = ContinuousClock.now
    }

    private var targetsByID: [UUID: Target] = [:]
    private var cache: [UUID: Cached] = [:]
    private let permissions: PermissionsManager

    init(permissions: PermissionsManager) {
        self.permissions = permissions
    }

    /// Drop stale pixels even when a document changes without changing its window title.
    func pruneCache(keeping records: [WindowRegistry.WindowRecord], screenRecording: Bool) {
        guard screenRecording else {
            targetsByID.removeAll()
            cache.removeAll()
            return
        }
        let live = Set(records.lazy.filter { !$0.isMinimized }.map(\.id))
        let now = ContinuousClock.now
        targetsByID = targetsByID.filter { live.contains($0.key) && $0.value.discovered.duration(to: now) < .seconds(30) }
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

    /// Bound aspect-fit captures by the pixels the card can actually display.
    nonisolated static func captureScale(size: CGSize, longestSide: Double, fitting pixels: CGSize?) -> Double {
        let width = max(1, size.width)
        let height = max(1, size.height)
        let limit = min(1, longestSide / max(width, height))
        guard let pixels else { return limit }
        return min(limit, pixels.width / width, pixels.height / height)
    }

    typealias VisibilityCheck = Task<[CGWindowID: pid_t], Never>

    func beginVisibilityCheck(for records: [WindowRegistry.WindowRecord], cached: [UUID: NSImage]) -> VisibilityCheck? {
        let missing = records.filter { !$0.isMinimized && cached[$0.id] == nil }
        guard !missing.isEmpty, missing.allSatisfy({ targetsByID[$0.id] != nil }) else { return nil }
        return Task.detached(priority: .userInitiated) { Self.visibleOwners() }
    }

    /// Fetches thumbnails for any records not already cached. Returns window id → image.
    func thumbnails(for records: [WindowRegistry.WindowRecord], longestSide: Double = 440, fitting pixels: CGSize? = nil,
                    visibility: VisibilityCheck? = nil,
                    onBatch: (@MainActor ([UUID: NSImage]) -> Void)? = nil) async -> [UUID: NSImage]
    {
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

        let jobs: [(UUID, SCWindow)]
        do {
            jobs = try await captureTargets(for: missing, reuse: pixels != nil, visibility: visibility)
        } catch {
            if !Task.isCancelled, PermissionsManager.isAccessDenied(error) {
                permissions.screenRecordingDenied()
                return [:]
            }
            return results
        }
        guard !Task.isCancelled, permissions.screenRecordingTrusted else { return [:] }
        guard !jobs.isEmpty else { return results }

        let byID = Dictionary(uniqueKeysWithValues: missing.map { ($0.id, $0) })
        let sourceIDs = Dictionary(uniqueKeysWithValues: jobs.map { ($0.0, $0.1.windowID) })
        func receive(_ id: UUID, _ image: NSImage?) {
            guard !Task.isCancelled, permissions.screenRecordingTrusted else { return }
            guard let image, let record = byID[id], let windowID = sourceIDs[id] else {
                targetsByID[id] = nil
                return
            }
            results[id] = image
            cache[id] = Cached(signature: signature(for: record), image: image, windowID: windowID)
            // Publish each preview as it arrives, even when another capture is slow.
            onBatch?([id: image])
        }

        // Allow a full horizontal row to start together, keeping other callers unchanged.
        let limit = pixels == nil ? 4 : 5
        await withTaskGroup(of: (UUID, NSImage?).self) { group in
            for (index, job) in jobs.enumerated() {
                guard !Task.isCancelled else { break }
                if index >= limit, let (id, image) = await group.next() {
                    receive(id, image)
                }
                let (id, scWindow) = job
                let existing = pixels != nil ? targetsByID[id]?.filter : nil
                group.addTask { @MainActor @Sendable in
                    guard !Task.isCancelled else { return (id, nil) }
                    let filter = existing ?? SCContentFilter(desktopIndependentWindow: scWindow)
                    let scale = Self.captureScale(size: scWindow.frame.size, longestSide: longestSide, fitting: pixels)
                    let width = max(2, Int((scWindow.frame.width * scale).rounded()))
                    let height = max(2, Int((scWindow.frame.height * scale).rounded()))
                    do {
                        let image: CGImage
                        if pixels != nil {
                            let configuration = SCScreenshotConfiguration()
                            configuration.width = width
                            configuration.height = height
                            configuration.showsCursor = false
                            configuration.ignoreShadows = true
                            configuration.dynamicRange = .sdr
                            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: configuration)
                            guard let result = output.sdrImage else { return (id, nil) }
                            image = result
                        } else {
                            let configuration = SCStreamConfiguration()
                            configuration.width = width
                            configuration.height = height
                            configuration.showsCursor = false
                            configuration.capturesAudio = false
                            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                        }
                        return (id, NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)))
                    } catch {
                        if !Task.isCancelled, PermissionsManager.isAccessDenied(error) {
                            self.permissions.screenRecordingDenied()
                        }
                        return (id, nil)
                    }
                }
            }
            for await (id, image) in group {
                receive(id, image)
            }
        }
        guard !Task.isCancelled, permissions.screenRecordingTrusted else { return [:] }
        return results
    }

    private func captureTargets(for records: [WindowRegistry.WindowRecord], reuse: Bool, visibility: VisibilityCheck?) async throws -> [(
        UUID,
        SCWindow
    )] {
        let requested = Set(records.map(\.id))
        let reserved = Set(cache.compactMap { requested.contains($0.key) ? nil : $0.value.windowID })
        if reuse, let visibility {
            let owners = await visibility.value
            try Task.checkCancellation()
            let jobs = records.compactMap { record -> (UUID, SCWindow)? in
                guard let target = targetsByID[record.id], target.frame == record.frame,
                      target.signature == signature(for: record),
                      owners[target.window.windowID] == record.pid else { return nil }
                return (record.id, target.window)
            }
            let reused = Set(jobs.map(\.1.windowID))
            if jobs.count == records.count, reused.count == jobs.count, reused.isDisjoint(with: reserved) { return jobs }
        }

        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard permissions.screenRecordingTrusted else { return [] }
        let windowsByPID = Dictionary(grouping: shareable.windows.filter { $0.windowLayer == 0 }) {
            $0.owningApplication?.processID
        }
        let pairs = records.compactMap { record -> (WindowRegistry.WindowRecord, SCWindow)? in
            guard let windows = windowsByPID[record.pid],
                  let index = Self.match(title: record.title, frame: record.frame, candidates: windows.map { ($0.title ?? "", $0.frame) }),
                  !reserved.contains(windows[index].windowID) else { return nil }
            return (record, windows[index])
        }
        let claims = Dictionary(grouping: pairs, by: { $0.1.windowID })
        return pairs.compactMap { record, match in
            guard claims[match.windowID]?.count == 1 else { return nil }
            if reuse {
                targetsByID[record.id] = Target(window: match, filter: SCContentFilter(desktopIndependentWindow: match),
                                                signature: signature(for: record), frame: record.frame)
            }
            return (record.id, match)
        }
    }

    /// Check current Space and ownership off the main actor before reusing a ScreenCaptureKit handle.
    private nonisolated static func visibleOwners() -> [CGWindowID: pid_t] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        var owners: [CGWindowID: pid_t] = [:]
        for row in rows ?? [] {
            if let id = row[kCGWindowNumber as String] as? CGWindowID, let pid = row[kCGWindowOwnerPID as String] as? pid_t {
                owners[id] = pid
            }
        }
        return owners
    }

    /// Prefer title and geometry together. Never guess between equally plausible documents.
    static func match(title: String, frame: CGRect, candidates: [(String, CGRect)]) -> Int? {
        var best: Int?
        var bestScore = Int.max
        for (index, candidate) in candidates.enumerated() {
            let (name, bounds) = candidate
            let sameFrame = Rect(bounds).isApproximatelyEqual(to: Rect(frame))
            let score: Int
            if name == title, sameFrame {
                score = 0
            } else if name == title, !title.isEmpty {
                score = 1
            } else if name.isEmpty || title.isEmpty || candidates.count == 1, sameFrame {
                score = 2
            } else {
                continue
            }
            if score < bestScore {
                best = index
                bestScore = score
            } else if score == bestScore { best = nil }
        }
        return best
    }
}
