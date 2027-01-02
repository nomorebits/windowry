// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers
import WindowryKit
import WindowryMac

struct WorkspaceSettings: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var coordinator: WindowryCoordinator
    @State private var ruleTestWindow: UUID?
    @State private var ruleTestResult: String?
    @State private var draft = PlacementRule()
    @State private var editing = false
    @State private var pendingRemoval: PlacementRule?

    var body: some View {
        SettingsCard(title: "Displays") {
            Toggle("Restore windows when a display reconnects in Snap Assist", isOn: $preferences.workspace.restoreDisplays)
            ForEach(coordinator.monitors) { monitor in
                let key = monitor.id
                let profile = Binding(
                    get: { preferences.workspace.profiles[key] ?? DisplayProfile(margin: preferences.outerGap, gap: preferences.innerGap) },
                    set: { preferences.workspace.profiles[key] = $0 }
                )
                DisclosureGroup(monitor.display.name) {
                    Toggle(
                        "Use custom spacing and tiling",
                        isOn: Binding(
                            get: { preferences.workspace.profiles[key] != nil },
                            set: { preferences.workspace.profiles[key] = $0 ? profile.wrappedValue : nil }
                        )
                    )
                    if preferences.workspace.profiles[key] != nil {
                        Stepper("Outer margin · \(Int(profile.wrappedValue.margin)) pt", value: profile.margin, in: 0 ... 48)
                        Stepper("Inner gap · \(Int(profile.wrappedValue.gap)) pt", value: profile.gap, in: 0 ... 24)
                        Toggle("Tile on this display in Auto Flow", isOn: profile.autoTile)
                    }
                }
            }
        }
        SettingsCard(title: "New window rules") {
            Text("The first enabled match applies when a window opens. Exclusions take priority.").foregroundStyle(Color.settingsDetail)
            ForEach(preferences.workspace.rules) { rule in
                RuleRow(rule: rule, rules: $preferences.workspace.rules, edit: {
                    draft = rule
                    editing = true
                }, remove: { pendingRemoval = rule })
            }
            if editing {
                editor
            } else {
                Button("Add Rule…") {
                    draft = PlacementRule()
                    editing = true
                }
                .disabled(preferences.workspace.rules.count >= 500)
            }
        }
        .alert("Remove window rule?", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { rule in
            Button("Remove", role: .destructive) {
                preferences.workspace.rules.removeAll { $0.id == rule.id }
                if draft.id == rule.id { editing = false }
            }
            Button("Cancel", role: .cancel) {}
        } message: { rule in
            Text("Remove the “\(rule.action.rawValue)” rule for \(RuleRow.name(for: rule.bundle))? This can’t be undone.")
        }
        .onChange(of: editing) {
            ruleTestResult = nil
            ruleTestWindow = nil
        }
    }

    @ViewBuilder private var editor: some View {
        Divider()
        HStack {
            TextField("App bundle identifier", text: $draft.bundle)
            Menu("Open Windows") {
                ForEach(coordinator.exclusionSeeds()) { seed in Button(seed.appName + " · " + seed.title) { draft.bundle = seed.bundleIdentifier } }
            }.fixedSize()
        }
        TextField("Window title pattern (optional regular expression)", text: $draft.pattern)
        Picker("Action", selection: $draft.action) { ForEach(
            PlacementRule.Action.allCases.filter { $0 != .group || draft.action == .group },
            id: \.self
        ) { Text($0.rawValue).tag($0) } }
        switch draft.action {
        case .position: Picker("Position", selection: $draft.preset) { ForEach(SnapPreset.allCases) { Text($0.displayName).tag($0) } }
        case .size: dimensions("Size", width: $draft.width, height: $draft.height)
        case .move: Picker("Display", selection: $draft.destination) {
                Text("Choose display").tag("")
                if !draft.destination.isEmpty,
                   !coordinator.monitors.contains(where: { $0.id == draft.destination }) { Text("Disconnected display").tag(draft.destination) }
                ForEach(coordinator.monitors) { Text($0.display.name).tag($0.id) }
            }
        case .group: Text("This rule is inactive while tab grouping is unavailable.").foregroundStyle(Color.settingsDetail)
        case .tile, .float: Text("Applies in Auto Flow.").foregroundStyle(Color.settingsDetail)
        default: EmptyView()
        }
        dimensions("Minimum size (0 uses default)", width: $draft.minimumWidth, height: $draft.minimumHeight)
        if draft.action == .size, draft.width < max(draft.minimumWidth, Int(preferences.minimumWidth)) || draft.height < max(
            draft.minimumHeight,
            Int(preferences.minimumHeight)
        ) {
            Text("Windowry will increase this size to meet the configured minimum. Test the rule to see the resulting size.")
                .font(WindowryDesign.detail).foregroundStyle(Color.settingsDetail)
        }
        if draft.action == .move, !draft.destination.isEmpty, !coordinator.monitors.contains(where: { $0.id == draft.destination }) {
            Text("This rule won’t move windows until the display reconnects.").font(WindowryDesign.detail).foregroundStyle(Color.settingsDetail)
        }
        if !draft.pattern.isEmpty,
           let problem = WindowExclusionEngine.validatePattern(draft.pattern) { Text(String(describing: problem)).foregroundStyle(.red) }
        Picker("Test window", selection: $ruleTestWindow) {
            Text("Choose an open window").tag(nil as UUID?)
            ForEach(coordinator.exclusionSeeds()) { seed in
                Text(seed.appName + " · " + seed.title).tag(Optional(seed.id))
            }
        }
        Button("Test on This Window") {
            if let id = ruleTestWindow { ruleTestResult = coordinator.testWindowRule(draft, on: id) }
        }
        .disabled(ruleTestWindow == nil || !draft.valid)
        .onChange(of: draft) { ruleTestResult = nil }
        .onChange(of: ruleTestWindow) { ruleTestResult = nil }
        if let ruleTestResult {
            Text(ruleTestResult).font(WindowryDesign.detail).foregroundStyle(Color.settingsDetail)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Button("Cancel") { editing = false }
            Button("Save Rule") {
                if let index = preferences.workspace.rules.firstIndex(where: { $0.id == draft.id }) {
                    preferences.workspace.rules[index] = draft
                } else {
                    preferences.workspace.rules.append(draft)
                }
                editing = false
            }.disabled(!draft.valid)
        }
    }

    private func dimensions(_ title: String, width: Binding<Int>, height: Binding<Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("Width", value: width, format: .number).frame(width: 72).accessibilityLabel(title + " width")
            Text("×")
            TextField("Height", value: height, format: .number).frame(width: 72).accessibilityLabel(title + " height")
        }
    }
}

private struct RuleRow: View {
    let rule: PlacementRule
    @Binding var rules: [PlacementRule]
    let edit: () -> Void
    let remove: () -> Void
    @State private var appName: String?

    static func name(for bundle: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return bundle }
        return FileManager.default.displayName(atPath: url.path)
    }

    var body: some View {
        let name = appName ?? rule.bundle
        let label = "\(name), \(rule.action.rawValue)"
        HStack(spacing: UISpace.related) {
            Toggle(isOn: Binding(get: { rule.enabled }, set: { enabled in
                if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index].enabled = enabled }
            })) {
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    Text(name).font(WindowryDesign.heading).lineLimit(1).truncationMode(.middle)
                    Text(rule.action.rawValue).foregroundStyle(Color.settingsDetail)
                    if !rule.pattern.isEmpty { Text(rule.pattern).lineLimit(1).truncationMode(.middle) }
                }
            }
            .help(rule.bundle)
            Spacer(minLength: 0)
            Menu {
                Button("Move Up") { move(rule.id, by: -1) }.disabled(rule.id == rules.first?.id)
                Button("Move Down") { move(rule.id, by: 1) }.disabled(rule.id == rules.last?.id)
            } label: { Label("Rule priority", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly) }
                .accessibilityLabel("Priority for \(label)")
                .fixedSize()
            Button("Edit", action: edit).accessibilityLabel("Edit rule for \(label)")
            Button("Remove…", role: .destructive, action: remove).accessibilityLabel("Remove rule for \(label)")
        }
        .task(id: rule.bundle) { appName = Self.name(for: rule.bundle) }
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let i = rules.firstIndex(where: { $0.id == id }),
              rules.indices.contains(i + offset) else { return }
        rules.swapAt(i, i + offset)
    }
}

struct InteractionSettings: View {
    @Binding var options: WorkspaceOptions
    let dock: Bool
    var style: SwitcherStyle = .horizontal
    var body: some View {
        SettingsCard(title: dock ? "Hover and mouse" : "Keys and previews") {
            if dock {
                Stepper("Show after \(options.showDelay) ms", value: $options.showDelay, in: 0 ... 2000, step: 10)
                Stepper("Hide after \(options.hideDelay) ms", value: $options.hideDelay, in: 0 ... 2000, step: 10)
            } else {
                Picker("All windows · Tab", selection: $options.switchKey) { ForEach(SwitchKey.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Current app · `", selection: $options.appKey) { ForEach(SwitchKey.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                if style == .horizontal {
                    Toggle("Keep horizontal switcher open until Return or click", isOn: $options.sticky)
                    Toggle("Size horizontal previews automatically", isOn: $options.adaptivePreviews)
                    if !options.adaptivePreviews {
                        Stepper("Horizontal preview width · \(options.previewWidth) pt", value: $options.previewWidth, in: 120 ... 280, step: 4)
                    }
                }
            }
            Picker("Middle click", selection: dock ? $options.dockMiddle : $options.switchMiddle) {
                ForEach(MouseAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Show desktop-sized window previews", isOn: dock ? $options.dockPeek : $options.switchPeek)
            Text("Window previews require Screen Recording access.").foregroundStyle(Color.settingsDetail)
        }
    }
}

struct SettingsTransfer: View {
    let preferences: Preferences
    var body: some View {
        SettingsCard(title: "Transfer settings") {
            Text("Includes display profiles, shortcuts, app rules and exclusions. Recipes, login and macOS permissions stay on this Mac.")
                .foregroundStyle(Color.settingsDetail)
            HStack {
                Button("Export…") { transfer(export: true) }
                Button("Import…") { transfer(export: false) }
            }
        }
    }

    private func transfer(export: Bool) {
        do {
            if export {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.json]
                panel.nameFieldStringValue = "Windowry.json"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try preferences.exportSettings().write(to: url, options: .atomic)
            } else {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.json]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                let alert = NSAlert()
                alert.messageText = "Replace current settings?"
                alert.informativeText = "Only import settings from someone you trust. This also replaces your rules and shortcuts."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Replace")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                try preferences.importSettings(file.read(upToCount: 2_000_001) ?? Data())
            }
        } catch { NSAlert(error: error).runModal() }
    }
}
