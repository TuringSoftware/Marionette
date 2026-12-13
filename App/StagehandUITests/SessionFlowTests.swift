// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Test the laptop deck and the movable toolbar grip.

import UIKit
import XCTest

/// End-to-end flows against the simulated back end.
final class SessionFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testConnectTypeClickZoomAndDisconnect() {
        let app = XCUIApplication.stagehand()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))

        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))

        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("hi")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “hi”"))
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))

        XCTAssertTrue(app.waitForRemoteDisplay(containing: "touch mode"))
        let before = app.remoteDisplay.value as? String ?? ""
        app.remoteDisplay.pinch(withScale: 2.5, velocity: 2)
        let predicate = NSPredicate(format: "value != %@", before)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: app.remoteDisplay)], timeout: 10), .completed)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("1 clicks"), "a pinch must not click")

        app.buttons["toggle-input-mode"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))

        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    /// A display fitted to an HDR screen is HDR, and the title menu says so under the connection.
    /// The Studio Mac shows the Mac's own displays, which are never HDR, until it fits this device.
    @MainActor
    func testTheTitleMenuSaysHDROnlyWhileADisplayIsHDR() {
        let app = XCUIApplication.stagehand(extra: ["-StagehandHDRScreen"])
        func openTitleMenu() {
            let bar = app.navigationBars.firstMatch
            let title = bar.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Studio Mac")).firstMatch
            if title.exists { title.tap() } else { bar.staticTexts["Studio Mac"].firstMatch.waitToExist().tap() }
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Direct Connection")).firstMatch.waitToExist()
        }

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        openTitleMenu()
        XCTAssertFalse(app.buttons["HDR"].exists, "the Mac's own displays are SDR")
        // Away from the menu to close it, then out of the session.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        app.disconnectSession()

        // Just after a session closes, a long press sometimes opens no context menu on iPad.
        let edit = app.buttons["Edit"]
        for _ in 0..<3 {
            app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
            if edit.waitForExistence(timeout: 3) { break }
        }
        edit.waitToExist().tap()
        let display = app.staticTexts["Display"]
        for _ in 0..<4 where !display.isHittable { app.swipeUp() }
        display.waitToExist().tap()
        // On a short screen (the iPhone Duo's outer display) the section opens below the fold.
        let show = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Show")).firstMatch
        for _ in 0..<4 where !show.waitForExistence(timeout: 1) { app.swipeUp() }
        show.waitToExist().tap()
        app.buttons["Fit This Device"].waitToExist().tap()
        // Scrolled down, the sheet's bar leaves its buttons out of the hierarchy.
        let save = app.buttons["Save"]
        for _ in 0..<4 where !save.waitForExistence(timeout: 1) { app.swipeDown() }
        save.waitToExist().tap()

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // HDR follows the screen's report once the session is up, a display change later; the
        // menu shows what was true when it opened, so it is opened again until the row comes.
        for _ in 0..<5 {
            openTitleMenu()
            if app.buttons["HDR"].waitForExistence(timeout: 2) { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        XCTAssertTrue(app.buttons["HDR"].exists)

        // Turned off in the More menu, the display goes back to SDR, and the title menu says so.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        app.buttons["more-menu"].waitToExist().tap()
        app.descendants(matching: .any)["high-dynamic-range"].waitToExist().tap()
        // The menu shows what was true when it opened, so it is opened again until the row goes.
        let hdrRow = app.buttons["HDR"]
        for _ in 0..<5 {
            openTitleMenu()
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: hdrRow)
            if XCTWaiter().wait(for: [gone], timeout: 2) == .completed { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        XCTAssertFalse(hdrRow.exists)
    }

    @MainActor
    func testWrongPasswordShowsInlineErrorThenConnects() {
        let app = XCUIApplication.stagehand(scenario: "bad-password", autoConnect: true)
        app.element("prompt-error").waitToExist()
        let password = app.secureTextFields["prompt-password"].waitToExist()
        password.tap()
        password.typeText("demo")
        app.buttons["Connect"].tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
    }

    @MainActor
    func testChangedHostKeyOffersCancelAsTheSafeChoice() {
        let app = XCUIApplication.stagehand(scenario: "host-key-changed", autoConnect: true)
        app.buttons["Connect Anyway"].waitToExist()
        // No toolbar confirmation button on the warning; stopping is the prominent action.
        XCTAssertFalse(app.buttons["Trust"].exists)
        app.buttons["Cancel Connection"].tap()
        app.element("connection-failure").waitToExist()
        XCTAssertTrue(app.staticTexts["Host Key Not Trusted"].exists)
    }

    @MainActor
    func testFailureOffersRecoveryActions() {
        let app = XCUIApplication.stagehand(scenario: "hp-unavailable", autoConnect: true)
        app.buttons["Connect in Standard Mode"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Standard"))
    }

    @MainActor
    func testCancelWhileConnectingReturnsToTheLibrary() {
        let app = XCUIApplication.stagehand(scenario: "slow", autoConnect: true)
        app.element("connecting").waitToExist()
        app.buttons["Cancel"].tap()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    @MainActor
    func testConnectingToAFoundComputerAndSavingIt() {
        let app = XCUIApplication.stagehand(scenario: "first-launch")
        app.staticTexts["Add a Computer"].waitToExist()
        // What is behind the tip stays usable: tapping a Mac closes the tip and connects.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kitchen iMac")).firstMatch.waitToExist().tap()
        let save = app.switches["prompt-save-computer"].waitToExist()
        XCTAssertEqual(save.value as? String, "1")
        let username = app.textFields["prompt-username"].waitToExist()
        username.tap()
        username.typeText("demo")
        app.secureTextFields["prompt-password"].tap()
        app.secureTextFields["prompt-password"].typeText("demo")
        app.buttons["Connect"].tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.answerSavePasswordPrompt()
        app.disconnectSession()
        // Saved, with its password: it is now a computer of the library, and connects without asking.
        let saved = app.buttons["computer-Kitchen iMac"].waitToExist()
        saved.tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertFalse(app.secureTextFields["prompt-password"].exists)
    }

    // A hidden navigation bar can still be in the hierarchy. Its title is a button or static text.
    @MainActor
    private func sessionTitle(in app: XCUIApplication) -> XCUIElement {
        app.navigationBars.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Studio Mac")).firstMatch
    }

    @MainActor
    func testKeyboardControlFullScreenAndStripCarryOverToTheNextSession() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))

        let control = app.buttons["input-panel"].waitToExist()
        XCTAssertEqual(control.value as? String, "Hidden")
        control.press(forDuration: 1)
        app.buttons["System Keyboard"].waitToExist()
        XCTAssertFalse(app.buttons["Mac Keyboard"].exists)
        app.buttons["Trackpad"].tap()
        app.element("deck-trackpad").waitToExist()
        app.buttons["show-system-keyboard"].waitToExist().tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.element("keyboard-accessory").waitToExist()
        XCTAssertFalse(app.element("mac-keyboard").exists)
        XCTAssertTrue(control.isHittable)
        XCTAssertLessThanOrEqual(app.element("control-strip").frame.maxY, app.element("keyboard-accessory").frame.minY + 1)
        control.tap()
        XCTAssertEqual(control.value as? String, "Hidden")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        control.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))

        app.enterFullScreen()
        XCTAssertTrue(sessionTitle(in: app).waitForNonExistence(timeout: 5))
        app.buttons["exit-full-screen"].waitToExist()

        app.buttons["collapse-controls"].tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.buttons["input-panel"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(handle.isHittable)
        handle.tap()
        app.disconnectSession()

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["enter-full-screen"].exists, "still in full screen")
        app.buttons["exit-full-screen"].waitToExist()
        app.exitFullScreen()
        sessionTitle(in: app).waitToExist()
    }

    @MainActor
    func testAddingAComputerFromTheEmptyLibrary() {
        let app = XCUIApplication.stagehand(scenario: "empty")
        app.staticTexts["No Computers"].waitToExist()
        // The tip points at +, and + works at once while it does.
        app.staticTexts["Add a Computer"].waitToExist()
        app.buttons["add-computer"].firstMatch.tap()
        let address = app.textFields["address"].waitToExist()
        XCTAssertFalse(app.buttons["Add"].isEnabled)
        address.tap()
        address.typeText("studio-mac.local")
        XCTAssertTrue(app.buttons["Add"].isEnabled)
        app.buttons["Add"].tap()
        app.buttons["computer-studio-mac.local"].waitToExist()
    }

    @MainActor
    func testKeyboardAccessory() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))

        // ⌘ latched on the bar applies to the next key typed on the system keyboard, then lets go.
        let command = app.element("modifier-command").waitToExist()
        command.tap()
        XCTAssertEqual(command.value as? String, "On for the next key")
        app.typeText("c")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"))
        XCTAssertEqual(command.value as? String, "Off")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”"), "⌘C types nothing")

        app.element("key-Escape").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))

        app.element("accessory-page-functionKeys").tap()
        app.element("key-F5").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "4 key presses"))
        app.element("accessory-page-moreKeys").tap()
        app.element("key-Page Down").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "5 key presses"))
        app.element("accessory-page-keys").tap()
        app.element("key-Escape").waitToExist()

        app.element("accessory-dismiss").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    }

    /// Scale to Fit stays fitted and is disabled while it is; Actual Size is a zoom like any other.
    @MainActor
    func testZoomButtonsScaleToFitAndActualSize() throws {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showControls()
        if !app.buttons["actual-size"].exists {
            try checkZoomInViewMenu(app)
            return
        }
        let fitted = app.remoteDisplay.value as? String ?? ""
        let fit = app.buttons["scale-to-fit"].waitToExist()
        XCTAssertFalse(fit.isEnabled, "already fitted")
        app.buttons["actual-size"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "zoom 100 %"))
        XCTAssertTrue(fit.isEnabled)
        fit.tap()
        let zoom = fitted.components(separatedBy: ", ").first { $0.hasPrefix("zoom ") } ?? "zoom"
        XCTAssertTrue(app.waitForRemoteDisplay(containing: zoom), "back to the fitted zoom")
        XCTAssertFalse(fit.isEnabled)
        // With one display and no monitor, the View menu has nothing to hold and is left out.
        app.buttons["more-menu"].tap()
        app.buttons["Disconnect"].waitToExist()
        XCTAssertFalse(app.buttons["view-menu"].exists)
    }

    @MainActor
    func testZoomCommandsInTheCompactLaptopRow() throws {
        let app = openSessionForControls(docked: true)
        try XCTSkipUnless(app.windows.firstMatch.frame.width < 540, "The laptop row fits both zoom buttons")
        XCTAssertFalse(app.buttons["actual-size"].exists)
        try checkZoomInViewMenu(app)
    }

    @MainActor
    private func checkZoomInViewMenu(_ app: XCUIApplication) throws {
        // iOS can drop the identifiers of submenu items.
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        let zoom = try XCTUnwrap(value.components(separatedBy: ", ").first { $0.hasPrefix("zoom ") })
        app.openViewMenu()
        XCTAssertFalse(app.buttons["Scale to Fit"].waitToExist().isEnabled)
        app.buttons["Actual Size"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "zoom 100 %"))
        app.openViewMenu()
        app.buttons["Scale to Fit"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: zoom))
    }

    @MainActor
    func testBookFoldKeepsTheLeftToolbarAtTheOutsideEdge() {
        let app = XCUIApplication.stagehand(scenario: "controls", autoConnect: true, extra: ["-StagehandFoldOverride", "book"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let grip = app.buttons["collapse-controls"].waitToExist()
        let left = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: left)
        XCTAssertLessThan(app.element("control-strip").frame.maxX, app.remoteDisplay.frame.midX)
    }

    /// Guards against a pinch right after switching displays doing nothing until the pointer moves.
    @MainActor
    func testPinchRightAfterSwitchingDisplays() {
        let app = XCUIApplication.stagehand(scenario: "two-displays", autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "zoom"))
        let first = app.remoteDisplay.value as? String ?? ""
        app.openViewMenu()
        app.buttons["External Display"].firstMatch.waitToExist().tap()
        // The other display is a different size, so the report changes once it is showing.
        XCTAssertTrue(waitForRemoteDisplayValue(app) { $0 != first }, "the display did not switch")
        let zoom = { (value: String) in value.components(separatedBy: ", ").first { $0.hasPrefix("zoom") } }
        let before = zoom(app.remoteDisplay.value as? String ?? "")
        app.remoteDisplay.pinch(withScale: 2.5, velocity: 2)
        XCTAssertTrue(waitForRemoteDisplayValue(app) { zoom($0) != before }, "the pinch did not zoom: \(app.remoteDisplay.value ?? "")")
    }

    /// Waits until the remote display's accessibility value passes the test.
    @MainActor
    private func waitForRemoteDisplayValue(_ app: XCUIApplication, timeout: TimeInterval = 10, _ test: @escaping (String) -> Bool) -> Bool {
        let predicate = NSPredicate { object, _ in test((object as? XCUIElement)?.value as? String ?? "") }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: app.remoteDisplay)], timeout: timeout) == .completed
    }

    @MainActor
    func testAboutShowsStagehandVersionAndUpstreamCredit() {
        let app = XCUIApplication.stagehand()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "Settings")
        let licences = app.buttons["Licences"]
        for _ in 0..<4 where !licences.isHittable { app.swipeUp() }
        let version = app.element("app-version").waitToExist()
        XCTAssertEqual(version.label, "Stagehand version")
        XCTAssertFalse((version.value as? String ?? "").isEmpty)
        licences.waitToExist().tap()
        let notice = app.element("software-notices").waitToExist().label
        XCTAssertTrue(notice.contains("Stagehand"))
        XCTAssertTrue(notice.contains("Marionette"))
        XCTAssertTrue(notice.contains("Turing Software, LLC"))
    }

    @MainActor
    func testSettingsInputAndClipboard() {
        let app = XCUIApplication.stagehand()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "Settings")
        let natural = app.switches["natural-scrolling"].waitToExist()
        XCTAssertEqual(natural.value as? String, "1", "natural scrolling is on by default")
        app.buttons["Automatically"].waitToExist().tap()
        app.buttons["When You Paste"].waitToExist().tap()
        XCTAssertFalse(app.buttons["SSH Keys"].exists, "SSH keys have their own page")
    }

    @MainActor
    func testSSHKeysAreMadeImportedAndListed() {
        let app = XCUIApplication.stagehand()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "SSH Keys")
        app.staticTexts["No SSH Keys"].waitToExist()

        // A new key: an older type warns about its strength, and an unnamed key gets a generic name.
        app.buttons["New Key"].firstMatch.waitToExist().tap()
        app.navigationBars["New SSH Key"].waitToExist()
        app.buttons["ssh-key-type"].waitToExist().tap()
        app.buttons["RSA"].waitToExist().tap()
        app.buttons["ssh-key-strength"].waitToExist().tap()
        app.buttons["1024"].waitToExist().tap()
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A 1024-bit RSA key can be broken.")).firstMatch.waitToExist()
        app.buttons["Create"].tap()
        app.element("ssh-key-RSA 1024 Key").waitToExist()
        XCTAssertTrue(app.buttons["Copy Public Key"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "SHA256:")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Backed Up"].exists, "backed up, and out of iCloud Keychain, unless chosen")

        // The Secure Enclave keeps a key out of backups and iCloud Keychain.
        app.buttons["add-ssh-key"].tap()
        app.buttons["New Key"].waitToExist().tap()
        app.staticTexts["Storage"].waitToExist().tap()
        let enclave = app.switches["secure-enclave"].waitToExist()
        flip(enclave)
        XCTAssertEqual(app.switches["include-in-backups"].value as? String, "0")
        XCTAssertEqual(app.switches["include-in-icloud"].value as? String, "0")
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "The key is stored in the Secure Enclave")).firstMatch.waitToExist()
        flip(app.switches["require-owner"])
        app.textFields["ssh-key-name"].tap()
        app.textFields["ssh-key-name"].typeText("Enclave")
        app.buttons["Create"].tap()
        app.element("ssh-key-Enclave").waitToExist()
        XCTAssertTrue(app.staticTexts["Secure Enclave · Face ID"].exists)

        // What is not a private key is refused, in the form.
        app.buttons["add-ssh-key"].tap()
        app.buttons["Import Existing Key"].waitToExist().tap()
        app.navigationBars["Import SSH Key"].waitToExist()
        XCTAssertFalse(app.buttons["Import"].isEnabled, "nothing pasted yet")
        XCTAssertTrue(app.buttons["choose-ssh-key-file"].exists)
        let text = app.textViews["ssh-key-text"].waitToExist()
        text.tap()
        text.typeText("ssh-ed25519 AAAA not-a-private-key")
        app.buttons["Import"].tap()
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "This isn’t an SSH private key.")).firstMatch.waitToExist()
        app.buttons["Cancel"].tap()

        app.buttons["Known Hosts"].waitToExist().tap()
        app.staticTexts["No Known Hosts"].waitToExist()
    }

    @MainActor
    func testPasswordSecurityKeepsPasswordsOnThisDevice() {
        let app = XCUIApplication.stagehand()
        app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
        app.buttons["Edit"].waitToExist().tap()
        app.staticTexts["Password Security"].waitToExist().tap()
        let owner = app.switches["require-owner"].waitToExist()
        let backups = app.switches["include-in-backups"]
        XCTAssertEqual(owner.value as? String, "0")
        XCTAssertEqual(backups.value as? String, "1")
        XCTAssertFalse(app.switches["include-in-icloud"].exists, "passwords stay out of iCloud Keychain")
        flip(owner)
        XCTAssertEqual(owner.value as? String, "1")
        XCTAssertEqual(backups.value as? String, "1", "Face ID and backups go together")

        // Without a password there is nothing to keep.
        let password = app.secureTextFields["password"]
        password.tap()
        password.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        password.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertFalse(app.switches["require-owner"].isEnabled)
    }

    /// Taps a switch where its control is: tapping a form row's title does not toggle it.
    @MainActor
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    @MainActor
    private func openLibraryMenuItem(_ app: XCUIApplication, _ title: String) {
        if !app.buttons[title].exists { app.buttons["More"].firstMatch.tap() }
        app.buttons[title].waitToExist().tap()
    }

    /// A hardware keyboard's combinations go to the remote machine as key codes, not as text.
    @MainActor
    func testHardwareKeyCombination() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // A plain key first: on the iOS 26.1 simulator the first ⌘ combination XCUITest types after a
        // launch never reaches the app.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"), "the remote display takes hardware keys: \(app.remoteDisplay.value ?? "")")
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 key presses"))
        app.typeKey("a", modifierFlags: .command)
        // ⌘ down and A down: two more key presses, and nothing more typed.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “b”"))
    }

    /// This device's clipboard goes to the remote computer when the user pastes: with the system
    /// paste control on the keyboard bar, then with ⌘V on a hardware keyboard.
    ///
    /// The clipboard is set by this runner, so to the app it is another app's. The system paste
    /// control hands it over without iOS asking. ⌘V and the strip's own paste glyph read it in the
    /// press; on iOS 26.1 such a read, triggered by XCUITest, can block the app's main thread until
    /// the test times out, so the ⌘V half runs on iOS 27 and later.
    @MainActor
    func testClipboardHardwarePasteAndPasteControl() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // The simulated Mac puts something on the clipboard as it connects; let that land first.
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.element("clipboard-changed").exists, "a remote copy is not news")

        // A plain key first: on a freshly booted simulator the first ⌘ combination XCUITest types is
        // dropped before it reaches the app.
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 key presses"))

        UIPasteboard.general.string = "from the phone"
        app.element("clipboard-changed").waitToExist(10)
        app.showInputPanel("System Keyboard")
        app.element("accessory-paste").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clipboard sends"))
        // ⌘ down, then V down: the paste reached the Mac as ⌘V.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))
        XCTAssertTrue(app.element("clipboard-changed").waitForNonExistence(timeout: 5))
        app.element("accessory-dismiss").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))

        guard #available(iOS 27, *) else { return }
        // The remote display takes the hardware keyboard back from the system keyboard's field a
        // moment after that has gone; a key pressed before then is lost.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.typeKey("v", modifierFlags: .command)
        // The simulator loses a hardware key now and then. Pressed again only if nothing at all
        // arrived: a ⌘V that came as keys without the clipboard is a failure, not a lost key.
        if !app.waitForRemoteDisplay(containing: "2 clipboard sends", timeout: 5),
           (app.remoteDisplay.value as? String ?? "").contains("3 key presses") {
            app.typeKey("v", modifierFlags: .command)
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clipboard sends"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "5 key presses"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertFalse(app.element("clipboard-changed").exists)
    }

    @MainActor
    func testLongEdgeShowsFilesAndQualityOutsideMore() {
        let app = XCUIApplication.stagehand(scenario: "standard", autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Standard"))
        let grip = app.buttons["collapse-controls"].waitToExist()
        let left = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: left)
        let files = app.buttons["open-files"].waitToExist()
        let quality = app.buttons["quality-menu"].waitToExist()
        XCTAssertFalse(files.frame.intersects(quality.frame))
        XCTAssertFalse(app.buttons["mute-sound"].exists)
        quality.tap()
        app.buttons["Full Quality"].waitToExist().tap()
        let strip = app.element("control-strip").frame
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["Disconnect"].waitToExist()
        // XCTest can still see the strip behind the menu. No second copy belongs in the menu.
        for id in ["open-files", "quality-menu"] {
            for button in app.buttons.matching(identifier: id).allElementsBoundByIndex {
                XCTAssertTrue(strip.contains(button.frame), "\(id) also appeared in More")
            }
        }
    }

    @MainActor
    func testFilesBrowseAndDownload() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.tapSessionControl("open-files")
        // The simulated Mac's home folder.
        app.element("file-Documents").waitToExist().tap()
        app.element("file-Readme.txt").waitToExist().tap()
        let transfer = app.element("transfer-Readme.txt").waitToExist()
        let saved = NSPredicate(format: "label CONTAINS %@", "Saved to Files")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: saved, object: transfer)], timeout: 15), .completed)
        app.buttons["files-up"].tap()
        app.element("file-Documents").waitToExist()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.remoteDisplay.waitForExistence(timeout: 5))
    }

    @MainActor
    func testAppShortcutsFromAHardwareKeyboard() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // A plain key first: the simulator drops the first modified key after a launch.
        app.typeFirstHardwareKey()

        // ⌃⌥⌘F is the app's own: full screen, and the Mac never sees an F.
        let chord: XCUIElement.KeyModifierFlags = [.control, .option, .command]
        app.typeKey("f", modifierFlags: chord)
        app.buttons["exit-full-screen"].waitToExist()
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        app.typeKey("f", modifierFlags: chord)
        app.buttons["enter-full-screen"].waitToExist()
        // ⌃⌥⌘K presses the keyboard control: the on-screen input from Settings comes, then goes.
        app.typeKey("k", modifierFlags: chord)
        XCTAssertEqual(app.buttons["input-panel"].waitToExist().value as? String, "System Keyboard")
        app.typeKey("k", modifierFlags: chord)
        XCTAssertEqual(app.buttons["input-panel"].waitToExist().value as? String, "Hidden")
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("typed “b”,"), "only the b was typed at the Mac: \(app.remoteDisplay.value ?? "")")

        // Any other combination is the Mac's, ⌘ ones included: ⌘W closes a window there, not this session.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.remoteDisplay.exists)
        app.buttons["more-menu"].waitToExist()

        // ⌃⌥⌘W disconnects; in the library the usual ⌘N adds a computer.
        app.typeKey("w", modifierFlags: chord, until: app.buttons["computer-Studio Mac"])
        app.typeKey("n", modifierFlags: .command, until: app.textFields["address"])
    }

    @MainActor
    func testLibraryShortcutsFromAHardwareKeyboard() {
        let app = XCUIApplication.stagehand()
        app.buttons["computer-Studio Mac"].waitToExist()
        // ⌘N first: iOS has no use of its own for it, so it can be pressed again when the simulator
        // loses the first key after a launch.
        app.typeKey("n", modifierFlags: .command, until: app.textFields["address"])
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.textFields["address"].waitForNonExistence(timeout: 5))
        // iOS sometimes takes ⌘, for itself and opens the Settings app at its top level: about half
        // the time on the iPhone 17 simulator, now and then on the iPad Pro (both iOS 27.0). Not yet
        // checked on a device.
        XCTExpectFailure("iOS can take ⌘, and open the Settings app", options: .nonStrict())
        addTeardownBlock { @MainActor in XCUIApplication(bundleIdentifier: "com.apple.Preferences").terminate() }
        app.typeKey(",", modifierFlags: .command)
        app.switches["natural-scrolling"].waitToExist()
    }

    @MainActor
    func testInAWindowTheSessionIsAlwaysFullScreen() {
        let app = XCUIApplication.stagehand(autoConnect: true, extra: ["-StagehandWindowed"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // No title bar, and nothing that leaves full screen: the session is the window.
        app.buttons["more-menu"].waitToExist()
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        XCTAssertFalse(sessionTitle(in: app).exists)
        XCTAssertFalse(app.buttons["exit-full-screen"].exists)
        app.buttons["scale-to-fit"].waitToExist()
        XCTAssertFalse(app.buttons["Full Screen"].exists)
        let top = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        let grip = app.buttons["collapse-controls"].waitToExist()
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: top)
        XCTAssertLessThan(app.element("control-strip").frame.midY, app.remoteDisplay.frame.midY)
        XCTAssertGreaterThanOrEqual(grip.frame.minY.rounded(), 44)
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["Disconnect"].waitToExist().tap()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    @MainActor
    func testMovingTheToolbarAndItsHandleDoesNotClickTheDesktop() throws {
        let app = XCUIApplication.stagehand(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let centre = CGVector(dx: 0.5, dy: 0.5)
        let strip = app.element("control-strip")
        let grip = app.buttons["collapse-controls"].waitToExist()
        let more = app.buttons["more-menu"].waitToExist()
        let left = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        grip.coordinate(withNormalizedOffset: centre).press(forDuration: 0.15, thenDragTo: left)
        XCTAssertLessThan(strip.frame.width, strip.frame.height)
        XCTAssertLessThan(strip.frame.midX, app.remoteDisplay.frame.midX)
        XCTAssertLessThanOrEqual(grip.frame.maxY, app.buttons["toggle-input-mode"].frame.minY)
        XCTAssertFalse(app.buttons["enter-full-screen"].frame.intersects(app.buttons["input-panel"].frame))
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        let fitted = try XCTUnwrap(value.components(separatedBy: ", ").first { $0.hasPrefix("zoom ") })
        grip.tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: fitted), "the grip still needs room beside the desktop")
        let top = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18))
        handle.coordinate(withNormalizedOffset: centre).press(forDuration: 0.15, thenDragTo: top)
        handle.tap()
        grip.waitToExist()
        XCTAssertGreaterThan(strip.frame.width, strip.frame.height)
        XCTAssertLessThan(strip.frame.midY, app.remoteDisplay.frame.midY)
        XCTAssertFalse(grip.frame.intersects(more.frame))
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        grip.waitToExist()
        XCTAssertLessThan(strip.frame.midY, app.remoteDisplay.frame.midY)
    }

    @MainActor
    func testDraggingTheInputButtonToTheTopKeepsNoticesClear() {
        let app = XCUIApplication.stagehand(scenario: "fallback", autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Standard"))
        let notice = app.element("session-banner").waitToExist()
        let mode = app.buttons["toggle-input-mode"].waitToExist()
        let top = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        mode.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: top)
        XCTAssertLessThan(app.element("control-strip").frame.maxY, notice.frame.minY)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "touch mode"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 clicks"))
        app.buttons["collapse-controls"].tap()
        XCTAssertLessThan(app.buttons["expand-controls"].waitToExist().frame.maxY, notice.frame.minY)
    }

    @MainActor
    func testEnteringFullScreenWithTwoTapsDoesNotClickTheDesktop() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let centre = CGVector(dx: 0.5, dy: 0.5)
        let top = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        let grip = app.buttons["collapse-controls"].waitToExist()
        grip.coordinate(withNormalizedOffset: centre).press(forDuration: 0.15, thenDragTo: top)
        app.buttons["enter-full-screen"].waitToExist().coordinate(withNormalizedOffset: centre).doubleTap()
        app.buttons["exit-full-screen"].waitToExist()
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks, 0 secondary clicks"))
    }

    @MainActor
    func testDoubleTappingTheGripDoesNotClickTheDesktop() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let grip = app.buttons["collapse-controls"].waitToExist()
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
    }

    @MainActor
    func testControlStripFoldsAndOpens() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["collapse-controls"].waitToExist().tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.buttons["more-menu"].waitForNonExistence(timeout: 5))
        handle.tap()
        app.buttons["more-menu"].waitToExist()
        // Folding and opening the strip clicks nothing on the Mac.
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
    }

    @MainActor
    func testOpeningTheTrackpadWithTwoTapsDoesNotPaste() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.waitForTheMacsCopy()
        // On a portrait phone this puts Paste where the input button was as the strip moves up.
        let grip = app.buttons["collapse-controls"].waitToExist()
        let side = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.26))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: side)
        app.showInputPanel("Trackpad")
        let control = app.buttons["input-panel"]
        control.tap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        app.element("deck-trackpad").waitToExist()
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clipboard sends"))
    }

    @MainActor
    func testSwitchingFromTrackpadToKeyboardDoesNotClickTheDesktop() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("Trackpad")
        let button = app.buttons["show-system-keyboard"].waitToExist()
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks, 0 secondary clicks"))
    }

    @MainActor
    func testFloatingTrackpad() {
        let app = XCUIApplication.stagehand(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))

        app.showInputPanel("Trackpad")
        let trackpad = app.element("deck-trackpad").waitToExist()
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        XCTAssertLessThanOrEqual(app.element("control-strip").frame.maxY, app.element("input-deck").frame.minY + 1)

        app.showInputPanel("Hidden")
        XCTAssertTrue(trackpad.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testLaptopKeyboardModifiers() {
        let app = openSessionForControls(docked: true)
        let command = app.element("mac-keyboard").descendants(matching: .any).matching(identifier: "modifier-command").firstMatch
        command.waitToExist()
        // Whatever trackpad the keys leave room for lies beside them, never over one.
        let beside = app.element("deck-trackpad")
        if beside.exists { XCTAssertFalse(beside.frame.intersects(app.element("mac-key-a").frame)) }
        command.tap()
        XCTAssertEqual(command.value as? String, "On for the next key")
        command.tap()
        XCTAssertEqual(command.value as? String, "Locked")
        command.tap()
        XCTAssertEqual(command.value as? String, "Off")
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))
        let shift = app.element("mac-keyboard").descendants(matching: .any).matching(identifier: "modifier-shift").firstMatch
        shift.tap()
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “aA”"))
        XCTAssertEqual(shift.value as? String, "Off", "a one-shot modifier is used up by the key")
    }

    /// Finish launching the library before starting the renderer on a cold simulator.
    @MainActor
    private func openSessionForControls(docked: Bool = false) -> XCUIApplication {
        let extra = docked ? ["-StagehandFoldOverride", "docked"] : []
        let app = XCUIApplication.stagehand(scenario: "controls", extra: extra)
        app.buttons["computer-Studio Mac"].waitToExist(60).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance", timeout: 60))
        return app
    }

    @MainActor
    func testFoldedLikeALaptopTheKeysAndTrackpadShareTheLowerPane() {
        let app = openSessionForControls(docked: true)
        let controls = app.buttons["more-menu"].waitToExist()
        let keyboard = app.element("mac-keyboard").waitToExist()
        let trackpad = app.element("deck-trackpad").waitToExist()
        let expand = app.buttons["expand-trackpad"].waitToExist()
        let keys = app.buttons["show-mac-keyboard"].waitToExist()
        XCTAssertFalse(app.buttons["collapse-controls"].exists)
        XCTAssertFalse(app.buttons["expand-controls"].exists)
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        XCTAssertTrue(keys.isSelected)
        XCTAssertLessThanOrEqual(app.remoteDisplay.frame.maxY, controls.frame.minY)
        XCTAssertLessThanOrEqual(controls.frame.maxY, keyboard.frame.minY)
        XCTAssertLessThanOrEqual(keyboard.frame.maxY, trackpad.frame.minY)
        let smallPad = trackpad.frame
        app.element("mac-key-a").tap()
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))

        app.buttons["toggle-input-mode"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))
        XCTAssertTrue(keyboard.exists)
        expand.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(expand.isSelected)
        XCTAssertGreaterThan(trackpad.frame.height, smallPad.height)
        XCTAssertLessThanOrEqual(controls.frame.maxY, trackpad.frame.minY)
        keys.tap()
        keyboard.waitToExist()
        XCTAssertTrue(keys.isSelected)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
    }

    @MainActor
    func testTheFoldedConnectionMenuStillWarnsAboutPlainVNC() {
        let app = XCUIApplication.stagehand(scenario: "vnc", autoConnect: true, extra: ["-StagehandFoldOverride", "docked"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Not Secure", timeout: 30))
        let connection = app.buttons["connection-menu"].waitToExist()
        XCTAssertTrue((connection.value as? String ?? "").contains("Not Secure"))
    }

    @MainActor
    func testDesktopOnlyClearsTheInputDeckAndRestoresControlsOnDemand() {
        let app = openSessionForControls()
        app.buttons["input-panel"].waitToExist().tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.buttons["more-menu"].tap()
        app.buttons["desktop-only"].waitToExist().tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["more-menu"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        XCTAssertTrue(app.remoteDisplay.exists)
        app.showControls()
        XCTAssertEqual(app.buttons["input-panel"].waitToExist().value as? String, "Hidden")
        app.exitFullScreen()
    }

    @MainActor
    func testTheTrackpadBesideTheMacKeyboardGrowsOverTheKeysWhileAFingerCrossesThem() {
        let app = openSessionForControls(docked: true)
        let keyboard = app.element("mac-keyboard").waitToExist()
        let trackpad = app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(trackpad.frame.intersects(app.element("mac-key-a").frame), "the trackpad is beside the keys")
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))

        // Slide before tapping the trackpad. A tap immediately followed by a slide is a drag.
        // The pointer goes with the finger, and no key is pressed where it lifts.
        let start = trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.element("mac-key-g").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”,"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // With the finger up the keys are keys again.
        app.element("mac-key-g").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “ag”"), "\(app.remoteDisplay.value ?? "")")
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))

        app.buttons["expand-trackpad"].waitToExist().tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["expand-trackpad"].isSelected)
        // The trackpad alone is the whole deck, and its button is where the other was.
        let restore = app.buttons["show-mac-keyboard"].waitToExist()
        app.element("deck-trackpad").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clicks"))
        restore.tap()
        app.element("mac-keyboard").waitToExist()
        XCTAssertTrue(restore.isSelected)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “ag”,"), "\(app.remoteDisplay.value ?? "")")
    }
}
