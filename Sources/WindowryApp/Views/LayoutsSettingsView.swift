// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import AppKit
import Combine
import SwiftUI
import WindowryKit
import WindowryMac

struct RecipePreview: Identifiable {
    let id: UUID
    let report: LayoutApplyReport
}

@MainActor
@Observable
final class LayoutEditorState {
    var newLayoutName = ""
    var newLayoutOpensApps = false
    var recipePreview: RecipePreview?
    var layoutOperationRunning = false
    var layoutMessage: String?
    var pendingReplaceLayout: String?
    var deleteRecipeID: UUID?
    var renameRecipeID: UUID?
    var renameText = ""
}

struct LayoutsSettingsView: View {
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var coordinator: WindowryCoordinator
    @Bindable var layouts: LayoutEditorState

    var body: some View {
        layoutsCard
    }

    // MARK: Layout Recipes

    private var layoutsCard: some View {
        SettingsCard(title: "Layout Recipes") {
            HStack(alignment: .top, spacing: UISpace.related) {
                Text("Save the current visible window arrangement as a local JSON recipe, then restore it when you need it.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsInfoButton(label: "About Layout Recipes", help: "How saving, applying and storing layouts works") {
                    Text("Layout Recipes").font(WindowryDesign.heading)
                    Text(
                        "Saving captures the current visible window arrangement as a local JSON file. Applying a recipe "
                            + "moves matching windows. If you enable Open missing apps, Windowry can launch apps or ask running apps to reopen a window."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                    Text("In Auto Flow, recipe windows become floating so the tiling engine doesn’t undo them.")
                        .font(WindowryDesign.detail)
                        .foregroundStyle(Color.settingsDetail)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(
                        "Layouts live in ~/Library/Application Support/Windowry/Layouts — one readable file each. "
                            + "From Terminal, `windowry layout apply <name> --dry-run` previews every move."
                    )
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if coordinator.layoutRecipes.isEmpty {
                Text("No saved layouts yet. Arrange your windows, name this one below and save.")
                    .font(WindowryDesign.detail)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Divider()
                VStack(alignment: .leading, spacing: UISpace.related) {
                    ForEach(coordinator.layoutRecipes) { recipe in
                        recipeRow(recipe)
                    }
                }
            }
            if !coordinator.layoutWarnings.isEmpty {
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    ForEach(coordinator.layoutWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(WindowryDesign.metadata)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider()
            HStack(spacing: UISpace.related) {
                TextField("New layout name", text: $layouts.newLayoutName)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 128, maxWidth: .infinity)
                    .onSubmit { requestSaveLayout() }
                    .accessibilityLabel("New layout name")
                Button("Save Current Layout") { requestSaveLayout() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!permissions.accessibilityTrusted)
                Button("Reveal Layouts Folder") { coordinator.revealLayoutsFolder() }
            }
            .controlSize(.small)
            HStack(spacing: UISpace.related) {
                Text("Open missing apps when applying this layout")
                Spacer(minLength: 0)
                Toggle("Open missing apps when applying this layout", isOn: $layouts.newLayoutOpensApps)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if coordinator.canUndoLayout {
                Button("Undo Last Layout") {
                    layouts.layoutOperationRunning = true
                    Task { @MainActor in
                        defer { layouts.layoutOperationRunning = false }
                        do {
                            layouts.layoutMessage = try await coordinator.undoLayoutRecipe()
                        } catch {
                            layouts.layoutMessage = error.localizedDescription
                        }
                    }
                }
                .disabled(layouts.layoutOperationRunning || !permissions.accessibilityTrusted)
            }
            if let message = layouts.layoutMessage {
                Text(message)
                    .font(WindowryDesign.metadata)
                    .foregroundStyle(Color.settingsDetail)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: $layouts.recipePreview) { preview in
            LayoutPreviewSheet(report: preview.report, monitors: coordinator.monitors) { applyPreview(preview) }
        }
        .alert("Replace layout?", isPresented: Binding(
            get: { layouts.pendingReplaceLayout != nil },
            set: { if !$0 { layouts.pendingReplaceLayout = nil } }
        )) {
            Button("Replace", role: .destructive) {
                if let name = layouts.pendingReplaceLayout {
                    layouts.pendingReplaceLayout = nil
                    saveCurrentLayout(named: name, replace: true)
                }
            }
            Button("Cancel", role: .cancel) { layouts.pendingReplaceLayout = nil }
        } message: {
            Text("A layout named “\(layouts.pendingReplaceLayout ?? "")” already exists. Overwrite it with the current arrangement?")
        }
        .alert("Delete layout recipe?", isPresented: Binding(
            get: { layouts.deleteRecipeID != nil },
            set: { if !$0 { layouts.deleteRecipeID = nil } }
        )) {
            Button("Delete", role: .destructive) {
                deleteRecipe()
            }
            Button("Cancel", role: .cancel) { layouts.deleteRecipeID = nil }
        } message: {
            Text("The saved layout file and any shortcut assigned to it will be removed. This cannot be undone.")
        }
    }

    @ViewBuilder
    private func recipeRow(_ recipe: LayoutRecipe) -> some View {
        let count = recipe.placements.count
        let displays = Set(recipe.placements.map(\.display.id)).count
        let countText = "\(count) window\(count == 1 ? "" : "s")"
        let displayText = "\(displays) display\(displays == 1 ? "" : "s")"
        let updatedText = recipe.updatedAt.formatted(date: .abbreviated, time: .shortened)
        if layouts.renameRecipeID == recipe.id {
            HStack(spacing: UISpace.related) {
                TextField("Layout name", text: $layouts.renameText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                    .onSubmit { commitRename(recipe) }
                Button("Save") { commitRename(recipe) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Cancel") {
                    layouts.renameRecipeID = nil
                    layouts.layoutMessage = nil
                }
                .controlSize(.small)
                Spacer(minLength: 0)
            }
        } else {
            HStack(alignment: .center, spacing: UISpace.related) {
                VStack(alignment: .leading, spacing: UISpace.tight) {
                    Text(recipe.name)
                        .font(WindowryDesign.heading)
                    Text("\(countText) · \(displayText) · updated \(updatedText)" + (recipe.launchMissingApps ? " · opens missing apps" : ""))
                        .font(WindowryDesign.metadata)
                        .foregroundStyle(Color.settingsDetail)
                }
                Spacer(minLength: UISpace.related)
                Button("Preview…") { previewRecipeFromSettings(recipe) }
                    .controlSize(.small)
                    .disabled(!permissions.accessibilityTrusted || layouts.layoutOperationRunning)
                Button("Rename") {
                    layouts.layoutMessage = nil
                    layouts.renameText = recipe.name
                    layouts.renameRecipeID = recipe.id
                }
                .controlSize(.small)
                Button("Delete") { layouts.deleteRecipeID = recipe.id }
                    .controlSize(.small)
            }
        }
    }

    private func requestSaveLayout() {
        guard let name = LayoutRecipeName.normalized(layouts.newLayoutName) else {
            layouts.layoutMessage = "A layout name must be 1–\(LayoutRecipeName.maximumLength) characters and cannot contain “/”, “:” or control characters."
            return
        }
        if let existing = coordinator.layoutRecipes.first(where: { LayoutRecipeName.matches($0.name, name) }) {
            layouts.pendingReplaceLayout = existing.name
            return
        }
        saveCurrentLayout(named: name, replace: false)
    }

    private func saveCurrentLayout(named name: String, replace: Bool) {
        do {
            let recipe = try coordinator.saveLayoutRecipe(named: name, replace: replace, launchMissingApps: layouts.newLayoutOpensApps)
            layouts.newLayoutName = ""
            layouts.layoutMessage = "Saved “\(recipe.name)” (\(recipe.placements.count) windows)."
        } catch {
            layouts.layoutMessage = error.localizedDescription
        }
    }

    private func commitRename(_ recipe: LayoutRecipe) {
        do {
            let renamed = try coordinator.renameLayoutRecipe(id: recipe.id, to: layouts.renameText)
            layouts.renameRecipeID = nil
            layouts.layoutMessage = "Renamed layout to “\(renamed.name)”."
        } catch {
            layouts.layoutMessage = error.localizedDescription
        }
    }

    private func deleteRecipe() {
        guard let id = layouts.deleteRecipeID else { return }
        layouts.deleteRecipeID = nil
        do {
            try coordinator.deleteLayoutRecipe(id: id)
            layouts.layoutMessage = "Layout deleted."
        } catch {
            layouts.layoutMessage = error.localizedDescription
        }
    }

    private func previewRecipeFromSettings(_ recipe: LayoutRecipe) {
        layouts.layoutOperationRunning = true
        Task { @MainActor in
            defer { layouts.layoutOperationRunning = false }
            do {
                let report = try await coordinator.applyLayoutRecipe(id: recipe.id, dryRun: true)
                layouts.recipePreview = RecipePreview(id: recipe.id, report: report)
            } catch { layouts.layoutMessage = error.localizedDescription
            }
        }
    }

    private func applyPreview(_ preview: RecipePreview) {
        layouts.recipePreview = nil
        layouts.layoutOperationRunning = true
        Task { @MainActor in
            defer { layouts.layoutOperationRunning = false }
            do {
                let result = try await coordinator.applyLayoutRecipe(id: preview.id)
                let details = result.failures + result.adjustments + result.launchedApps.map(\.summary)
                layouts.layoutMessage = (["Moved \(result.movedCount) · Missing \(result.plan.missing.count)"] + details)
                    .joined(separator: "\n")
            } catch { layouts.layoutMessage = error.localizedDescription
            }
        }
    }
}
