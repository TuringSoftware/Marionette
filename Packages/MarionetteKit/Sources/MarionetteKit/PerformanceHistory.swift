// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import CoreGraphics
public import RemoteDesktopCore

/// Fractions of the distance the panel can travel, so a larger panel grows into the stage.
public struct PerformancePosition: Sendable, Hashable {
    public let x: CGFloat
    public let y: CGFloat

    public static let topRight = Self(x: 1, y: 0)

    init(x: CGFloat, y: CGFloat) {
        self.x = min(1, max(0, x))
        self.y = min(1, max(0, y))
    }

    public func origin(in area: CGSize, panel: CGSize, translation: CGSize = .zero) -> CGPoint {
        let width = max(0, area.width - panel.width)
        let height = max(0, area.height - panel.height)
        // Give the Mac's menu bar room at the upper corners. A free placement can use that space.
        let top = y == 0 && (x == 0 || x == 1) ? min(28, height) : y * height
        return CGPoint(
            x: min(width, max(0, x * width + translation.width)),
            y: min(height, max(0, top + translation.height))
        )
    }

    public func released(in area: CGSize, panel: CGSize, translation: CGSize) -> Self {
        let point = origin(in: area, panel: panel, translation: translation)
        let width = max(0, area.width - panel.width)
        let height = max(0, area.height - panel.height)
        let top = Self.topRight.origin(in: area, panel: panel).y
        let corner = Self(
            x: width == 0 ? x : (point.x > width / 2 ? 1 : 0),
            y: height == 0 ? y : (point.y > (height + top) / 2 ? 1 : 0)
        )
        let target = corner.origin(in: area, panel: panel)
        if hypot(point.x - target.x, point.y - target.y) <= 40 { return corner }
        return Self(x: width > 0 ? point.x / width : x, y: height > 0 ? point.y / height : y)
    }
}

/// Keep the time axis fixed even while the first samples arrive.
public struct PerformanceHistory {
    public static let window = 30.0
    public private(set) var latest = SessionStatistics()
    public private(set) var samples: [(time: ContinuousClock.Instant, fps: Double?)] = []

    public init() {}

    public mutating func record(_ value: SessionStatistics, at time: ContinuousClock.Instant = .now) {
        latest = value
        samples.removeAll { time - $0.time > .seconds(Self.window) }
        samples.append((time, value.framesPerSecond))
    }
}
