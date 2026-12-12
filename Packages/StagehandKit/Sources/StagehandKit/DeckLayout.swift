// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12. Size the keys and trackpad for the available pane.

public import RemoteDesktopInteraction

/// Where the Mac keyboard sits on the input deck, and which parts of the deck beside the keys are
/// big enough to work as a trackpad.
///
/// A laptop has a single, uninterrupted trackpad below the space bar. Keep roughly a third of
/// the height for it where the rows still fit. On a short, wide display, put it beside the keys.
///
/// All rectangles are in the coordinates of the deck's surface (the deck less its margin), in
/// points, origin top-left. The trackpad alone is the whole surface.
public struct DeckLayout: Sendable, Hashable {
    /// The rows of keys that fit: without the function row on a short deck.
    public var keyboard: MacKeyboardLayout
    public var keys: ViewRect
    /// Each key and where it is: the keyboard drawn and the touches read with the same geometry.
    public var keyFrames: [KeyFrame]
    /// The width of a key one unit wide, with the gap after it, in points.
    public var keyUnit: Double

    public struct KeyFrame: Sendable, Hashable {
        public var key: MacKeyboardLayout.Key
        public var frame: ViewRect
    }
    /// The available trackpad surface beside the keys, empty if only the keys fit.
    public var trackpadRegions: [ViewRect]
    /// The button that switches between the keyboard and the trackpad alone. It lies on the trackpad
    /// region nearest the bottom right corner, or in that corner when there is none, so that it stays
    /// where it is when the keys go.
    public var trackpadButton: ViewRect

    /// The tallest a row of keys is drawn; a row of the function keys is ``MacKeyboardLayout/Row/heightFactor`` of it.
    public static let maximumRowHeight = 54.0
    /// The gap between neighbouring keys, and between the keys and a trackpad region.
    public static let keySpacing = 4.0
    /// The least height the keys need to keep the function row.
    static let functionRowMinimumHeight = 250.0
    /// The smallest useful area for a two-finger stroke.
    static let minimumPadHeight = 64.0
    /// The narrowest column worth touching.
    static let minimumColumn = 120.0
    /// Rows at this fraction of full height or less count as squeezed.
    static let squeezedRows = 0.92
    /// How much wider than tall a key's cell has to be before a column is taken from the keys' width.
    static let wideKeyRatio = 1.25
    /// The width of a key's cell, as a multiple of its height, that a column leaves the keys with.
    static let columnKeyRatio = 1.1

    /// Keep space for the display and its controls even in a short landscape window.
    public static func panelHeight(availableHeight: Double) -> Double {
        min(420, max(0, availableHeight) * 0.50)
    }

    public init(in size: ViewSize, docked: Bool = false) {
        let gap = Self.keySpacing
        let whole = ViewRect(size: ViewSize(width: max(0, size.width), height: max(0, size.height)))
        // On a short lower pane, drop the function row before sacrificing the trackpad.
        let minimumRow = docked ? 30.0 : 38.0
        let ansi = MacKeyboardLayout.ansi
        let fullRows = ansi.unitHeight * minimumRow + Double(ansi.rows.count) * gap
        let functionRowHeight = docked ? fullRows + Self.minimumPadHeight : Self.functionRowMinimumHeight
        let keyboard = whole.height >= functionRowHeight ? ansi : .ansiCompact
        let weights = keyboard.unitHeight
        let gaps = gap * Double(keyboard.rows.count - 1)
        let fullHeight = Self.maximumRowHeight * weights + gaps
        self.keyboard = keyboard

        let minimumKeys = minimumRow * weights + gaps
        if whole.height >= minimumKeys + gap + Self.minimumPadHeight {
            let padHeight = max(Self.minimumPadHeight, (whole.height * 0.30).rounded())
            let height = min(fullHeight, max(minimumKeys, whole.height - padHeight - gap))
            keys = ViewRect(x: 0, y: 0, width: whole.width, height: height)
            trackpadRegions = [ViewRect(x: 0, y: height + gap, width: whole.width, height: whole.height - height - gap)]
        } else {
            keys = whole
            trackpadRegions = []
            let rowUnit = (whole.height - gaps) / weights
            let keyUnit = (whole.width + gap) / keyboard.unitWidth
            if rowUnit > 0, rowUnit <= Self.maximumRowHeight * Self.squeezedRows, keyUnit / rowUnit > Self.wideKeyRatio {
                let keysWidth = max(whole.width * 0.68, rowUnit * Self.columnKeyRatio * keyboard.unitWidth - gap).rounded()
                let column = whole.width - keysWidth - gap
                if column >= Self.minimumColumn {
                    keys.width = keysWidth
                    trackpadRegions = [ViewRect(x: keys.maxX + gap, y: 0, width: column, height: whole.height)]
                }
            }
        }

        (keyFrames, keyUnit) = Self.frames(of: keyboard, in: keys)

        let home = trackpadRegions.last ?? whole
        let margin = min(8.0, max(2, (home.height - 32) / 2))
        let height = max(0, min(40, home.height - 2 * margin))
        let width = max(0, min(52, home.width - 2 * margin))
        trackpadButton = ViewRect(
            x: home.maxX - margin - width,
            y: home.height < 60 ? home.midY - height / 2 : home.maxY - margin - height,
            width: width,
            height: height
        )
    }

    /// Rows as tall as the height allows up to ``maximumRowHeight``, keys as wide as the width
    /// allows, both centred in `rect` with ``keySpacing`` between them.
    private static func frames(of keyboard: MacKeyboardLayout, in rect: ViewRect) -> ([KeyFrame], Double) {
        let gap = keySpacing
        let unit = max(1, (rect.width + gap) / keyboard.unitWidth)
        let weights = keyboard.unitHeight
        let rowUnit = max(1, (rect.height - gap * Double(keyboard.rows.count - 1)) / weights)
        let heights = keyboard.rows.map { min(maximumRowHeight, rowUnit * $0.heightFactor) }
        var y = rect.y + (rect.height - (heights.reduce(0, +) + gap * Double(heights.count - 1))) / 2
        var frames: [KeyFrame] = []
        for (row, height) in zip(keyboard.rows, heights) {
            let width = unit * row.keys.reduce(0) { $0 + $1.width } - gap
            var x = rect.x + (rect.width - width) / 2
            for key in row.keys {
                let keyWidth = max(1, unit * key.width - gap)
                frames.append(KeyFrame(key: key, frame: ViewRect(x: x, y: y, width: keyWidth, height: height)))
                x += keyWidth + gap
            }
            y += height + gap
        }
        return (frames, unit)
    }
}
