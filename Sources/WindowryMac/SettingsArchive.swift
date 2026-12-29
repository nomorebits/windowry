// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import WindowryKit

public extension Preferences {
    private struct Archive: Codable {
        var version: Int
        var workspace: WorkspaceOptions
        var mode: ManagementMode
        var innerGap: Double
        var outerGap: Double
        var minimumWidth: Double
        var minimumHeight: Double
        var windowBoundary: WindowBoundary
        var windowModifier: WindowModifier
        var centerNewWindows: Bool
        var exclusionRules: [ExclusionRule]
        var hideExcludedFromOverviews: Bool
        var switcherEnabled: Bool
        var switcherStyle: SwitcherStyle
        var snapSuggestionsEnabled: Bool
        var suggestMinimizedWindows: Bool
        var suggestOtherDisplays: Bool
        var continueSnapSuggestions: Bool
        var dragToEdgeSnapEnabled: Bool
        var dockPreviewEnabled: Bool
        var dockPreviewSize: DockPreviewSize
        var dockPreviewOnlyMultiWindow: Bool
        var dockClickAction: DockClickAction
        var shortcutConfiguration: ShortcutConfiguration

        var valid: Bool {
            guard version == 1, workspace.valid, (0 ... 24).contains(innerGap), (0 ... 48).contains(outerGap),
                  (120 ... 1600).contains(minimumWidth), (80 ... 1200).contains(minimumHeight),
                  Set(exclusionRules.map(\.id)).count == exclusionRules.count,
                  exclusionRules.allSatisfy({ WindowExclusionEngine.validate($0) == nil }),
                  shortcutConfiguration.schemaVersion == ShortcutConfiguration().schemaVersion else { return false }
            for (key, value) in shortcutConfiguration.overrides {
                guard let target = ShortcutTarget(storageKey: key) else { return false }
                if case let .custom(binding) = value {
                    guard binding.validation == .valid, shortcutConfiguration.conflict(for: binding, excluding: target) == nil else { return false }
                }
            }
            return true
        }
    }

    func exportSettings() throws -> Data {
        let archive = Archive(version: 1,
                              workspace: workspace,
                              mode: mode,
                              innerGap: innerGap,
                              outerGap: outerGap,
                              minimumWidth: minimumWidth,
                              minimumHeight: minimumHeight,
                              windowBoundary: windowBoundary,
                              windowModifier: windowModifier,
                              centerNewWindows: centerNewWindows,
                              exclusionRules: exclusionRules,
                              hideExcludedFromOverviews: hideExcludedFromOverviews,
                              switcherEnabled: switcherEnabled,
                              switcherStyle: switcherStyle,
                              snapSuggestionsEnabled: snapSuggestionsEnabled,
                              suggestMinimizedWindows: suggestMinimizedWindows,
                              suggestOtherDisplays: suggestOtherDisplays,
                              continueSnapSuggestions: continueSnapSuggestions,
                              dragToEdgeSnapEnabled: dragToEdgeSnapEnabled,
                              dockPreviewEnabled: dockPreviewEnabled,
                              dockPreviewSize: dockPreviewSize,
                              dockPreviewOnlyMultiWindow: dockPreviewOnlyMultiWindow,
                              dockClickAction: dockClickAction,
                              shortcutConfiguration: shortcutConfiguration)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(archive)
    }

    func importSettings(_ data: Data) throws {
        guard data.count <= 2_000_000, let archive = try? JSONDecoder().decode(Archive.self, from: data), archive.valid else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let callback = onChange
        onChange = nil
        workspace = archive.workspace
        mode = archive.mode
        innerGap = archive.innerGap
        outerGap = archive.outerGap
        minimumWidth = archive.minimumWidth
        minimumHeight = archive.minimumHeight
        windowBoundary = archive.windowBoundary
        windowModifier = archive.windowModifier
        centerNewWindows = archive.centerNewWindows
        exclusionRules = archive.exclusionRules
        hideExcludedFromOverviews = archive.hideExcludedFromOverviews
        switcherEnabled = archive.switcherEnabled
        switcherStyle = archive.switcherStyle
        snapSuggestionsEnabled = archive.snapSuggestionsEnabled
        suggestMinimizedWindows = archive.suggestMinimizedWindows
        suggestOtherDisplays = archive.suggestOtherDisplays
        continueSnapSuggestions = archive.continueSnapSuggestions
        dragToEdgeSnapEnabled = archive.dragToEdgeSnapEnabled
        dockPreviewEnabled = archive.dockPreviewEnabled
        dockPreviewSize = archive.dockPreviewSize
        dockPreviewOnlyMultiWindow = archive.dockPreviewOnlyMultiWindow
        dockClickAction = archive.dockClickAction
        shortcutConfiguration = archive.shortcutConfiguration
        onChange = callback
        callback?()
    }
}
