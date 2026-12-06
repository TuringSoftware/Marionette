// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
import ARDTestSupport
import Foundation
import RemoteDesktopCore
import Testing

/// The blocks inside `EncryptedInputEvent` messages, against two that Screen Sharing.app sent to
/// macOS 27.0.1 (decrypted with the session's record key by `marionettectl proxy`).
@Suite struct EncryptedInputEventTests {
    /// A press of the left button at (1914, 140), 159,218 µs after the event before it.
    static let recordedPointer = Data(hex: "00 00 00 00 00 00 00 02 6d f2 ff 01 07 7a 00 8c")
    /// "c" going down 1,595,257 µs after the event before it, from keyboard type 0x5b, key code 8.
    static let recordedKey = Data(hex: "ff 01 00 00 00 63 00 18 57 79 00 00 00 5b 00 08")

    @Test func aPointerBlockIsLaidOutAsScreenSharingLaysItOut() {
        let block = EncryptedInputEvent.pointerBlock(buttonMask: 1, x: 1914, y: 140, elapsedMicroseconds: 159_218)
        #expect(block == Self.recordedPointer)
        #expect(EncryptedInputEvent.parse(block: Self.recordedPointer) == .pointer(buttonMask: 1, x: 1914, y: 140))
    }

    /// With keyboard type and virtual key code filled in, the block matches Screen Sharing.app
    /// byte for byte.
    @Test func aKeyBlockMatchesScreenSharingsExactly() {
        let block = EncryptedInputEvent.keyBlock(
            keysym: 0x63,
            isDown: true,
            elapsedMicroseconds: 1_595_257,
            keyboardType: 0x5b,
            virtualKeyCode: 0x08
        )
        #expect(block == Self.recordedKey)
        #expect(EncryptedInputEvent.parse(block: Self.recordedKey) == .key(keysym: 0x63, isDown: true, keyboardType: 0x5b, virtualKeyCode: 0x08))
    }

    /// Leaving keyboard type and virtual key code out keeps the trailing six bytes zero, so the
    /// Mac maps the keysym through its own layout.
    @Test func aKeysymOnlyKeyBlockLeavesTheTrailingSixBytesZero() {
        let block = EncryptedInputEvent.keyBlock(keysym: 0x63, isDown: true, elapsedMicroseconds: 1_595_257)
        #expect(block.count == EncryptedInputEvent.blockLength)
        #expect(block.prefix(10) == Self.recordedKey.prefix(10))
        #expect(block.suffix(6) == Data(count: 6))
        #expect(EncryptedInputEvent.parse(block: block) == .key(keysym: 0x63, isDown: true, keyboardType: 0, virtualKeyCode: 0))
    }

    @Test func blocksReadBackAsWhatWasPutIn() {
        let pointers: [(UInt8, UInt16, UInt16, UInt32)] = [(0, 0, 0, 0), (1, 10, 20, 1), (5, .max, .max, .max), (2, 0x1234, 0xabcd, 16_667)]
        for (mask, x, y, elapsed) in pointers {
            let block = EncryptedInputEvent.pointerBlock(buttonMask: mask, x: x, y: y, elapsedMicroseconds: elapsed)
            #expect(block.count == EncryptedInputEvent.blockLength)
            #expect(EncryptedInputEvent.parse(block: block) == .pointer(buttonMask: mask, x: x, y: y))
            #expect(block.prefix(6) == Data(count: 6))
            #expect(block.dropFirst(6).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } == elapsed)
        }
        // A keysym from every range the keyboard sends: Latin-1, a function key, a modifier, and
        // a Unicode keysym; a pointer's marker byte in the time must not make a key a pointer event.
        for (keysym, isDown, elapsed, kbdType, vk) in [
            (0x61, true, 0, 0x28, 0x00),
            (0xffbe, false, 250_000, 0x28, 0x7a),
            (0xffeb, true, .max, 0x5b, 0x37),
            (0x0100_20ac, false, 0xff00_00ff, 0, 0),
        ] as [(UInt32, Bool, UInt32, UInt16, UInt16)] {
            let block = EncryptedInputEvent.keyBlock(
                keysym: keysym,
                isDown: isDown,
                elapsedMicroseconds: elapsed,
                keyboardType: kbdType,
                virtualKeyCode: vk
            )
            #expect(block.count == EncryptedInputEvent.blockLength)
            #expect(EncryptedInputEvent.parse(block: block) == .key(keysym: keysym, isDown: isDown, keyboardType: kbdType, virtualKeyCode: vk))
            #expect(block.dropFirst(6).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } == elapsed)
        }
    }

    /// Pointer events and keysym-only key events send no flags; key events carrying a macOS virtual
    /// key code set both bit 0 and bit 1 (`0x03`), as `screensharingd` checks both bits.
    @Test func flagsMatchWhatScreensharingdReads() {
        #expect(EncryptedInputEvent.plainFlags == 0x00)
        #expect(EncryptedInputEvent.keyCodeFlags == 0x03)
    }

    @Test func theMessageIsTheTypeTheFlagsAndTheSealedBlock() {
        let sealed = Data((0..<16).map { UInt8($0 &* 17) })
        let message = EncryptedInputEvent.message(flags: 0x03, sealedBlock: sealed)
        #expect(message == Data([0x10, 0x03]) + sealed)
        #expect(ClientMessageType.encryptedInputEvent == 0x10)
    }

    /// What is in a block is whatever the peer's key made of sixteen bytes: anything at all.
    @Test func blocksThatAreNotEventsAreRefusedAndNoneTraps() {
        #expect(EncryptedInputEvent.parse(block: Data()) == nil)
        #expect(EncryptedInputEvent.parse(block: Self.recordedPointer.dropLast()) == nil)
        #expect(EncryptedInputEvent.parse(block: Self.recordedKey + Data([0])) == nil)
        #expect(EncryptedInputEvent.parse(block: Data(count: 16)) == nil)
        // Neither marker where one belongs.
        #expect(EncryptedInputEvent.parse(block: Data(hex: "01 01 00 00 00 63 00 00 00 00 fe 01 00 0a 00 14")) == nil)
        // A slice whose startIndex is not zero.
        let tail = (Data(count: 7) + Self.recordedPointer).dropFirst(7)
        #expect(EncryptedInputEvent.parse(block: tail) == .pointer(buttonMask: 1, x: 1914, y: 140))

        var generator = SeededGenerator(seed: 16)
        for _ in 0..<20_000 {
            let length = Int.random(in: 0...40, using: &generator)
            var bytes = (0..<length).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
            // Most random blocks carry no marker; put one where it counts in half of them.
            if length == 16, Bool.random(using: &generator) { bytes[Bool.random(using: &generator) ? 0 : 10] = 0xff }
            let event = EncryptedInputEvent.parse(block: Data(bytes))
            if length != 16 { #expect(event == nil) }
        }
    }
}

@Suite struct MacVirtualKeyCodeTests {
    @Test func mapsPhysicalKeysToMacOSVirtualKeyCodes() {
        #expect(MacVirtualKeyCode.ansiKeyboardType == 0x28)
        let samples: [(KeyCode, UInt16)] = [
            (.a, 0x00), (.s, 0x01), (.c, 0x08), (.w, 0x0D), (.e, 0x0E), (.m, 0x2E),
            (.digit1, 0x12), (.digit5, 0x17), (.digit6, 0x16), (.digit0, 0x1D),
            (.returnOrEnter, 0x24), (.tab, 0x30), (.space, 0x31), (.graveAccent, 0x32),
            (.deleteBackward, 0x33), (.escape, 0x35), (.deleteForward, 0x75),
            (.rightCommand, 0x36), (.leftCommand, 0x37), (.leftShift, 0x38), (.capsLock, 0x39),
            (.leftOption, 0x3A), (.leftControl, 0x3B), (.rightShift, 0x3C),
            (.rightOption, 0x3D), (.rightControl, 0x3E),
            (.f1, 0x7A), (.f12, 0x6F), (.f17, 0x40), (.f20, 0x5A),
            (.home, 0x73), (.pageUp, 0x74), (.end, 0x77), (.pageDown, 0x79),
            (.leftArrow, 0x7B), (.rightArrow, 0x7C), (.downArrow, 0x7D), (.upArrow, 0x7E),
            (.keypad0, 0x52), (.keypad8, 0x5B), (.keypad9, 0x5C), (.keypadEnter, 0x4C),
            (.nonUSBackslash, 0x0A), (.nonUSPound, 0x2A), (.application, 0x6E),
        ]
        for (key, expected) in samples {
            #expect(MacVirtualKeyCode.forKey(key) == expected, "\(key)")
        }
    }

    /// `ScreensharingAgent` drops virtual key code `0x72` (Help/Insert) when `useKeyCode` is set,
    /// and keys without a Mac virtual key code fall back to keysym-only events.
    @Test func keysWithoutAMacVirtualKeyCodeAreLeftUnmapped() {
        for key in [KeyCode.insert, .printScreen, .scrollLock, .pause, .function] {
            #expect(MacVirtualKeyCode.forKey(key) == nil, "\(key)")
        }
        // Neither Help (0x72) nor Function (0x3f) may be emitted for any HID usage.
        for raw: UInt16 in 0...0xFF {
            let vk = MacVirtualKeyCode.forKey(KeyCode(rawValue: raw))
            #expect(vk != 0x72 && vk != 0x3F, "raw HID \(raw) mapped to \(String(describing: vk))")
        }
    }

    @Test func mapsPrintableUSCharactersToANSIVirtualKeyCodes() throws {
        let printable = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789`~!@#$%^&*()-_=+[{]}\\|;:'\",<.>/? "
        for character in printable {
            let stroke = try #require(MacVirtualKeyCode.ansiKey(for: character), "no ANSI key for \(character)")
            #expect(stroke.virtualKeyCode <= 0x32, "\(character) mapped to \(stroke.virtualKeyCode)")
        }
        #expect(MacVirtualKeyCode.ansiKey(for: ".") == .init(virtualKeyCode: 0x2F, needsShift: false))
        #expect(MacVirtualKeyCode.ansiKey(for: ">") == .init(virtualKeyCode: 0x2F, needsShift: true))
        #expect(MacVirtualKeyCode.ansiKey(for: ",") == .init(virtualKeyCode: 0x2B, needsShift: false))
        #expect(MacVirtualKeyCode.ansiKey(for: "?") == .init(virtualKeyCode: 0x2C, needsShift: true))
        #expect(MacVirtualKeyCode.ansiKey(for: "a") == .init(virtualKeyCode: 0x00, needsShift: false))
        #expect(MacVirtualKeyCode.ansiKey(for: "A") == .init(virtualKeyCode: 0x00, needsShift: true))
        #expect(MacVirtualKeyCode.ansiKey(for: " ") == .init(virtualKeyCode: 0x31, needsShift: false))
        for unmapped: Character in ["é", "。", "\n", "\t"] {
            #expect(MacVirtualKeyCode.ansiKey(for: unmapped) == nil, "\(unmapped)")
        }
    }

    @Test func recognisesMacInputMethodsApartFromKeyboardLayouts() {
        for ime in [
            "com.apple.inputmethod.SCIM.ITABC",
            "com.apple.inputmethod.TCIM.Pinyin",
            "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese",
            "com.apple.inputmethod.Korean.2SetKorean",
            "im.rime.inputmethod.Squirrel.Hans",
            "com.apple.keylayout.PinyinKeyboard",
            "com.apple.keylayout.TraditionalPinyinKeyboard",
            "com.apple.inputmethod.SCIM.ITABC\0",
        ] {
            #expect(KeyboardSource(inputSourceID: ime, isSecureInputActive: false).isInputMethod, "\(ime)")
        }
        for layout in [
            "com.apple.keylayout.ABC",
            "com.apple.keylayout.US",
            "com.apple.keylayout.German",
            "com.apple.keylayout.French",
            "com.apple.keylayout.Dvorak",
            "",
        ] {
            #expect(!KeyboardSource(inputSourceID: layout, isSecureInputActive: false).isInputMethod, "\(layout)")
        }
    }
}
