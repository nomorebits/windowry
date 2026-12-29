// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import SwiftUI
import WindowryKit

/// A tab group to render as an overlay bar, produced by the coordinator after each Auto Flow reconcile.
struct TabBarOverlayInfo {
    let key: String
    let frame: Rect
    let group: TabGroup
}

@MainActor
final class TabBarModel: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id: UUID
        let title: String
        let appName: String
        let icon: NSImage
        let width: CGFloat
    }

    static let height: CGFloat = 36
    @Published private(set) var panelWidth: CGFloat = 96
    let key: String
    @Published var items: [Item] = []
    @Published var activeID: UUID?

    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onHover: ((UUID, Bool) -> Void)?
    var onNext: ((UUID) -> Void)?
    var onDragEnd: ((UUID, CGFloat) -> Void)?
    var onSplit: ((UUID) -> Void)?
    var onReorder: (([UUID]) -> Void)?

    init(key: String) {
        self.key = key
    }

    var preferredWidth: CGFloat {
        let tabs = items.reduce(CGFloat(0)) { $0 + $1.width } + CGFloat(max(items.count - 1, 0)) * UISpace.tight
        return max(96, tabs + 2 * UISpace.related)
    }

    var needsScrolling: Bool { preferredWidth > panelWidth }

    func update(items: [Item], active: UUID?, availableWidth: CGFloat = .greatestFiniteMagnitude) {
        if self.items != items { self.items = items }
        let width = max(1, min(availableWidth, preferredWidth))
        if panelWidth != width { panelWidth = width }
        if activeID != active { activeID = active }
    }

    /// A selection change does not invalidate the measured titles, icons or strip width.
    func select(_ id: UUID, members: [UUID]) -> Bool {
        guard items.lazy.map(\.id).elementsEqual(members), members.contains(id) else { return false }
        if activeID != id { activeID = id }
        return true
    }

    func canMove(_ id: UUID, by offset: Int) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        return items.indices.contains(index + offset)
    }

    func move(_ id: UUID, by offset: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }), items.indices.contains(index + offset) else { return }
        var order = items.map(\.id)
        order.swapAt(index, index + offset)
        onReorder?(order)
    }
}

/// Compact floating tab strip for one Auto Flow tab group.
struct TabBarView: View {
    @ObservedObject var model: TabBarModel

    var body: some View {
        Group {
            if model.needsScrolling {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { strip }
                        .onChange(of: model.activeID, initial: true) { _, id in
                            if let id { proxy.scrollTo(id) }
                        }
                        .onChange(of: model.panelWidth) {
                            if let id = model.activeID { proxy.scrollTo(id) }
                        }
                }
            } else {
                strip
            }
        }
        .frame(width: model.panelWidth, height: TabBarModel.height)
        .tabStripSurface()
    }

    private var strip: some View {
        HStack(spacing: UISpace.tight) {
            ForEach(model.items) { item in
                TabButton(model: model, item: item, selected: item.id == model.activeID)
            }
        }
        .padding(.horizontal, UISpace.related)
        .frame(height: TabBarModel.height)
    }
}

private struct TabButton: View {
    let model: TabBarModel
    let item: TabBarModel.Item
    let selected: Bool

    var body: some View {
        HStack(spacing: UISpace.tight) {
            Button { model.onSelect?(item.id) } label: {
                HStack(spacing: UISpace.tight) {
                    Image(nsImage: item.icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 16, height: 16)
                    Text(item.title.isEmpty ? item.appName : item.title)
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .frame(height: WindowryDesign.target)
                .contentShape(Rectangle())
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: UISpace.row)
                    .onChanged { _ in model.onHover?(item.id, false) }
                    .onEnded { model.onDragEnd?(item.id, $0.translation.width) }
            )
            .buttonStyle(.plain)
            .accessibilityLabel(item.title.isEmpty ? item.appName : item.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button {
                model.onClose?(item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close \(item.title.isEmpty ? item.appName : item.title)").help("Close window")
        }
        .padding(.horizontal, UISpace.related)
        .frame(width: item.width, height: TabBarModel.height - 2 * UISpace.tight)
        .background(
            RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.30) : Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.9) : Color.clear, lineWidth: 1)
        )
        .overlay(alignment: .bottom) {
            if selected { Capsule().fill(.white).frame(width: 24, height: 2) }
        }
        .onHover { model.onHover?(item.id, $0) }
        .onDisappear { model.onHover?(item.id, false) }
        .contextMenu {
            Button("Move Group to Next Display") { model.onNext?(item.id) }
            Button("Detach Tab") { model.onSplit?(item.id) }
            Divider()
            Button("Move Tab Left") { model.move(item.id, by: -1) }
                .disabled(!model.canMove(item.id, by: -1))
            Button("Move Tab Right") { model.move(item.id, by: 1) }
                .disabled(!model.canMove(item.id, by: 1))
        }
        .help((item.title.isEmpty ? item.appName : item.title) + " · Drag outside the strip to detach")
    }
}

/// Non-key panel so clicking tabs doesn't steal keyboard focus from the active window.
final class TabBarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Keeps one floating tab strip per tab group in sync with Auto Flow layouts.
@MainActor
final class TabBarOverlayController {
    private weak var coordinator: WindowryCoordinator?
    private var panels: [String: TabBarPanel] = [:]
    private var models: [String: TabBarModel] = [:]
    private var hostingViews: [String: NSHostingView<TabBarView>] = [:]

    init(coordinator: WindowryCoordinator) {
        self.coordinator = coordinator
    }

    private let interaction = PreviewInteraction()
    func clearPreview() { interaction.clear() }
    func hideAll() {
        interaction.clear()
        for panel in panels.values {
            panel.orderOut(nil)
        }
    }

    func select(_ id: UUID, in group: TabGroup) -> Bool {
        guard let model = models.values.first(where: { $0.items.first?.id == group.members.first }),
              panels[model.key]?.isVisible == true else { return false }
        return model.select(id, members: group.members)
    }

    func update(_ infos: [TabBarOverlayInfo]) {
        let keys = Set(infos.map(\.key))
        for key in Array(panels.keys) where !keys.contains(key) {
            interaction.clear()
            panels[key]?.orderOut(nil)
            panels.removeValue(forKey: key)
            models.removeValue(forKey: key)
            hostingViews.removeValue(forKey: key)
        }

        for info in infos {
            guard let coordinator else { continue }
            let records = info.group.members.compactMap { coordinator.registry.window($0) }
            guard !records.isEmpty else {
                panels[info.key]?.orderOut(nil)
                continue
            }

            let model = models[info.key] ?? makeModel(key: info.key)
            let items = records.enumerated().map { index, record -> TabBarModel.Item in
                let title = record.title.isEmpty ? record.appName : record.title
                if model.items.indices.contains(index) {
                    let previous = model.items[index]
                    if previous.id == record.id, previous.title == title, previous.appName == record.appName {
                        return previous
                    }
                }
                let width = min(200, max(112, CGFloat(title.count) * 6.6 + 68))
                let icon = NSRunningApplication(processIdentifier: record.pid)?.icon
                    ?? NSImage(named: NSImage.applicationIconName)
                    ?? NSImage(size: NSSize(width: 16, height: 16))
                return TabBarModel.Item(id: record.id, title: title, appName: record.appName, icon: icon, width: width)
            }
            let selectionChanged = model.activeID != info.group.active
            // Keep the leading title-bar controls reachable.
            let leadingInset = min(76, info.frame.width / 3)
            model.update(items: items, active: info.group.active, availableWidth: info.frame.width - leadingInset)
            let panel = panels[info.key] ?? makePanel(key: info.key, model: model)

            let width = model.panelWidth
            let axRect = Rect(x: info.frame.x + leadingInset, y: info.frame.y, width: width, height: TabBarModel.height)
            let cocoa = Displays.cocoaRect(fromAX: axRect.cgRect)
            if panel.frame == cocoa, panel.isVisible {
                if selectionChanged { panel.orderFrontRegardless() }
                continue
            }
            panel.setFrame(cocoa, display: true)
            hostingViews[info.key]?.frame = NSRect(origin: .zero, size: NSSize(width: width, height: TabBarModel.height))
            panel.orderFrontRegardless()
        }
    }

    private func makeModel(key: String) -> TabBarModel {
        let model = TabBarModel(key: key)
        model.onNext = { [weak self] id in self?.coordinator?.cycleDisplay(1, window: id) }
        model.onHover = { [weak self] id, inside in
            guard let self, let coordinator else { return }
            interaction.hover(id, inside: inside, coordinator: coordinator, enabled: coordinator.preferences.workspace.tabPeek, compact: true)
        }
        model.onSelect = { [weak self] id in
            _ = self?.coordinator?.activateTab(id)
        }
        model.onClose = { [weak self] id in
            _ = self?.coordinator?.closeTabWindow(id)
        }
        model.onDragEnd = { [weak self, weak model] id, offset in
            guard let self, let model, let panel = panels[key], panel.isVisible,
                  let from = model.items.firstIndex(where: { $0.id == id }) else { return }
            let point = NSEvent.mouseLocation
            if !panel.frame.insetBy(dx: -UISpace.section, dy: -UISpace.section).contains(point) {
                _ = coordinator?.splitTabOut(id, dropPoint: point)
                return
            }
            guard panel.frame.contains(point) else { return }
            let origin = model.items.prefix(from).reduce(CGFloat.zero) { $0 + $1.width + UISpace.tight }
            let destination = origin + model.items[from].width / 2 + offset
            var edge: CGFloat = 0
            let to = model.items.firstIndex(where: {
                edge += $0.width + UISpace.tight
                return destination < edge
            }) ?? (model.items.count - 1)
            guard from != to else { return }
            var order = model.items.map(\.id)
            order.insert(order.remove(at: from), at: to)
            model.onReorder?(order)
        }
        model.onSplit = { [weak self] id in
            _ = self?.coordinator?.splitTabOut(id)
        }
        model.onReorder = { [weak self] order in
            guard let anchor = order.first else { return }
            _ = self?.coordinator?.reorderTabs(containing: anchor, order: order)
        }
        models[key] = model
        return model
    }

    private func makePanel(key: String, model: TabBarModel) -> TabBarPanel {
        let panel = TabBarPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: TabBarView(model: model))
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: model.panelWidth, height: TabBarModel.height)
        host.wantsLayer = true
        panel.contentView = host
        hostingViews[key] = host
        panels[key] = panel
        return panel
    }
}
