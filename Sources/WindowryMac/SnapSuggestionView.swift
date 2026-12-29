// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import AppKit
import Observation
import SwiftUI
import WindowryKit

@MainActor @Observable
final class SnapSuggestionModel {
    @MainActor @Observable
    final class Item: Identifiable {
        let id: UUID
        let title: String
        let app: String
        let icon: NSImage
        let minimized: Bool
        var thumbnail: NSImage?
        var isSelected = false
        @ObservationIgnored var hitFrame = CGRect.zero

        init(_ record: WindowRegistry.WindowRecord, icon: NSImage, thumbnail: NSImage?) {
            id = record.id
            title = record.displayTitle
            app = record.appName
            self.icon = icon
            minimized = record.isMinimized
            self.thumbnail = thumbnail
        }
    }

    let layout: SnapSuggestionLayout
    let destination: SnapPreset
    let count: Int
    var items: [Item] = [] {
        didSet {
            for (index, item) in items.enumerated() {
                item.isSelected = index == selected % layout.capacity
            }
        }
    }

    /// Only the two affected cards need to redraw when the pointer crosses a boundary.
    @ObservationIgnored var selected = 0 {
        didSet {
            guard selected != oldValue else { return }
            let nextPage = selected / layout.capacity
            if nextPage != page {
                page = nextPage
                return // loadPage replaces the visible items.
            }
            let previous = oldValue % layout.capacity
            let current = selected % layout.capacity
            if items.indices.contains(previous) { items[previous].isSelected = false }
            if items.indices.contains(current) { items[current].isSelected = true }
        }
    }

    private(set) var page = 0
    var pages: Int { (count + layout.capacity - 1) / layout.capacity }
    var pick: ((UUID) -> Void)?
    var dismiss: (() -> Void)?
    var changePage: ((Int) -> Void)?

    @ObservationIgnored private var lastPointer: CGPoint?

    func pointerMoved(to point: CGPoint) {
        // A stationary cursor must never override arrow keys or page changes.
        guard point != lastPointer, items.allSatisfy({ !$0.hitFrame.isEmpty }) else { return }
        lastPointer = point
        guard let index = items.firstIndex(where: { $0.hitFrame.contains(point) }) else { return }
        let target = page * layout.capacity + index
        if target < count, selected != target { selected = target }
    }

    init(layout: SnapSuggestionLayout, destination: SnapPreset, count: Int) {
        self.layout = layout
        self.destination = destination
        self.count = count
    }
}

struct SnapSuggestionView: View {
    let model: SnapSuggestionModel

    var body: some View {
        let layout = model.layout
        let items = model.items
        VStack(spacing: UISpace.row) {
            HStack(spacing: UISpace.related) {
                Spacer(minLength: 0)
                if model.pages > 1 {
                    pageButton(-1)
                    Text("\(model.page + 1)/\(model.pages)")
                        .monospacedDigit().font(WindowryDesign.metadata)
                        .fixedSize()
                        .accessibilityLabel("Page \(model.page + 1) of \(model.pages)")
                    pageButton(1)
                }
                Button { model.dismiss?() } label: {
                    Image(systemName: "xmark")
                        .font(WindowryDesign.symbol)
                        .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss snap suggestions")
                .help("Dismiss (Esc)")
            }
            .frame(height: WindowryDesign.target)
            .padding(.leading, UISpace.related)

            // Centre partial rows as well as the last page. Only the visible page
            // exists in memory, so there are at most twelve buttons to lay out.
            VStack(spacing: UISpace.row) {
                ForEach(0 ..< ((items.count + layout.columns - 1) / layout.columns), id: \.self) { row in
                    HStack(spacing: UISpace.row) {
                        let start = row * layout.columns
                        let end = min(start + layout.columns, items.count)
                        ForEach(items[start ..< end]) { item in
                            SuggestionButton(model: model, item: item)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(UISpace.group)
        .frame(width: layout.size.width, height: layout.size.height)
        .background(Color.clear.contentShape(Rectangle()).onTapGesture { model.dismiss?() })
        .coordinateSpace(name: "suggestions")
        .suggestionSurface()
        .accessibilityLabel("Choose a window for \(model.destination.displayName)")
    }

    private func pageButton(_ offset: Int) -> some View {
        Button { model.changePage?(offset) } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .frame(width: WindowryDesign.target, height: WindowryDesign.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!(0 ..< model.pages).contains(model.page + offset))
        .accessibilityLabel(offset < 0 ? "Previous suggestions" : "Next suggestions")
    }
}

private struct SuggestionButton: View {
    let model: SnapSuggestionModel
    let item: SnapSuggestionModel.Item
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WindowryDesign.cardRadius, style: .continuous)
        let selected = item.isSelected
        Button { model.pick?(item.id) } label: {
            SuggestionCard(item: item)
                .frame(width: model.layout.cardSize.width, height: model.layout.cardSize.height)
                .background {
                    shape.fill(.white.opacity(selected ? 0.14 : 0.04))
                }
                .overlay {
                    shape.strokeBorder(
                        .white.opacity(selected ? (contrast == .increased ? 1 : 0.75) : (contrast == .increased ? 0.6 : 0.10)),
                        lineWidth: selected ? 2 : 1
                    )
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "checkmark.circle.fill")
                        .frame(height: SnapSuggestionLayout.titleHeight)
                        .padding(UISpace.related)
                        .opacity(selected ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("suggestions"))
        } action: { frame in
            item.hitFrame = frame
        }
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
        .accessibilityLabel(item.title == item.app ? item.app : "\(item.app), \(item.title)")
        .accessibilityValue(item.minimized ? "Minimized" : "")
        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
        .help(item.app == item.title ? item.title : "\(item.app) — \(item.title)")
    }
}

private struct SuggestionCard: View {
    let item: SnapSuggestionModel.Item
    var body: some View {
        VStack(spacing: UISpace.related) {
            HStack(spacing: UISpace.related) {
                Image(nsImage: item.icon).resizable().frame(width: 16, height: 16)
                Text(item.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 16)
            }
            .frame(height: SnapSuggestionLayout.titleHeight)
            SuggestionArtwork(item: item)
        }
        .padding(UISpace.related)
    }
}

/// Thumbnail capture completes asynchronously. Keep it independent of selection and labels.
private struct SuggestionArtwork: View {
    let item: SnapSuggestionModel.Item

    var body: some View {
        if let image = item.thumbnail {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: WindowryDesign.itemRadius, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: UISpace.tight) {
                Image(nsImage: item.icon).resizable().scaledToFit().frame(maxWidth: 64, maxHeight: 64)
                Text(item.minimized ? "\(item.app) · Minimized" : item.app)
                    .font(WindowryDesign.metadata).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: WindowryDesign.itemRadius))
        }
    }
}
