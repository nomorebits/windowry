// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

@MainActor final class PreviewInteraction {
    private var task: Task<Void, Never>?
    private var panel: NSPanel?
    private var monitor: Any?
    private var current: UUID?

    func clear() {
        task?.cancel()
        task = nil
        panel?.orderOut(nil)
        panel = nil
        current = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    }

    func hover(
        _ id: UUID,
        inside: Bool,
        coordinator: WindowryCoordinator?,
        enabled: Bool,
        compact: Bool = false,
        thumbnailService: WindowThumbnailService? = nil,
        middle: (() -> Void)? = nil
    ) {
        guard inside else { if current == id { clear() }; return }
        clear()
        current = id
        if let middle {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
                guard event.buttonNumber == 2 else { return event }
                middle()
                return nil
            }
        }
        guard enabled, coordinator?.permissions.screenRecordingTrusted == true else { return }
        task = Task { @MainActor [weak self, weak coordinator] in
            do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
            guard let coordinator, let record = coordinator.registry.window(id), record.isOnScreen, !coordinator.isHiddenFromOverviews(record),
                  coordinator.permissions.screenRecordingTrusted else { return }
            let service = thumbnailService ?? WindowThumbnailService(permissions: coordinator.permissions)
            if thumbnailService != nil {
                service.pruneCache(keeping: coordinator.registry.windows, screenRecording: true)
            }
            guard let image = await service.thumbnails(for: [record], longestSide: compact ? 440 : 1600)[id], !Task.isCancelled, let self,
                  current == id,
                  coordinator.permissions.screenRecordingTrusted else { return }
            var frame = Displays.cocoaRect(fromAX: record.frame)
            if compact {
                let mouse = NSEvent.mouseLocation
                guard let bounds = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.visibleFrame else { return }
                frame = CGRect(
                    x: min(bounds.maxX - 260, max(bounds.minX, mouse.x - 130)),
                    y: mouse.y - 200 < bounds.minY ? mouse.y + 32 : mouse.y - 200,
                    width: 260,
                    height: 168
                )
            }
            let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = compact ? .statusBar : NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
            window.ignoresMouseEvents = true
            window.backgroundColor = .windowBackgroundColor
            window.hasShadow = true
            let view = NSImageView(frame: CGRect(origin: .zero, size: frame.size))
            view.imageScaling = .scaleProportionallyUpOrDown
            view.image = image
            window.contentView = view
            panel = window
            window.orderFrontRegardless()
        }
    }
}
