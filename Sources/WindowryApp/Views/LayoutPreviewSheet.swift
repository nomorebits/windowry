// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import WindowryKit
import WindowryMac

struct LayoutPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var hovered: UUID?
    @FocusState private var focused: UUID?
    @AccessibilityFocusState private var spoken: UUID?

    private var highlighted: UUID? { hovered ?? spoken ?? focused }
    let report: LayoutApplyReport
    let monitors: [Monitor]
    let apply: () -> Void

    var body: some View {
        let apps = report.launchedApps.filter { ["wouldLaunch", "wouldReopen"].contains($0.outcome) }
        return VStack(alignment: .leading, spacing: UISpace.group) {
            Text(report.plan.recipeName).font(WindowryDesign.cardTitle)
            Text("Matched \(report.plan.moves.count) · Missing \(report.plan.missing.count)")
                .foregroundStyle(Color.settingsDetail)
            if !apps.isEmpty || !report.plan.warnings.isEmpty {
                HStack(spacing: UISpace.group) {
                    if !apps.isEmpty {
                        Label("Apps to open: \(apps.count)", systemImage: "app.badge")
                    }
                    if !report.plan.warnings.isEmpty {
                        Label("Warnings: \(report.plan.warnings.count)", systemImage: "exclamationmark.triangle")
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: UISpace.row) {
                    ForEach(monitors.filter { monitor in
                        report.plan.moves.contains { $0.displayID == monitor.display.id }
                    }) { monitor in
                        displayPreview(monitor.display)
                    }
                    ForEach(report.plan.moves, id: \.placementID) { move in
                        let display = monitors.first { $0.display.id == move.displayID }?.display.name ?? "Display"
                        Text(
                            "\(move.appName) · \(move.windowTitle) → \(display), \(Int(move.target.width)) × \(Int(move.target.height)) pt at (\(Int(move.target.x)), \(Int(move.target.y)))"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .focusable()
                        .focused($focused, equals: move.placementID)
                        .accessibilityFocused($spoken, equals: move.placementID)
                        .onHover { inside in
                            if inside {
                                hovered = move.placementID
                            } else if hovered == move.placementID {
                                hovered = nil
                            }
                        }
                    }
                    ForEach(report.plan.missing, id: \.placementID) { missing in
                        Text(
                            "\(missing.reason == .missingDisplay ? "Display unavailable" : "Window missing") · \(missing.appName) · \(missing.title)"
                        )
                    }
                    ForEach(report.launchedApps, id: \.bundleIdentifier) { app in
                        Text(app.summary)
                    }
                    ForEach(Array(report.plan.warnings.enumerated()), id: \.offset) { _, warning in Text(warning) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: focused) { hovered = nil }
            .onChange(of: spoken) { hovered = nil }
            .frame(minHeight: 120, maxHeight: 420)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(apps.isEmpty ? "Apply Layout" : "Open Apps and Apply") {
                    apply()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(report.plan.moves.isEmpty && apps.isEmpty)
            }
        }
        .padding(UISpace.page)
        .frame(width: 520)
    }

    private func displayPreview(_ display: DisplayInfo) -> some View {
        let area = display.visibleFrame
        let moves = report.plan.moves.filter { $0.displayID == display.id }
            .sorted { $0.target.width * $0.target.height > $1.target.width * $1.target.height }
        return VStack(alignment: .leading, spacing: UISpace.tight) {
            Text(display.name).font(.headline)
            Text("Point to a window or use Tab to highlight its position.").font(.caption).foregroundStyle(Color.settingsDetail)
            GeometryReader { proxy in
                let scale = min(proxy.size.width / max(1, area.width), proxy.size.height / max(1, area.height))
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                    ForEach(moves, id: \.placementID) { move in
                        let frame = move.target
                        let selected = highlighted == move.placementID
                        RoundedRectangle(cornerRadius: 4)
                            .fill(selected ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor))
                            .overlay {
                                Text(move.appName).font(.caption.bold()).lineLimit(1).foregroundStyle(selected ? Color.white : Color.primary)
                                    .padding(2)
                            }
                            .frame(width: frame.width * scale, height: frame.height * scale)
                            .clipped()
                            .zIndex(selected ? 1 : 0)
                            .offset(x: (frame.x - area.x) * scale, y: (frame.y - area.y) * scale)
                    }
                }
                .frame(width: area.width * scale, height: area.height * scale)
                .frame(maxWidth: .infinity)
            }
            .frame(height: 146)
            .accessibilityHidden(true)
        }
    }
}
