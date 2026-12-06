// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopCore

/// macOS virtual key codes (HIToolbox `kVK_*`) for physical keys.
///
/// Sent inside ``EncryptedInputEvent`` (`0x10`) key blocks so `ScreensharingAgent` posts the
/// physical key with the held modifier flags intact rather than stripping Option and Shift on
/// printable keys.
public enum MacVirtualKeyCode {
    /// Standard Apple ANSI keyboard type (`kKeyboardANSI`), carried beside a virtual key code in
    /// ``EncryptedInputEvent`` blocks.
    public static let ansiKeyboardType: UInt16 = 0x28

    /// The macOS virtual key code for `key`, or `nil` when macOS has no matching virtual key code
    /// or `ScreensharingAgent` drops it (for example `0x72`, Help/Insert).
    public static func forKey(_ key: KeyCode) -> UInt16? {
        table[key]
    }

    /// A US ANSI keystroke that types a single printable character: its macOS virtual key code and
    /// whether Shift must be held.
    public struct ANSIKeystroke: Sendable, Hashable {
        public var virtualKeyCode: UInt16
        public var needsShift: Bool

        public init(virtualKeyCode: UInt16, needsShift: Bool) {
            self.virtualKeyCode = virtualKeyCode
            self.needsShift = needsShift
        }
    }

    /// The US ANSI virtual key code that types `character`, and whether Shift must be held, or
    /// `nil` for characters not on the US ANSI layout.
    public static func ansiKey(for character: Character) -> ANSIKeystroke? {
        ansiByCharacter[character]
    }

    private static let ansiByCharacter: [Character: ANSIKeystroke] = {
        let rows: [(key: KeyCode, plain: Character, shifted: Character)] = [
            (.a, "a", "A"), (.b, "b", "B"), (.c, "c", "C"), (.d, "d", "D"), (.e, "e", "E"), (.f, "f", "F"),
            (.g, "g", "G"), (.h, "h", "H"), (.i, "i", "I"), (.j, "j", "J"), (.k, "k", "K"), (.l, "l", "L"),
            (.m, "m", "M"), (.n, "n", "N"), (.o, "o", "O"), (.p, "p", "P"), (.q, "q", "Q"), (.r, "r", "R"),
            (.s, "s", "S"), (.t, "t", "T"), (.u, "u", "U"), (.v, "v", "V"), (.w, "w", "W"), (.x, "x", "X"),
            (.y, "y", "Y"), (.z, "z", "Z"),
            (.digit1, "1", "!"), (.digit2, "2", "@"), (.digit3, "3", "#"), (.digit4, "4", "$"),
            (.digit5, "5", "%"), (.digit6, "6", "^"), (.digit7, "7", "&"), (.digit8, "8", "*"),
            (.digit9, "9", "("), (.digit0, "0", ")"),
            (.hyphen, "-", "_"), (.equal, "=", "+"), (.openBracket, "[", "{"), (.closeBracket, "]", "}"),
            (.backslash, "\\", "|"), (.semicolon, ";", ":"), (.quote, "'", "\""), (.graveAccent, "`", "~"),
            (.comma, ",", "<"), (.period, ".", ">"), (.slash, "/", "?"),
        ]
        var result: [Character: ANSIKeystroke] = [:]
        if let space = table[.space] {
            result[" "] = ANSIKeystroke(virtualKeyCode: space, needsShift: false)
        }
        for row in rows {
            guard let vk = table[row.key] else { continue }
            result[row.plain] = ANSIKeystroke(virtualKeyCode: vk, needsShift: false)
            result[row.shifted] = ANSIKeystroke(virtualKeyCode: vk, needsShift: true)
        }
        return result
    }()

    private static let table: [KeyCode: UInt16] = [
        // Letters
        .a: 0x00, .s: 0x01, .d: 0x02, .f: 0x03, .h: 0x04, .g: 0x05,
        .z: 0x06, .x: 0x07, .c: 0x08, .v: 0x09, .b: 0x0B, .q: 0x0C,
        .w: 0x0D, .e: 0x0E, .r: 0x0F, .y: 0x10, .t: 0x11, .o: 0x1F,
        .u: 0x20, .i: 0x22, .p: 0x23, .l: 0x25, .j: 0x26, .k: 0x28,
        .n: 0x2D, .m: 0x2E,

        // Number row
        .digit1: 0x12, .digit2: 0x13, .digit3: 0x14, .digit4: 0x15, .digit6: 0x16,
        .digit5: 0x17, .digit9: 0x19, .digit7: 0x1A, .digit8: 0x1C, .digit0: 0x1D,

        // Editing, punctuation and whitespace
        .equal: 0x18, .hyphen: 0x1B, .closeBracket: 0x1E, .openBracket: 0x21,
        .returnOrEnter: 0x24, .quote: 0x27, .semicolon: 0x29, .backslash: 0x2A,
        .nonUSPound: 0x2A, .comma: 0x2B, .slash: 0x2C, .period: 0x2F,
        .tab: 0x30, .space: 0x31, .graveAccent: 0x32, .deleteBackward: 0x33,
        .escape: 0x35, .capsLock: 0x39, .nonUSBackslash: 0x0A,

        // Modifiers
        .rightCommand: 0x36, .leftCommand: 0x37, .leftShift: 0x38,
        .leftOption: 0x3A, .leftControl: 0x3B, .rightShift: 0x3C,
        .rightOption: 0x3D, .rightControl: 0x3E,

        // Function keys
        .f1: 0x7A, .f2: 0x78, .f3: 0x63, .f4: 0x76, .f5: 0x60,
        .f6: 0x61, .f7: 0x62, .f8: 0x64, .f9: 0x65, .f10: 0x6D,
        .f11: 0x67, .f12: 0x6F, .f13: 0x69, .f14: 0x6B, .f15: 0x71,
        .f16: 0x6A, .f17: 0x40, .f18: 0x4F, .f19: 0x50, .f20: 0x5A,

        // Navigation and contextual menu
        .application: 0x6E, .home: 0x73, .pageUp: 0x74, .deleteForward: 0x75,
        .end: 0x77, .pageDown: 0x79, .leftArrow: 0x7B, .rightArrow: 0x7C,
        .downArrow: 0x7D, .upArrow: 0x7E,

        // Keypad
        .keypadPeriod: 0x41, .keypadAsterisk: 0x43, .keypadPlus: 0x45,
        .keypadNumLock: 0x47, .keypadSlash: 0x4B, .keypadEnter: 0x4C,
        .keypadHyphen: 0x4E, .keypadEqual: 0x51,
        .keypad0: 0x52, .keypad1: 0x53, .keypad2: 0x54, .keypad3: 0x55, .keypad4: 0x56,
        .keypad5: 0x57, .keypad6: 0x58, .keypad7: 0x59, .keypad8: 0x5B, .keypad9: 0x5C,
    ]
}
