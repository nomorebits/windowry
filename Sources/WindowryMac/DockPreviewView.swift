// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Observation
import SwiftUI
import WindowryKit

/// State for the Dock hover preview panel.
@MainActor
@Observable
final class DockPreviewModel {
    @MainActor @Observable
    final class Item: Identifiable {
        let id: UUID
        let title: String
        var isMinimized: Bool
        var thumbnail: NSImage?

        init(id: UUID, title: String, isMinimized: Bool, thumbnail: NSImage? = nil) {
            self.id = id
            self.title = title
            self.isMinimized = isMinimized
            self.thumbnail = isMinimized ? nil : thumbnail
        }

        var displayTitle: String { title.isEmpty ? "Untitled window" : title }
    }

    private(set) var items: [Item] = []
    private(set) var appName: String = ""
    private(set) var appIcon: NSImage?
    private(set) var size: DockPreviewSize = .standard
    private(set) var showsCaptureHint = false
    private(set) var panelWidth: CGFloat = 320

    private(set) var canHideApp = true
    private(set) var canQuitApp = true

    @ObservationIgnored private var cardFrames: [UUID: CGRect] = [:]
    var onCardGeometryChanged: (() -> Void)?

    func setCardFrame(_ frame: CGRect?, for id: UUID) {
        guard cardFrames[id] != frame else { return }
        cardFrames[id] = frame
        onCardGeometryChanged?()
    }

    func card(at point: CGPoint) -> UUID? {
        items.first { cardFrames[$0.id]?.contains(point) == true }?.id
    }

    var onActivate: ((UUID) -> Void)?
    var onMinimize: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onMaximize: ((UUID) -> Void)?
    var onFullScreen: ((UUID) -> Void)?
    var onHideApp: (() -> Void)?
    var onQuitApp: (() -> Void)?
    var onPanelHoverChanged: ((Bool) -> Void)?

    var cardWidth: CGFloat { min(size.cardWidth, max(1, panelWidth - 2 * UISpace.row)) }
    var thumbnailHeight: CGFloat { (cardWidth * 0.60).rounded() }
    var cardHeight: CGFloat { thumbnailHeight + 32 }
    var headerHeight: CGFloat { 48 }
    var hintHeight: CGFloat { showsCaptureHint ? 40 : 0 }
    var panelHeight: CGFloat { headerHeight + cardHeight + UISpace.row + hintHeight }

    func configure(appName: String, appIcon: NSImage?, items: [Item], size: DockPreviewSize,
                   showsCaptureHint: Bool, canHideApp: Bool, canQuitApp: Bool)
    {
        if showsCaptureHint {
            for item in items where item.thumbnail != nil { item.thumbnail = nil }
        }
        self.appName = appName
        if self.appIcon !== appIcon { self.appIcon = appIcon }
        // Preserve observed cards across registry refreshes with the same windows.
        if self.items.elementsEqual(items, by: { $0.id == $1.id && $0.title == $1.title }) {
            for (card, next) in zip(self.items, items) {
                card.isMinimized = next.isMinimized
                if card.thumbnail !== next.thumbnail { card.thumbnail = next.thumbnail }
            }
        } else {
            self.items = items
        }
        self.size = size
        self.showsCaptureHint = showsCaptureHint
        self.canHideApp = canHideApp
        self.canQuitApp = canQuitApp
    }

    func markMinimized(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isMinimized = true
        items[index].thumbnail = nil
    }

    func clear() {
        items = []
        cardFrames.removeAll()
        appName = ""
        appIcon = nil
        showsCaptureHint = false
    }

    func updateThumbnails(_ images: [UUID: NSImage]) {
        guard !images.isEmpty, !showsCaptureHint else { return }
        for item in items where !item.isMinimized {
            if let image = images[item.id], item.thumbnail !== image {
                item.thumbnail = image
            }
        }
    }

    /// Computes the panel size, shrinking the visible width (with horizontal scrolling) when needed.
    func preferredSize(maxWidth: CGFloat) -> CGSize {
        let cardCount = max(items.count, 1)
        let rowWidth = CGFloat(cardCount) * size.cardWidth + CGFloat(cardCount - 1) * UISpace.related + 2 * UISpace.row
        let natural = max(rowWidth, showsCaptureHint ? 332 : 264)
        panelWidth = max(1, min(natural, maxWidth))
        return CGSize(width: panelWidth, height: panelHeight)
    }
}

/// Floating glass panel listing the hovered Dock app's windows.
struct DockPreviewView: View {
    let model: DockPreviewModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: UISpace.related) {
                    ForEach(model.items) { item in
                        card(item)
                    }
                }
                // Center the row when it is narrower than the panel (single card).
                // A horizontal ScrollView proposes nil width, so maxWidth: .infinity would
                // collapse to the row's ideal width; an explicit minimum keeps the row at
                // least as wide as the panel interior. When the cards overflow, the HStack's
                // ideal width wins and the row scrolls as before.
                .frame(minWidth: max(0, model.panelWidth - 2 * UISpace.row), alignment: .center)
                .padding(.horizontal, UISpace.row)
            }
            .frame(width: model.panelWidth, height: model.cardHeight)
            .padding(.bottom, UISpace.row)

            if model.showsCaptureHint {
                HStack(spacing: UISpace.related) {
                    Image(systemName: "photo.on.rectangle")
                    Text("Enable Screen Recording for live previews.")
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .font(WindowryDesign.metadata)
                .foregroundStyle(.secondary)
                .padding(.horizontal, UISpace.group)
                .frame(width: model.panelWidth, height: model.hintHeight)
            }
        }
        .frame(width: model.panelWidth, height: model.panelHeight, alignment: .top)
        .coordinateSpace(name: "dock-preview")
        .dockPreviewSurface()
        .onHover { inside in
            model.onPanelHoverChanged?(inside)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: UISpace.related) {
            if let icon = model.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: UISpace.tight) {
                Text(model.appName)
                    .font(WindowryDesign.heading)
                    .lineLimit(1)
                Text("\(model.items.count) window\(model.items.count == 1 ? "" : "s")")
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: UISpace.row)
            if model.canHideApp {
                headerButton(symbol: "eye.slash", help: "Hide \(model.appName)") {
                    model.onHideApp?()
                }
            }
            if model.canQuitApp {
                headerButton(symbol: "power", help: "Quit \(model.appName)") {
                    model.onQuitApp?()
                }
            }
        }
        .padding(.horizontal, UISpace.row)
        .frame(width: model.panelWidth, height: model.headerHeight)
    }

    private func headerButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help).help(help)
    }

    // MARK: Card

    private func card(_ item: DockPreviewModel.Item) -> some View {
        VStack(spacing: 0) {
            ZStack {
                DockPreviewArtwork(model: model, item: item)
                if item.isMinimized {
                    VStack(spacing: UISpace.related) {
                        Spacer(minLength: 0)
                        HStack(spacing: UISpace.tight) {
                            Image(systemName: "minus.circle.fill")
                            Text("Minimized")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, UISpace.related)
                        .padding(.vertical, UISpace.tight)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(UISpace.related)
                    }
                }
            }
            .frame(width: model.cardWidth, height: model.thumbnailHeight)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { model.onActivate?(item.id) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.displayTitle)
            .accessibilityValue(item.isMinimized ? "Minimized" : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.onActivate?(item.id) }

            HStack(spacing: UISpace.related) {
                HStack(spacing: UISpace.related) {
                    if let icon = model.appIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 15, height: 15)
                    }
                    Text(item.displayTitle)
                        .font(WindowryDesign.symbol)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { model.onActivate?(item.id) }.accessibilityHidden(true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.displayTitle)
                .accessibilityValue(item.isMinimized ? "Minimized" : "")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.onActivate?(item.id) }

                Button {
                    model.onMinimize?(item.id)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(WindowryDesign.symbol)
                        .foregroundStyle(item.isMinimized ? Color.secondary.opacity(0.4) : Color.secondary)
                        .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(item.isMinimized)
                .accessibilityLabel("Minimize \(item.displayTitle)").help("Minimize window")

                Button {
                    model.onClose?(item.id)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(WindowryDesign.symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(item.displayTitle)").help("Close window")
            }
            .padding(.horizontal, UISpace.related)
            .frame(width: model.cardWidth, height: 32)
        }
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(contrast == .increased ? 0.64 : 0.18), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .help(item.displayTitle)
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .named("dock-preview"))
        } action: { frame in
            model.setCardFrame(frame, for: item.id)
        }
        .onDisappear { model.setCardFrame(nil, for: item.id) }
        .contextMenu {
            Button("Bring Window Forward") { model.onActivate?(item.id) }
            Button("Maximize / Restore") { model.onMaximize?(item.id) }
            Button("Enter Full Screen") { model.onFullScreen?(item.id) }
            Divider()
            Button("Minimize") { model.onMinimize?(item.id) }
                .disabled(item.isMinimized)
            Button("Close Window") { model.onClose?(item.id) }
            Divider()
            if model.canHideApp {
                Button("Hide \(model.appName)") { model.onHideApp?() }
            }
            if model.canQuitApp {
                Button("Quit \(model.appName)") { model.onQuitApp?() }
            }
        }
    }
}

/// Observe image changes here so updating one thumbnail leaves the glass panel and controls intact.
private struct DockPreviewArtwork: View {
    let model: DockPreviewModel
    let item: DockPreviewModel.Item

    var body: some View {
        if let thumbnail = item.thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: model.cardWidth, height: model.thumbnailHeight)
                .background(Color.black.opacity(0.45))
        } else {
            fallbackArtwork
        }
    }

    private var fallbackArtwork: some View {
        ZStack {
            LinearGradient(
                colors: [Color.white.opacity(0.11), Color.white.opacity(0.035)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if let icon = model.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 58, height: 58)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            } else {
                Image(systemName: "macwindow")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: model.cardWidth, height: model.thumbnailHeight)
    }
}

/// Non-activating panel: clicking a card must never make Windowry the active app.
final class DockPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
