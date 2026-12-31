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
            Text("The first enabled match applies when a window opens. Exclusions take priority.").foregroundStyle(.secondary)
            ForEach(preferences.workspace.rules) { rule in
                HStack {
                    Toggle(rule.bundle, isOn: Binding(get: { rule.enabled }, set: { enabled in
                        if let i = preferences.workspace.rules
                            .firstIndex(where: { $0.id == rule.id }) { preferences.workspace.rules[i].enabled = enabled }
                    }))
                    Text(rule.action.rawValue)
                    Spacer()
                    Menu {
                        Button("Move Up") { move(rule.id, by: -1) }.disabled(rule.id == preferences.workspace.rules.first?.id)
                        Button("Move Down") { move(rule.id, by: 1) }.disabled(rule.id == preferences.workspace.rules.last?.id)
                    } label: { Label("Rule priority", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly) }.fixedSize()
                    Button("Edit") { draft = rule; editing = true }
                    Button("Remove", role: .destructive) { preferences.workspace.rules.removeAll { $0.id == rule.id } }
                }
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
        .onChange(of: editing) {
            ruleTestResult = nil
            ruleTestWindow = nil
        }
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let i = preferences.workspace.rules.firstIndex(where: { $0.id == id }),
              preferences.workspace.rules.indices.contains(i + offset) else { return }
        preferences.workspace.rules.swapAt(i, i + offset)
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
        case .group: Text("This rule is inactive while tab grouping is unavailable.").foregroundStyle(.secondary)
        case .tile, .float: Text("Applies in Auto Flow.").foregroundStyle(.secondary)
        default: EmptyView()
        }
        dimensions("Minimum size (0 uses default)", width: $draft.minimumWidth, height: $draft.minimumHeight)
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
            Text(ruleTestResult).font(WindowryDesign.detail).foregroundStyle(.secondary)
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

struct InteractionSettings: View {
    @Binding var options: WorkspaceOptions
    let dock: Bool
    var body: some View {
        SettingsCard(title: dock ? "Hover and mouse" : "Keys and previews") {
            if dock {
                Stepper("Show after \(options.showDelay) ms", value: $options.showDelay, in: 0 ... 2000, step: 10)
                Stepper("Hide after \(options.hideDelay) ms", value: $options.hideDelay, in: 0 ... 2000, step: 10)
            } else {
                Picker("All windows · Tab", selection: $options.switchKey) { ForEach(SwitchKey.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Current app · `", selection: $options.appKey) { ForEach(SwitchKey.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Toggle("Keep horizontal switcher open until Return or click", isOn: $options.sticky)
                Toggle("Size horizontal previews automatically", isOn: $options.adaptivePreviews)
                if !options.adaptivePreviews {
                    Stepper("Horizontal preview width · \(options.previewWidth) pt", value: $options.previewWidth, in: 120 ... 280, step: 4)
                }
            }
            Picker("Middle click", selection: dock ? $options.dockMiddle : $options.switchMiddle) {
                ForEach(MouseAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Show desktop-sized window previews", isOn: dock ? $options.dockPeek : $options.switchPeek)
            Text("Window previews require Screen Recording access.").foregroundStyle(.secondary)
        }
    }
}

struct SettingsTransfer: View {
    let preferences: Preferences
    var body: some View {
        SettingsCard(title: "Transfer settings") {
            Text("Includes display profiles, shortcuts, app rules and exclusions. Recipes, login and macOS permissions stay on this Mac.")
                .foregroundStyle(.secondary)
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
