// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import WindowryKit
import WindowryMac

struct LayoutPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let report: LayoutApplyReport
    let monitors: [Monitor]
    let apply: () -> Void

    var body: some View {
        let apps = report.launchedApps.filter { ["wouldLaunch", "wouldReopen"].contains($0.outcome) }
        return VStack(alignment: .leading, spacing: UISpace.group) {
            Text(report.plan.recipeName).font(WindowryDesign.cardTitle)
            Text("Matched \(report.plan.moves.count) · Missing \(report.plan.missing.count)")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: UISpace.row) {
                    ForEach(report.plan.moves, id: \.placementID) { move in
                        let display = monitors.first { $0.display.id == move.displayID }?.display.name ?? "Display"
                        Text("\(move.appName) · \(move.windowTitle) → \(display), \(Int(move.target.width)) × \(Int(move.target.height)) pt")
                    }
                    ForEach(report.plan.missing, id: \.placementID) { missing in
                        Text(
                            "\(missing.reason == .missingDisplay ? "Display unavailable" : "Window missing") · \(missing.appName) · \(missing.title)"
                        )
                    }
                    ForEach(apps, id: \.bundleIdentifier) { app in
                        Text("\(app.outcome == "wouldReopen" ? "Would reopen" : "Would launch") \(app.appName)")
                    }
                    ForEach(Array(report.plan.warnings.enumerated()), id: \.offset) { _, warning in Text(warning) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120, maxHeight: 300)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply Layout") {
                    apply()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(report.plan.moves.isEmpty && apps.isEmpty)
            }
        }
        .padding(UISpace.page)
        .frame(width: 520)
    }
}
