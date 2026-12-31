// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import WindowryKit

public struct DisplayProfile: Codable, Equatable {
    public var margin: Double
    public var gap: Double
    public var autoTile = true
    public init(margin: Double, gap: Double) { self.margin = margin; self.gap = gap }
}

public struct Monitor: Identifiable {
    public let id: String
    public let display: DisplayInfo
    public static func key(_ id: UInt32) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "display-\(id)" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

public enum MouseAction: String, Codable, CaseIterable {
    case none = "No action", focus = "Focus", close = "Close window", minimize = "Minimize", maximize = "Maximize or restore"
}

public enum SwitchKey: String, Codable, CaseIterable {
    case command = "Command", option = "Option", control = "Control"
    var flag: CGEventFlags {
        switch self {
        case .command: .maskCommand
        case .option: .maskAlternate
        case .control: .maskControl
        }
    }
}

public struct PlacementRule: Codable, Identifiable, Equatable {
    public enum Action: String, Codable, CaseIterable {
        case center = "Center", position = "Snap", size = "Set size", float = "Float", tile = "Tile", group = "Group with app", move = "Move to display"
    }

    public var id = UUID()
    public var bundle = ""
    public var pattern = ""
    public var action = Action.center
    public var destination = ""
    public var partner = ""
    public var preset = SnapPreset.leftHalf
    public var width = 900
    public var height = 600
    public var enabled = true
    public var minimumWidth = 0
    public var minimumHeight = 0
    public init() {}
    public var valid: Bool {
        !bundle.isEmpty && (pattern.isEmpty || WindowExclusionEngine.validatePattern(pattern) == nil) &&
            (120 ... 8192).contains(width) && (80 ... 8192).contains(height) &&
            (0 ... 8192).contains(minimumWidth) && (0 ... 8192).contains(minimumHeight) &&
            (action != .group || !partner.isEmpty) && (action != .move || !destination.isEmpty)
    }

    func matches(_ identifier: String, _ title: String) -> Bool {
        enabled && identifier == bundle && (pattern.isEmpty || title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil)
    }
}

public struct WorkspaceOptions: Codable, Equatable {
    public var profiles: [String: DisplayProfile] = [:]
    public var rules: [PlacementRule] = []
    public var switchKey = SwitchKey.command
    public var appKey = SwitchKey.command
    public var sticky = false
    public var previewWidth = 164
    // Older settings have no mode flag. Preserve widths customized before adaptive sizing.
    private var adaptivePreviewOverride: Bool?
    public var adaptivePreviews: Bool {
        get { adaptivePreviewOverride ?? (previewWidth == 164) }
        set { adaptivePreviewOverride = newValue }
    }

    public var showDelay = 190
    public var hideDelay = 190
    public var dockMiddle = MouseAction.none
    public var switchMiddle = MouseAction.none
    public var dockPeek = false
    public var switchPeek = false
    public var tabPeek = true
    public var restoreDisplays = true
    public init() {}
    var valid: Bool {
        (120 ... 280).contains(previewWidth) && (0 ... 2000).contains(showDelay) && (0 ... 2000).contains(hideDelay) &&
            rules.count <= 500 && Set(rules.map(\.id)).count == rules.count && rules.allSatisfy(\.valid) &&
            profiles.values.allSatisfy { (0 ... 48).contains($0.margin) && (0 ... 24).contains($0.gap) }
    }
}

struct DisplayRecovery {
    struct Placement {
        let key: String
        let normalized: NormalizedRect
    }

    var current: [UUID: Placement] = [:]
    var detached: [UUID: Placement] = [:]

    mutating func changes(connected: Set<String>, live: Set<UUID>) -> [UUID: Placement] {
        detached = detached.filter { live.contains($0.key) }
        for (id, placement) in current where live.contains(id) && !connected.contains(placement.key) && detached[id] == nil {
            detached[id] = placement
        }
        return detached.filter { connected.contains($0.value.key) }
    }

    mutating func acknowledge(_ id: UUID) {
        detached[id] = nil
        current[id] = nil
    }
}

extension TabGroup {
    static func merging(_ requested: [UUID], with groups: [TabGroup], active: UUID?) -> TabGroup {
        var seen = Set<UUID>()
        let members = (requested + groups.flatMap(\.members)).filter { seen.insert($0).inserted }
        return TabGroup(members: members, active: active)
    }
}
