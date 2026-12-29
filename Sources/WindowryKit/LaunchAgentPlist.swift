// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation

/// Pure builder for Windowry's per-user LaunchAgent property list.
public enum LaunchAgentPlist {
    public static let label = windowryBundleIdentifier

    public static func propertyList(executablePath: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive"
        ]
    }

    public static func data(executablePath: String) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: propertyList(executablePath: executablePath),
                                           format: .xml, options: 0)
    }
}
