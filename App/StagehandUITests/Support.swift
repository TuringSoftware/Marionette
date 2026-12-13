// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Test the laptop deck and session controls.

import UIKit
import XCTest

extension XCUIApplication {
    /// Launches Stagehand in UI-test mode (seeded in-memory library, simulated back end, no animations).
    static func stagehand(scenario: String? = nil, autoConnect: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-StagehandUITestMode"]
        if let scenario { arguments += ["-StagehandScenario", scenario] }
        if autoConnect { arguments.append("-StagehandAutoConnect") }
        if let appearance = ProcessInfo.processInfo.environment["STAGEHAND_SCREENSHOT_APPEARANCE"] {
            arguments += ["-StagehandAppearance", appearance]
        }
        app.launchArguments = arguments + extra
        app.launch()
        return app
    }

    /// An element by accessibility identifier, whatever its type.
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    var remoteDisplay: XCUIElement { element("remote-display") }

    /// StoreKit labels its purchase button with the price from Donations.storekit.
    var donationButton: XCUIElement {
        buttons.matching(NSPredicate(format: "label CONTAINS '9.99'")).firstMatch
    }

    /// The Mac can fit at the same zoom in both orientations. Check the app window itself.
    func turnToLandscape() -> Bool {
        XCUIDevice.shared.orientation = .landscapeLeft
        let window = windows.firstMatch
        let deadline = Date().addingTimeInterval(20)
        repeat {
            let size = window.frame.size
            if size.width > size.height { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return false
    }

    /// Answers iOS's "Allow Paste?" if it comes up (the clipboard was set by another app).
    func allowPasteIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for allow in [buttons["Allow Paste"], springboard.buttons["Allow Paste"]] where allow.waitForExistence(timeout: 4) {
            allow.tap()
            return
        }
    }

    /// A session command can be on the strip or inside More, depending on the available space.
    func tapSessionControl(_ identifier: String) {
        showControls()
        if identifier == "open-files", buttons["transfer-indicator"].exists {
            buttons["transfer-indicator"].tap()
            return
        }
        if !buttons[identifier].exists { buttons["more-menu"].waitToExist().tap() }
        buttons[identifier].waitToExist().tap()
    }

    func openViewMenu() {
        tapSessionControl("view-menu")
    }

    /// Shows the other display in a window of its own, from the View menu (iPad).
    func openDisplayWindow() {
        openViewMenu()
        // Items of a submenu lose their accessibility identifiers (iOS 27.0 simulators, both iPad
        // Pro sizes), so this one is found by its title, as the options of the menu's pickers are.
        buttons["Show Other Display in New Window"].waitToExist().tap()
    }

    /// Opens the control strip if it is folded into its handle.
    func showControls() {
        if buttons["connection-menu"].exists { return }
        if buttons["collapse-controls"].waitForExistence(timeout: 2) { return }
        buttons["expand-controls"].waitToExist().tap()
        buttons["collapse-controls"].waitToExist()
    }

    func disconnectSession() {
        showControls()
        buttons["more-menu"].waitToExist().tap()
        buttons["Disconnect"].waitToExist().tap()
    }

    /// Chooses the named state from the keyboard control's menu (press and hold): "Trackpad",
    /// "System Keyboard" or "Hidden".
    func showInputPanel(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        showControls()
        let control = buttons["input-panel"].waitToExist()
        if (control.value as? String) != title {
            control.press(forDuration: 1.0)
            buttons[title].firstMatch.waitToExist().tap()
            // The strip moves when a panel comes or goes; let it settle before aiming at it again.
            Thread.sleep(forTimeInterval: 0.8)
        }
        XCTAssertEqual(control.value as? String, title, file: file, line: line)
    }

    /// Waits for what the simulated Mac copies as it connects to reach this device's clipboard. To
    /// the app that is its own clipboard, which it pastes without iOS asking.
    func waitForTheMacsCopy(file: StaticString = #filePath, line: UInt = #line) {
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in UIPasteboard.general.hasStrings }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: 15), .completed, "nothing reached the clipboard", file: file, line: line)
    }

    /// Opens the paste control's menu (press and hold).
    func openPasteMenu() {
        showControls()
        buttons["toolbar-paste"].waitToExist().press(forDuration: 1.0)
    }

    /// An item of the paste control's menu: "From Clipboard", "Password…" or "Login Password". Found
    /// by its title, as the keyboard control's are: in a menu's section the items lose their
    /// accessibility identifiers (iOS 27.0 iPad simulator).
    func pasteMenuItem(_ title: String) -> XCUIElement {
        buttons[title].firstMatch
    }

    /// Types a plain "b" at the remote computer and makes sure it arrived. The simulators lose the
    /// first hardware key after a launch (the first ⌘ combination on iOS 26.1, any first key on the
    /// iPhone Duo's iOS 27.1), so the key is pressed again until one gets through. Afterwards the
    /// session has seen exactly one key press.
    func typeFirstHardwareKey(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            typeKey("b", modifierFlags: [])
            if waitForRemoteDisplay(containing: "typed “b”", timeout: 4) { return }
        }
        XCTFail("no hardware key reached the remote display: \(remoteDisplay.value ?? "")", file: file, line: line)
    }

    /// Presses one of the app's own ⌘ combinations until `element` appears, up to three times: the
    /// simulators lose a hardware key now and then, most often the first after a launch. Only for
    /// combinations iOS has no use of its own for (iOS takes a lost ⌘, to open the Settings app),
    /// and that open something: pressed again, a toggle would undo itself.
    func typeKey(_ key: String, modifierFlags: XCUIElement.KeyModifierFlags, until element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            typeKey(key, modifierFlags: modifierFlags)
            if element.waitForExistence(timeout: 5) { return }
        }
        XCTFail("\(element) did not appear after pressing the keys three times", file: file, line: line)
    }

    /// Dismisses iOS's "Save Password?" offer, if it appears after a sign-in form. It covers the app
    /// and takes every touch until answered; whether it appears depends on the simulator's AutoFill
    /// state. It is in the app's hierarchy, or on older systems SpringBoard's.
    func answerSavePasswordPrompt() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let candidates = [buttons["Not Now"], springboard.buttons["Not Now"]]
        guard let notNow = candidates.first(where: { $0.waitForExistence(timeout: 3) }) else { return }
        // The button exists while the sheet is still sliding in, and a tap then is lost (seen on the
        // iPhone 17 simulator, iOS 27): tap until the sheet has gone.
        for _ in 0..<4 where notNow.exists {
            notNow.tap()
            if notNow.waitForNonExistence(timeout: 3) { break }
        }
        // The sheet keeps taking touches until its dismissal has finished.
        Thread.sleep(forTimeInterval: 0.8)
    }

    /// Enters full screen from the control strip.
    func enterFullScreen() {
        showControls()
        buttons["enter-full-screen"].waitToExist().tap()
        XCTAssertTrue(buttons["enter-full-screen"].waitForNonExistence(timeout: 5))
    }

    /// Leaves full screen from the control strip.
    func exitFullScreen() {
        showControls()
        buttons["exit-full-screen"].waitToExist().tap()
        buttons["enter-full-screen"].waitToExist()
    }

    /// Waits until the remote display reports the given text in its accessibility value.
    @discardableResult
    func waitForRemoteDisplay(containing text: String, timeout: TimeInterval = 15) -> Bool {
        let predicate = NSPredicate(format: "value CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: remoteDisplay)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}

extension XCUIElement {
    @discardableResult
    func waitToExist(_ timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(waitForExistence(timeout: timeout), "\(self) did not appear", file: file, line: line)
        return self
    }
}
