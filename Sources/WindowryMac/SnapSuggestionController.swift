// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import AppKit
import SwiftUI
import WindowryKit

enum SuggestionPointerRate {
    static let moving: TimeInterval = 1.0 / 60
    static let idle: TimeInterval = 1.0 / 15

    static func interval(sinceMovement elapsed: Duration) -> TimeInterval {
        elapsed < .milliseconds(150) ? moving : idle
    }
}

private final class SuggestionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    weak var suggestions: SnapSuggestionModel?
    private var lastLocation: CGPoint?
    private var lastMovement: ContinuousClock.Instant = .now
    private var pointerInterval: TimeInterval {
        SuggestionPointerRate.interval(sinceMovement: lastMovement.duration(to: .now))
    }

    var isTrackingMovement: Bool { pointerInterval == SuggestionPointerRate.moving }

    private var pointerTimer: Timer?
    var onKey: ((UInt16) -> Void)?

    /// A nonactivating panel can miss mouseMoved events while another app owns focus.
    /// Read the current position, never replay queued positions after a busy main loop.
    private func updatePointer() {
        guard let suggestions else { return }
        let point = mouseLocationOutsideOfEventStream
        if lastLocation != point {
            lastLocation = point
            if contentView?.bounds.contains(point) == true { lastMovement = .now }
        }
        suggestions.pointerMoved(to: CGPoint(x: point.x, y: suggestions.layout.size.height - point.y))
    }

    func startTrackingPointer() {
        guard pointerTimer == nil else { return }
        lastMovement = .now
        schedulePointerTimer(SuggestionPointerRate.moving)
    }

    private func schedulePointerTimer(_ interval: TimeInterval) {
        guard pointerTimer?.timeInterval != interval else { return }
        pointerTimer?.invalidate()
        let timer = Timer(fire: Date(timeIntervalSinceNow: interval), interval: interval, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let identity = ObjectIdentifier(timer)
            MainActor.assumeIsolated {
                guard self.pointerTimer.map(ObjectIdentifier.init) == identity else { return }
                if self.isVisible, self.occlusionState.contains(.visible) { self.updatePointer() }
                self.schedulePointerTimer(self.pointerInterval)
            }
        }
        pointerTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stopTrackingPointer() {
        pointerTimer?.invalidate()
        pointerTimer = nil
        suggestions = nil
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .mouseMoved {
            // Deliver the first movement immediately, even during a slow polling interval.
            updatePointer()
            if pointerTimer != nil { schedulePointerTimer(pointerInterval) }
        }
        if event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) {
            switch event.keyCode {
            case 36, 76, 53, 123 ... 126:
                if !event.isARepeat || event.keyCode >= 123 { onKey?(event.keyCode) }
                return
            default: break
            }
        }
        super.sendEvent(event)
    }
}

/// One interactive snap. Each choice consumes a destination on the original display.
@MainActor
final class SnapSuggestionController: NSObject, NSWindowDelegate {
    private weak var coordinator: WindowryCoordinator?
    private let thumbnails: WindowThumbnailService
    private var capture: Task<Void, Never>?
    private var monitors: [Any] = []
    private var panel: SuggestionPanel?
    private var model: SnapSuggestionModel?
    private var display: DisplayInfo?
    private var remaining: [SnapPreset] = []
    private var placed: Set<UUID> = []
    private var candidates: [WindowRegistry.WindowRecord] = []
    private var icons: [pid_t: NSImage] = [:]

    init(coordinator: WindowryCoordinator) {
        self.coordinator = coordinator
        thumbnails = WindowThumbnailService(permissions: coordinator.permissions)
    }

    func begin(after preset: SnapPreset, window: UUID, display: DisplayInfo) {
        self.display = display
        placed = [window]
        remaining = SnapSuggestionLayout.remaining(after: preset)
        presentNext()
    }

    func dismiss() {
        capture?.cancel()
        capture = nil
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        panel?.stopTrackingPointer()
        if panel != nil {
            coordinator?.registry.deferAutomaticRefresh = nil
            coordinator?.setSuggestionTracking(false)
        }
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        model = nil
        display = nil
        candidates = []
        icons = [:]
        placed = []
        remaining = []
        thumbnails.pruneCache(keeping: [], screenRecording: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === panel { dismiss() }
    }

    func screenRecordingChanged() {
        if model != nil { loadPage() }
    }

    func registryChanged() {
        guard let coordinator, let display, let model else { return }
        let live = coordinator.registry.windows
        guard placed.isSubset(of: Set(live.map(\.id))) else { dismiss(); return }
        let records = eligible(on: display)
        if records.count != candidates.count || !records.elementsEqual(candidates, by: {
            $0.id == $1.id && $0.title == $1.title && $0.isMinimized == $1.isMinimized && $0.frame == $1.frame
        }) {
            let selected = candidates[model.selected].id
            presentNext(prefer: selected)
        }
    }

    private func eligible(on display: DisplayInfo) -> [WindowRegistry.WindowRecord] {
        guard let coordinator else { return [] }
        let preferences = coordinator.preferences
        let screens = Displays.current()
        return coordinator.registry.windowsInMRUOrder.filter { record in
            guard !placed.contains(record.id), !coordinator.isExcluded(record),
                  !record.isMinimized || preferences.suggestMinimizedWindows else { return false }
            return SnapSuggestionLayout.includes(frame: record.frame, on: display, screens: screens,
                                                 acrossDisplays: preferences.suggestOtherDisplays)
        }
    }

    private func presentNext(prefer selected: UUID? = nil) {
        guard let coordinator, let display, coordinator.permissions.accessibilityTrusted,
              coordinator.preferences.mode == .snap, coordinator.preferences.snapSuggestionsEnabled
        else {
            dismiss()
            return
        }
        let config = coordinator.configuration(for: display)
        let live = coordinator.registry.windows
        var occupied = Set<UUID>()
        remaining.removeAll { preset in
            let rect = SnapEngine.rect(for: preset, in: display, configuration: config).cgRect
            guard let match = live.first(where: { !$0.isMinimized && SnapSuggestionLayout.matches($0.frame, target: rect) }) else { return false }
            occupied.insert(match.id)
            return true
        }
        placed.formUnion(occupied)
        guard let destination = remaining.first else { dismiss(); return }
        candidates = eligible(on: display)
        let rect = SnapEngine.rect(for: destination, in: display, configuration: config).cgRect
        guard let layout = SnapSuggestionLayout(available: rect.size, count: candidates.count) else { dismiss(); return }
        let state = SnapSuggestionModel(layout: layout, destination: destination, count: candidates.count)
        state.selected = candidates.firstIndex(where: { $0.id == selected }) ?? 0
        state.pick = { [weak self] id in self?.choose(id) }
        state.dismiss = { [weak self] in self?.dismiss() }
        state.changePage = { [weak self] delta in self?.movePage(delta) }
        model = state
        loadPage()
        let window = panel ?? makePanel()
        let host = NSHostingView(rootView: SnapSuggestionView(model: state))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: layout.size)
        window.suggestions = state
        window.contentView = host
        window.setFrame(Displays.cocoaRect(fromAX: rect), display: true)
        window.makeKeyAndOrderFront(nil)
        window.startTrackingPointer()
    }

    private func loadPage() {
        capture?.cancel()
        guard let model, let coordinator else { return }
        let visible = Array(candidates.dropFirst(model.page * model.layout.capacity).prefix(model.layout.capacity))
        let allowed = coordinator.permissions.screenRecordingTrusted
        thumbnails.pruneCache(keeping: visible, screenRecording: allowed)
        let cached = thumbnails.cachedThumbnails(for: visible)
        model.items = visible.map { record in
            let icon = icons[record.pid] ?? NSRunningApplication(processIdentifier: record.pid)?.icon ?? NSApp.applicationIconImage ?? NSImage()
            icons[record.pid] = icon
            return SnapSuggestionModel.Item(record, icon: icon, thumbnail: cached[record.id])
        }
        let targets = visible.filter { !$0.isMinimized && cached[$0.id] == nil }
        guard allowed, !targets.isEmpty else { return }
        capture = Task { @MainActor [weak model, thumbnails] in
            _ = await thumbnails.thumbnails(for: targets) { [weak model] images in
                guard !Task.isCancelled, let model else { return }
                for item in model.items {
                    if let image = images[item.id] { item.thumbnail = image }
                }
            }
        }
    }

    private func choose(_ id: UUID) {
        guard let coordinator, let display, let preset = remaining.first,
              coordinator.permissions.accessibilityTrusted, coordinator.preferences.mode == .snap,
              coordinator.preferences.snapSuggestionsEnabled, model?.items.contains(where: { $0.id == id }) == true,
              let record = eligible(on: display).first(where: { $0.id == id })
        else {
            dismiss()
            return
        }
        let target = SnapEngine.rect(for: preset, in: display, configuration: coordinator.configuration(for: display))
        let registry = coordinator.registry
        if record.isMinimized, !AXUI.setMinimized(false, of: record.element) {
            NSSound.beep()
            return
        }
        let applied = preset.eighthIndex != nil
            ? coordinator.placeEighth(target.cgRect, for: id, on: display, warn: true)
            : coordinator.place(target.cgRect, for: id)
        guard applied else {
            if record.isMinimized { _ = AXUI.setMinimized(true, of: record.element) }
            NSSound.beep()
            return
        }
        placed.insert(id)
        remaining.removeFirst()
        if coordinator.preferences.continueSnapSuggestions, !remaining.isEmpty {
            registry.raise(id)
            presentNext()
        } else {
            dismiss()
        }
        if panel == nil { registry.focus(id) }
    }

    private func movePage(_ delta: Int) {
        guard let model, (0 ..< model.pages).contains(model.page + delta) else { return }
        model.selected = (model.page + delta) * model.layout.capacity
        loadPage()
    }

    private func key(_ code: UInt16) {
        guard let model else { return }
        switch code {
        case 53: dismiss()
        case 36, 76: choose(candidates[model.selected].id)
        default:
            let page = model.page
            model.selected = model.layout.nextIndex(from: model.selected, key: code, count: model.count)
            if page != model.page { loadPage() }
        }
    }

    private func makePanel() -> SuggestionPanel {
        let window = SuggestionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.acceptsMouseMovedEvents = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .floating
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        window.onKey = { [weak self] code in self?.key(code) }
        panel = window
        coordinator?.registry.deferAutomaticRefresh = { [weak window] in window?.isTrackingMovement == true }
        coordinator?.setSuggestionTracking(true)
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.dismiss()
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if event.window !== self?.panel { self?.dismiss() }
            return event
        }) { monitors.append(monitor) }
        return window
    }
}
