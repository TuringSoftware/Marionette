// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// Commands that can move between the strip and More, in priority order.
public enum ControlStripAction: Sendable, Hashable, CaseIterable {
    case zoom, files, mute, displays, quality
}

extension SessionModel {
    public var controlStripActions: Set<ControlStripAction> {
        var actions: Set<ControlStripAction> = [.zoom, .files]
        if features.audio.isAvailable { actions.insert(.mute) }
        if layout.displays.count > 1 || !availableExternalDisplayModes.isEmpty { actions.insert(.displays) }
        if !features.qualityPresets.isEmpty { actions.insert(.quality) }
        return actions
    }
}

public struct ControlStripActions: Sendable {
    public let inline: Set<ControlStripAction>
    public let overflow: Set<ControlStripAction>
    public let hasViewControls: Bool
    public let groupSpacing: CGFloat
    var totalSpacing: CGFloat { groupSpacing * (hasViewControls ? 2 : 1) }
    let buttonCount: Int

    init(available: Set<ControlStripAction>, space: CGFloat, stride: CGFloat, fullScreenButton: Bool, transferring: Bool) {
        var remaining = available
        // The progress indicator opens Files for the duration of a transfer.
        if transferring { remaining.remove(.files) }
        var buttons: Set<ControlStripAction> = []
        var count = 0
        for action in ControlStripAction.allCases where remaining.contains(action) {
            let cost = action == .zoom ? 2 : 1
            guard CGFloat(count + cost) * stride <= space else { break }
            buttons.insert(action)
            remaining.remove(action)
            count += cost
        }
        inline = buttons
        overflow = remaining
        buttonCount = count
        // Fit the commands first. Only the space left over goes to the dividers.
        hasViewControls = fullScreenButton || buttons.contains(.zoom)
        let spare = max(0, space - CGFloat(count) * stride)
        groupSpacing = min(8, spare / (hasViewControls ? 2 : 1))
    }

    public static func laptop(width: CGFloat, available: Set<ControlStripAction>, acceptsInput: Bool,
                              transferring: Bool) -> Self {
        // Reserve the connection title, keyboard and trackpad switch, padding and fixed buttons.
        // Each button takes 44 points plus the row's two-point spacing.
        let fixed = 310 + (acceptsInput ? 3 : 2) * 46 + (transferring ? 90 : 0)
        return Self(available: available, space: width - CGFloat(fixed), stride: 46,
                    fullScreenButton: false, transferring: transferring)
    }
}

/// A physical edge and a position in the space the toolbar can travel along it. A fraction keeps
/// the same corner or centre when the window changes size.
public struct ControlStripPosition: Sendable, Hashable {
    public let edge: DisplayEdge
    public let fraction: Double

    public init(edge: DisplayEdge, fraction: Double = 0.5) {
        self.edge = edge
        self.fraction = min(max(fraction, 0), 1)
    }
}

/// Geometry in stage points. A keyboard or fold can temporarily displace the toolbar without
/// overwriting where the person put it.
public struct ControlStripLayout: Sendable {
    public let bounds: CGRect
    public let edge: DisplayEdge
    public let vertical: Bool
    public let actions: ControlStripActions
    /// The system column can take the same buttons with narrower gaps.
    public let lengthWithoutSpacing: CGFloat
    public let frame: CGRect

    public init(bounds: CGRect, position: ControlStripPosition, collapsed: Bool, acceptsInput: Bool,
                windowed: Bool, transferring: Bool, availableActions: Set<ControlStripAction>) {
        self.bounds = bounds
        // Input mode, keyboard, More and the handle. Paste and full screen depend on the session.
        let count = (collapsed ? 1 : 4 + (acceptsInput ? 1 : 0) + (windowed ? 0 : 1)) + (transferring ? 1 : 0)
        let padding = collapsed ? 0 : 8
        let minimum = CGFloat(count * 36 + padding)
        let side = position.edge == .left || position.edge == .right
        if side && bounds.height < minimum && bounds.width > bounds.height {
            edge = .bottom
        } else if !side && bounds.width < minimum && bounds.height > bounds.width {
            edge = .right
        } else {
            edge = position.edge
        }
        vertical = edge == .left || edge == .right
        let available = vertical ? bounds.height : bounds.width
        let length = CGFloat(count * 44 + padding)
        actions = ControlStripActions(available: availableActions, space: collapsed ? 0 : available - length,
                                      stride: 44, fullScreenButton: !windowed && !collapsed, transferring: transferring)
        lengthWithoutSpacing = min(available, length + CGFloat(actions.buttonCount * 44))
        let extent = lengthWithoutSpacing + actions.totalSpacing
        let offset = (available - extent) * position.fraction
        if vertical {
            frame = CGRect(x: edge == .left ? bounds.minX : bounds.maxX - 44,
                           y: bounds.minY + offset, width: 44, height: extent)
        } else {
            frame = CGRect(x: bounds.minX + offset, y: edge == .top ? bounds.minY : bounds.maxY - 44,
                           width: extent, height: 44)
        }
    }

    /// While dragging the toolbar follows the finger without rotating under it.
    public func centre(translation: CGSize) -> CGPoint {
        let x = min(max(frame.minX + translation.width, bounds.minX), bounds.maxX - frame.width)
        let y = min(max(frame.minY + translation.height, bounds.minY), bounds.maxY - frame.height)
        return CGPoint(x: x + frame.width / 2, y: y + frame.height / 2)
    }

    /// Snap to the edge nearest the drop. Along the same axis keep the grab point under the finger.
    public func drop(at point: CGPoint, translation: CGSize) -> ControlStripPosition {
        let distances: [(DisplayEdge, CGFloat)] = [
            (.left, point.x - bounds.minX), (.right, bounds.maxX - point.x),
            (.top, point.y - bounds.minY), (.bottom, bounds.maxY - point.y),
        ]
        let target = distances.min { $0.1 < $1.1 }?.0 ?? edge
        let side = target == .left || target == .right
        let fraction: CGFloat
        if side != vertical {
            fraction = side ? (point.y - bounds.minY) / bounds.height : (point.x - bounds.minX) / bounds.width
        } else {
            let centre = centre(translation: translation)
            let travel = side ? bounds.height - frame.height : bounds.width - frame.width
            let offset = side ? centre.y - bounds.minY - frame.height / 2 : centre.x - bounds.minX - frame.width / 2
            fraction = travel > 0 ? offset / travel : 0.5
        }
        return ControlStripPosition(edge: target, fraction: fraction)
    }
}
