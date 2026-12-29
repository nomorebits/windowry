// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits

import Foundation
import WindowryKit

/// All destinations use the same AX geometry as the original snap, including the outer margin.
struct SnapSuggestionLayout {
    static func remaining(after preset: SnapPreset) -> [SnapPreset] {
        let cells: [SnapPreset]
        switch preset {
        case .leftHalf, .rightHalf: cells = [.leftHalf, .rightHalf]
        case .topHalf, .bottomHalf: cells = [.topHalf, .bottomHalf]
        case .topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter:
            cells = [.topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter]
        case .leftThird, .centerThird, .rightThird: cells = [.leftThird, .centerThird, .rightThird]
        case .leftTwoThirds: return [.rightThird]
        case .rightTwoThirds: return [.leftThird]
        case .topLeftSixth, .topCenterSixth, .topRightSixth, .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth:
            cells = [.topLeftSixth, .topCenterSixth, .topRightSixth, .bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth]
        case .topEighth1, .topEighth2, .topEighth3, .topEighth4, .bottomEighth1, .bottomEighth2, .bottomEighth3,
             .bottomEighth4: cells = SnapPreset.eighths
        case .fill: return []
        }
        return cells.filter { $0 != preset }
    }

    static func includes(frame: CGRect, on display: DisplayInfo, screens: [DisplayInfo], acrossDisplays: Bool) -> Bool {
        if acrossDisplays { return true }
        // Minimized windows can report a zero frame. Don't guess which monitor owns them.
        if frame.isEmpty { return screens.count == 1 }
        let target = Rect(frame)
        let owner = screens.max { $0.frame.intersectionArea(with: target) < $1.frame.intersectionArea(with: target) }
        return owner?.id == display.id && display.frame.intersectionArea(with: target) > 0
    }

    static func matches(_ frame: CGRect, target: CGRect) -> Bool {
        // AX rounds fractional edges on displays with odd dimensions.
        abs(frame.minX - target.minX) <= 1 && abs(frame.minY - target.minY) <= 1 &&
            abs(frame.maxX - target.maxX) <= 1 && abs(frame.maxY - target.maxY) <= 1
    }

    let size: CGSize
    let columns: Int
    let rows: Int
    var capacity: Int { columns * rows }
    let cardSize: CGSize
    static let titleHeight: CGFloat = 20
    private static let cardChrome = titleHeight + 3 * UISpace.related
    private static let minimumCardWidth: CGFloat = 156

    init?(available: CGSize, count: Int) {
        guard count > 0, available.width >= 240, available.height >= 216 else { return nil }
        // SnapEngine already applies the configured outer margin to the destination.
        size = available
        let width = size.width - 2 * UISpace.group
        let height = size.height - 2 * UISpace.group - WindowryDesign.target - UISpace.row
        let gap = UISpace.row
        let maxColumns = min(4, max(1, Int((width + gap) / (Self.minimumCardWidth + gap))))
        let maxRows = min(3, max(1, Int((height + gap) / (128 + gap))))
        let visible = min(count, maxColumns * maxRows)

        // Fit the largest legible 16:10 previews without adding a page. A tall half
        // typically favours two columns, while the same windows in a wide area need more.
        var best = (columns: 1, rows: 1, size: CGSize.zero)
        for across in 1 ... min(visible, maxColumns) {
            let down = (visible + across - 1) / across
            guard down <= maxRows else { continue }
            let cellWidth = (width + gap) / CGFloat(across) - gap
            let cellHeight = (height + gap) / CGFloat(down) - gap
            let previewWidth = min(440, cellWidth - 2 * UISpace.related, (cellHeight - Self.cardChrome) * 1.6)
            if previewWidth > best.size.width - 2 * UISpace.related {
                best = (across, down, CGSize(width: min(cellWidth, max(Self.minimumCardWidth, previewWidth + 2 * UISpace.related)),
                                             height: min(cellHeight, previewWidth / 1.6 + Self.cardChrome)))
            }
        }
        columns = best.columns
        rows = best.rows
        cardSize = best.size
    }

    func nextIndex(from index: Int, key: UInt16, count: Int) -> Int {
        switch key {
        case 123: return max(0, index - 1)
        case 124: return min(count - 1, index + 1)
        case 125: return min(count - 1, index + columns)
        case 126: return max(0, index - columns)
        default: return index
        }
    }
}
