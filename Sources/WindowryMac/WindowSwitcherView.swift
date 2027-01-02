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

/// State for one Window Switcher session.
@MainActor
final class WindowSwitcherModel: ObservableObject {
    struct Item: Identifiable {
        let id: UUID
        let pid: pid_t
        let appName: String
        let title: String
        let isMinimized: Bool
        let icon: NSImage
        var thumbnail: NSImage?

        var displayTitle: String { title.isEmpty ? appName : title }
    }

    @Published private(set) var items: [Item] = []
    @Published var selectedIndex: Int = 0 { didSet { onSelection?(selectedItem?.id) } }
    var onSelection: ((UUID?) -> Void)?
    var onCard: ((UUID, Bool) -> Void)?
    @Published var query: String = "" {
        didSet {
            guard !suppressFilter, oldValue != query else { return }
            applyFilter()
        }
    }

    @Published private(set) var style: SwitcherStyle = .horizontal

    private var allItems: [Item] = []
    private var indexByID: [UUID: Int] = [:]
    private(set) var gridColumns = 5
    private var bounds = CGSize(width: 1024, height: 768)
    private var searchIndex: WindowSearch.Index?
    private var suppressFilter = false

    /// Set by the controller; invoked when a card/row is clicked.
    var onCommit: ((UUID) -> Void)?

    var selectedItem: Item? {
        guard items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }

    var previewsEnabled = false
    var manualTileWidth: CGFloat?
    private var maximumTileWidth: CGFloat = 164

    static func adaptiveWidth(count: Int, availableGrid: CGFloat) -> CGFloat {
        let target: CGFloat = switch count {
        case ...3: 240
        case 4 ... 5: 216
        case 6 ... 10: 196
        default: 180
        }
        // Keep the old grid density on narrow screens, allowing fewer columns below 164 pt.
        let columns = CGFloat(max(1, min(count, 5)))
        let fittingWidth = ((availableGrid + UISpace.row) / columns - UISpace.row).rounded(.down)
        return min(target, max(164, fittingWidth))
    }

    var thumbnailHeight: CGFloat { tileWidth * 92 / 164 }
    var tileHeight: CGFloat { thumbnailHeight + 2 * UISpace.related }
    let rowHeight: CGFloat = 52
    let searchHeight: CGFloat = 40
    var tileWidth: CGFloat { min(maximumTileWidth, max(1, bounds.width - 2 * UISpace.section)) }
    var thumbnailWidth: CGFloat { max(1, tileWidth - 2 * UISpace.related) }

    var fitsSingleRow: Bool {
        items.count <= gridColumns &&
            tileHeight + 2 * (UISpace.section + UISpace.tight) <= bounds.height &&
            tileWidth <= bounds.width - 2 * UISpace.section
    }

    var preferredSize: CGSize {
        let inset = 2 * UISpace.section
        let width: CGFloat
        let height: CGFloat
        switch style {
        case .horizontal:
            let rows = max(1, (allItems.count + gridColumns - 1) / gridColumns)
            width = max(380, CGFloat(gridColumns) * tileWidth + CGFloat(gridColumns - 1) * UISpace.row + inset)
            let grid = CGFloat(rows) * tileHeight + CGFloat(rows - 1) * UISpace.row
            height = grid + inset + 2 * UISpace.tight
        case .vertical:
            let rows = min(max(allItems.count, 1), 8)
            let list = CGFloat(rows) * rowHeight + CGFloat(rows - 1) * UISpace.tight
            width = 620
            height = list + inset + searchHeight + UISpace.row
        }
        return CGSize(width: min(width, bounds.width), height: min(height, bounds.height))
    }

    func configure(items: [Item], style: SwitcherStyle, backward: Bool, available: CGSize) {
        self.style = style
        allItems = items
        indexByID = Dictionary(uniqueKeysWithValues: items.indices.map { (items[$0].id, $0) })
        bounds = CGSize(width: max(1, available.width - 2 * UISpace.group), height: max(1, available.height - 2 * UISpace.group))
        let availableGrid = bounds.width - 2 * UISpace.section
        maximumTileWidth = manualTileWidth ?? Self.adaptiveWidth(count: items.count, availableGrid: availableGrid)
        let capacity = Int((availableGrid + UISpace.row) / (maximumTileWidth + UISpace.row))
        gridColumns = max(1, min(5, items.count, capacity))
        searchIndex = nil
        suppressFilter = true
        query = ""
        suppressFilter = false
        self.items = items
        if items.isEmpty {
            selectedIndex = 0
        } else if backward {
            selectedIndex = items.count - 1
        } else {
            // The most recent window is index 0; start on the next one so releasing ⌘ switches.
            selectedIndex = items.count > 1 ? 1 : 0
        }
    }

    /// A reusable hosting view must not retain a previous session's titles or images.
    func clearSession() {
        allItems.removeAll()
        indexByID.removeAll()
        items.removeAll()
        searchIndex = nil
        query = ""
        selectedIndex = 0
    }

    func updateThumbnails(_ images: [UUID: NSImage]) {
        guard !images.isEmpty else { return }
        var changed = false
        for (id, image) in images {
            guard let index = indexByID[id], allItems[index].thumbnail !== image else { continue }
            allItems[index].thumbnail = image
            changed = true
        }
        guard changed else { return }
        if style == .horizontal || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items = allItems
            return
        }
        // Preserve search order and selection. Hidden matches only need the backing store updated.
        var visible = items
        var visibleChanged = false
        for index in visible.indices {
            guard let image = images[visible[index].id], visible[index].thumbnail !== image else { continue }
            visible[index].thumbnail = image
            visibleChanged = true
        }
        if visibleChanged { items = visible }
    }

    func clearQuery() {
        query = ""
    }

    func move(_ direction: SwitcherDirection) {
        guard !items.isEmpty else { return }
        let count = items.count
        var next = selectedIndex
        switch style {
        case .vertical:
            switch direction {
            case .next, .down, .right: next += 1
            case .previous, .up, .left: next -= 1
            }
        case .horizontal:
            switch direction {
            case .next, .right: next += 1
            case .previous, .left: next -= 1
            case .up, .down:
                let row = selectedIndex / gridColumns
                let column = selectedIndex % gridColumns
                let rows = (count + gridColumns - 1) / gridColumns
                let target = (row + (direction == .down ? 1 : -1) + rows) % rows
                next = min(target * gridColumns + column, count - 1)
            }
        }
        selectedIndex = ((next % count) + count) % count
    }

    func pick(_ id: UUID) {
        onCommit?(id)
    }

    private func applyFilter() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if style == .vertical, !trimmed.isEmpty {
            if searchIndex == nil {
                searchIndex = WindowSearch.Index(allItems.map { SearchCandidate(id: $0.id, title: $0.title, appName: $0.appName) })
            }
            let ranked = searchIndex?.rank(query: trimmed) ?? []
            let byID = Dictionary(uniqueKeysWithValues: allItems.map { ($0.id, $0) })
            items = ranked.compactMap { byID[$0.id] }
        } else {
            items = allItems
        }
        selectedIndex = 0
    }
}

/// SwiftUI overlay shown in the switcher panel: horizontal thumbnail grid or vertical searchable list.
struct WindowSwitcherView: View {
    @ObservedObject var model: WindowSwitcherModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        content
            .frame(width: model.preferredSize.width, height: model.preferredSize.height)
            .windowryPanel()
            // Show cached cards on the first frame and replace each capture immediately.
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .onAppear {
                if model.style == .vertical {
                    DispatchQueue.main.async { searchFocused = true }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.style == .vertical {
            verticalContent
        } else {
            horizontalContent
        }
    }

    // MARK: Horizontal thumbnails

    private var horizontalContent: some View {
        Group {
            if model.fitsSingleRow {
                HStack(spacing: UISpace.row) { cards }
                    .padding(.vertical, UISpace.tight)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.fixed(model.tileWidth), spacing: UISpace.row), count: model.gridColumns),
                            spacing: UISpace.row
                        ) { cards }
                            .padding(.vertical, UISpace.tight)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: model.selectedItem?.id, initial: true) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .padding(UISpace.section)
    }

    private var cards: some View {
        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
            card(item, selected: index == model.selectedIndex)
                .id(item.id)
                .contentShape(RoundedRectangle(cornerRadius: WindowryDesign.cardRadius, style: .continuous))
                .onTapGesture { model.pick(item.id) }
                .switcherHover(item.id, action: model.onCard)
                .switcherAccessibility(item, selected: index == model.selectedIndex) { model.pick(item.id) }
        }
    }

    private func card(_ item: WindowSwitcherModel.Item, selected: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            if model.previewsEnabled, !item.isMinimized {
                // Keep the badge anchored while the screenshot appears underneath it.
                ZStack {
                    if let thumbnail = item.thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .scaledToFit()
                            .transition(.identity)
                    }
                }
                .frame(width: model.thumbnailWidth, height: model.thumbnailHeight)
                .clipShape(RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous))
                Image(nsImage: item.icon)
                    .resizable()
                    .frame(width: 28, height: 28)
            } else {
                Image(nsImage: item.icon)
                    .resizable()
                    .frame(width: 48, height: 48)
                    .frame(width: model.thumbnailWidth, height: model.thumbnailHeight)
                if item.isMinimized {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(UISpace.related)
        .frame(width: model.tileWidth, height: model.tileHeight)
        .background(
            RoundedRectangle(cornerRadius: WindowryDesign.cardRadius, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.30) : Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WindowryDesign.cardRadius, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.10), lineWidth: selected ? 2 : 1)
        )
        .overlay(alignment: .topTrailing) {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.black, .white)
                    .padding(UISpace.row)
            }
        }
    }

    // MARK: Vertical searchable list

    private var verticalContent: some View {
        VStack(spacing: UISpace.row) {
            HStack(spacing: UISpace.related) {
                Image(systemName: "magnifyingglass")
                    .font(WindowryDesign.heading)
                    .foregroundStyle(.secondary)
                TextField("Search windows or apps", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit {
                        if let item = model.selectedItem { model.pick(item.id) }
                    }
                if !model.query.isEmpty {
                    Button {
                        model.clearQuery()
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(
                            width: WindowryDesign.target,
                            height: WindowryDesign.target
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, UISpace.row)
            .frame(height: model.searchHeight)
            .background(RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous).fill(Color.white.opacity(0.10)))
            .overlay(
                RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )

            if model.items.isEmpty {
                Spacer(minLength: 0)
                Text("No windows match “\(model.query)”").lineLimit(2)
                    .font(WindowryDesign.detail)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: UISpace.tight) {
                            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                                row(item, selected: index == model.selectedIndex)
                                    .id(item.id)
                                    .contentShape(RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous))
                                    .onTapGesture { model.pick(item.id) }
                                    .switcherHover(item.id, action: model.onCard)
                                    .switcherAccessibility(item, selected: index == model.selectedIndex) { model.pick(item.id) }
                            }
                        }
                    }
                    .onChange(of: model.selectedItem?.id, initial: true) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .padding(UISpace.section)
    }

    private func row(_ item: WindowSwitcherModel.Item, selected: Bool) -> some View {
        HStack(spacing: UISpace.row) {
            ZStack {
                RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous).fill(Color.white.opacity(0.06))
                if let thumbnail = item.thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous))
                } else {
                    Image(nsImage: item.icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 26, height: 26)
                }
            }
            .frame(width: 76, height: 44)
            .clipped()

            VStack(alignment: .leading, spacing: UISpace.tight) {
                Text(item.displayTitle)
                    .truncationMode(.middle)
                    .font(WindowryDesign.heading)
                    .lineLimit(1)
                Text(item.appName + (item.isMinimized ? " · Minimized" : ""))
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if selected { Image(systemName: "checkmark") }
        }
        .padding(.horizontal, UISpace.related)
        .frame(height: model.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.30) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.85) : Color.clear, lineWidth: 1.5)
        )
    }
}

private extension View {
    @ViewBuilder
    func switcherHover(_ id: UUID, action: ((UUID, Bool) -> Void)?) -> some View {
        if let action {
            onHover { action(id, $0) }
        } else {
            self
        }
    }

    func switcherAccessibility(_ item: WindowSwitcherModel.Item, selected: Bool, pick: @escaping () -> Void) -> some View {
        help(item.displayTitle)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.title.isEmpty ? item.appName : "\(item.appName), \(item.title)")
            .accessibilityValue(item.isMinimized ? "Minimized" : "")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { pick() }
    }
}
