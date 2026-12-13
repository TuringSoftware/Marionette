// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for Stagehand.
// Modified 2026-12-12. Test the laptop deck and session controls.

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import StagehandKit

@MainActor
@Suite struct RememberedStateTests {
    @Test func aFirstSessionShowsTheWholeInterface() throws {
        let model = try Fixture().makeModel()
        #expect(model.uiState.inputPanel == .hidden)
        #expect(!model.uiState.isKeyboardRequested)
        #expect(model.uiState.deckSurface == nil)
        #expect(!model.uiState.isFullScreen)
        #expect(!model.uiState.areControlsCollapsed)
        #expect(model.uiState.inputMode == .touch)
    }

    @Test func theKeyboardControlShowsAndHidesTheOnScreenInput() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        // With nothing chosen yet, the one in Settings: the system keyboard unless changed.
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .systemKeyboard)
        #expect(model.uiState.isKeyboardRequested)
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .hidden)
        #expect(!model.uiState.isKeyboardRequested)
        // One chosen from the menu is what the control brings back afterwards.
        model.setInputPanel(.trackpad)
        #expect(model.uiState.deckSurface == .trackpad)
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .hidden)
        #expect(model.uiState.deckSurface == nil)
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .trackpad)

        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.inputPanel = .hidden
        preferences.defaultInputPanel = .deckKeyboard
        preferences.save(to: fixture.defaults)
        let next = fixture.makeModel()
        next.toggleInputPanel()
        #expect(next.uiState.isKeyboardRequested)
        #expect(next.uiState.deckSurface == nil)
    }

    @Test func onlyTheLaptopPaneUsesTheMacKeyboard() throws {
        let fixture = try Fixture()
        var saved = SessionPreferences()
        saved.inputPanel = .deckKeyboard
        saved.save(to: fixture.defaults)
        let model = fixture.makeModel()
        #expect(model.uiState.isKeyboardRequested)
        #expect(!InputPanel.shown.contains(.deckKeyboard))
        #expect(!InputPanel.choices(docked: false).contains(.deckKeyboard))
        model.setInputPanel(.deckKeyboard)
        #expect(model.uiState.isKeyboardRequested)
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        #expect(!model.uiState.isKeyboardRequested)
        model.setDeckDocked(false)
        #expect(model.uiState.isKeyboardRequested)
    }


    @Test func theNextSessionStartsTheWayTheLastOneWasLeft() throws {
        let fixture = try Fixture()
        let first = fixture.makeModel()
        first.setInputPanel(.systemKeyboard)
        first.setFullScreen(true)
        first.setControlsCollapsed(true)
        first.setAccessoryPage(.functionKeys)
        first.setScaleToFit(false)
        first.setInputMode(.trackpad)

        let next = fixture.makeModel()
        #expect(next.uiState.inputPanel == .systemKeyboard)
        #expect(next.uiState.isFullScreen)
        #expect(next.uiState.areControlsCollapsed)
        #expect(next.uiState.accessoryPage == .functionKeys)
        #expect(next.uiState.zoomMode == .actualSize)
        #expect(next.uiState.inputMode == .trackpad)
    }

    @Test func aFittedDesktopKeepsTheMenuAndDockClearOfTheSessionControls() async throws {
        let model = try await Fixture().connectedModel()
        let insets = ViewInsets(top: 68, left: 62, bottom: 76, right: 62)
        let size = CGSize(width: 874, height: 402)
        model.stageLayoutChanged(size: size, safeArea: insets, deviceScale: 3)
        let fitted = model.uiState.viewport.contentFrame
        #expect(fitted.minY >= insets.top && fitted.maxY <= size.height - insets.bottom)
        #expect(fitted.minX >= insets.left && fitted.maxX <= size.width - insets.right)
        model.setFullScreen(true)
        model.stageLayoutChanged(size: size, safeArea: .zero, deviceScale: 3)
        #expect(model.uiState.viewport.contentFrame.height > fitted.height)
        model.setFullScreen(false)
        model.stageLayoutChanged(size: size, safeArea: insets, deviceScale: 3)
        #expect(model.uiState.viewport.contentFrame == fitted)
        model.disconnect()
    }

    @Test func inAWindowTheSessionIsAlwaysFullScreenAndTheSavedChoiceIsLeftAlone() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let insets = ViewInsets(top: 60, bottom: 20)
        model.stageLayoutChanged(size: CGSize(width: 700, height: 500), safeArea: insets, deviceScale: 2)
        #expect(!model.uiState.showsFullScreen)

        model.setWindowed(true)
        #expect(model.uiState.showsFullScreen)
        #expect(!model.uiState.isFullScreen)
        #expect(model.uiState.viewport.safeAreaInsets == insets)
        // There is no leaving full screen in a window, and no entering it for later either.
        model.setFullScreen(false)
        #expect(model.uiState.showsFullScreen)
        model.setFullScreen(true)
        #expect(!model.uiState.isFullScreen)
        #expect(!SessionPreferences(defaults: fixture.defaults).isFullScreen)
        model.stageLayoutChanged(size: CGSize(width: 900, height: 640), safeArea: insets, deviceScale: 2)
        #expect(model.uiState.viewport.availableRect.width == 900)
        #expect(model.uiState.viewport.availableRect.height == 560)

        // Back to the whole screen: the title bar returns, as the user had it, over the picture.
        model.setWindowed(false)
        #expect(!model.uiState.showsFullScreen)
        #expect(model.uiState.viewport.safeAreaInsets == insets)

        // A user who chose full screen keeps it through a spell in a window.
        model.setFullScreen(true)
        model.setWindowed(true)
        model.setWindowed(false)
        #expect(model.uiState.isFullScreen)
        #expect(SessionPreferences(defaults: fixture.defaults).isFullScreen)
        model.disconnect()
    }

    @Test func foldedLikeALaptopTheLowerPaneFollowsTheKeyboardControl() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setInputPanel(.systemKeyboard)
        model.setKeyboardOverlap(328)
        model.setDeckDocked(true)
        #expect(model.uiState.bottomObstruction == 0)
        #expect(model.uiState.viewport.obstructionInsets == .zero)
        // The pane below the fold is always in use: the system keyboard becomes the Mac keyboard.
        #expect(!model.uiState.isKeyboardRequested)
        #expect(model.uiState.inputPanel == .deckKeyboard)
        #expect(model.uiState.deckSurface == .keyboard)
        // The pointer control is the picture's own business; the pane does not follow it.
        model.setInputMode(.trackpad)
        #expect(model.uiState.deckSurface == .keyboard)
        // The two the pane cannot hold cannot be chosen.
        model.setInputPanel(.hidden)
        model.setInputPanel(.systemKeyboard)
        #expect(model.uiState.inputPanel == .deckKeyboard)
        // Unfolded, the panel docking replaced is back, and it was what stayed remembered.
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .systemKeyboard)
        model.setDeckDocked(false)
        #expect(model.uiState.inputPanel == .systemKeyboard)
        #expect(model.uiState.isKeyboardRequested)

        // Docked again, the keyboard control switches between the trackpad and the Mac keyboard only.
        model.setDeckDocked(true)
        model.toggleInputPanel()
        #expect(model.uiState.deckSurface == .trackpad)
        model.toggleInputPanel()
        #expect(model.uiState.deckSurface == .keyboard)
        model.setDeckDocked(false)
    }

    @Test func foldedLikeALaptopNothingAtTheBottomBecomesTheMacKeyboard() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        // Switching the lower pane is about that pane only: unfolded, nothing is at the bottom
        // again, and the keyboard control still brings up what it did before.
        model.toggleInputPanel()
        #expect(model.uiState.deckSurface == .trackpad)
        model.setDeckDocked(false)
        #expect(model.uiState.inputPanel == .hidden)
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .hidden)
        #expect(model.panelForKeyboardControl == .systemKeyboard)
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .systemKeyboard)
    }

    @Test func foldedLikeALaptopTheTrackpadChosenUnfoldedStaysTheTrackpad() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setInputPanel(.trackpad)
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .trackpad)
    }

    @Test func foldedLikeALaptopTheLowerPaneHoldsWhatWasLastChosenThere() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setDeckDocked(true)
        model.setInputPanel(.trackpad)
        model.setDeckDocked(false)
        // Whatever is at the bottom unfolded, the next fold brings back the trackpad.
        model.setInputPanel(.systemKeyboard)
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .trackpad)
        model.setInputPanel(.deckKeyboard)
        model.setDeckDocked(false)
        model.setInputPanel(.trackpad)
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        model.setDeckDocked(false)
        #expect(model.uiState.inputPanel == .trackpad)

        // And in the next session.
        #expect(SessionPreferences(defaults: fixture.defaults).dockedInputPanel == .deckKeyboard)
        let next = fixture.makeModel()
        next.setDeckDocked(true)
        #expect(next.uiState.deckSurface == .keyboard)
        next.toggleInputPanel()
        let last = fixture.makeModel()
        last.setInputPanel(.systemKeyboard)
        last.setDeckDocked(true)
        #expect(last.uiState.deckSurface == .trackpad)
    }

    /// Two windows on an iPad each have a session; the choice made in one is the one the other
    /// folds to, even when the other saves its own preferences in between.
    @Test func foldedLikeALaptopTheChoiceMadeInAnotherWindowIsKept() throws {
        let fixture = try Fixture()
        let first = fixture.makeModel()
        let second = fixture.makeModel()
        first.setDeckDocked(true)
        first.setInputPanel(.trackpad)
        first.setDeckDocked(false)
        second.setDeckDocked(true)
        second.setInputPanel(.deckKeyboard)
        first.setFullScreen(true)
        first.setDeckDocked(true)
        #expect(first.uiState.deckSurface == .keyboard)
        #expect(SessionPreferences(defaults: fixture.defaults).dockedInputPanel == .deckKeyboard)
    }

    @Test func desktopOnlySurvivesACompleteLaptopCycle() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setInputPanel(.systemKeyboard)
        model.setZoomMode(.actualSize)
        model.showDesktopOnly()
        #expect(model.uiState.zoomMode == .fit)
        #expect(model.uiState.isFullScreen && model.uiState.areControlsCollapsed)
        #expect(model.uiState.inputPanel == .hidden)

        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        model.toggleInputPanel()
        model.setDeckDocked(false)
        #expect(model.uiState.deckSurface == nil)
        #expect(!model.uiState.isKeyboardRequested)
        #expect(model.uiState.isFullScreen && model.uiState.areControlsCollapsed)
        model.setControlsCollapsed(false)
        model.toggleInputPanel()
        #expect(model.uiState.isKeyboardRequested)
    }

    @Test func theFoldHasItsOwnControlsAndNeverChangesTheUnfoldedDesktop() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setDeckDocked(true)
        #expect(model.uiState.showsFullScreen)
        #expect(!model.uiState.isFullScreen)
        model.setInputPanel(.trackpad)
        model.setDeckDocked(false)
        #expect(!model.uiState.showsFullScreen)
        #expect(!model.uiState.areControlsCollapsed)
        #expect(model.uiState.inputPanel == .hidden)

        model.setFullScreen(true)
        model.setControlsCollapsed(true)
        model.setDeckDocked(true)
        #expect(model.uiState.inputPanel == .trackpad)
        model.setInputPanel(.deckKeyboard)
        model.setDeckDocked(false)
        #expect(model.uiState.isFullScreen && model.uiState.areControlsCollapsed)
        #expect(model.uiState.inputPanel == .hidden)
        let next = fixture.makeModel()
        #expect(next.uiState.isFullScreen && next.uiState.areControlsCollapsed)
        #expect(next.uiState.inputPanel == .hidden)
    }

    @Test(arguments: [InputPanel.trackpad, .systemKeyboard])
    func viewOnlyLeavesTheRememberedInputPanelForTheNextSession(_ panel: InputPanel) throws {
        var fixture = try Fixture()
        fixture.makeModel().setInputPanel(panel)
        fixture.computer.observeOnly = true
        let model = fixture.makeModel()
        model.toggleInputPanel()
        model.setFullScreen(true)
        #expect(model.uiState.inputPanel == .hidden)
        #expect(!model.uiState.isKeyboardRequested)
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == panel)
    }

    @Test func anEdgeWithoutAFractionCentresTheToolbar() throws {
        let fixture = try Fixture()
        fixture.defaults.set(DisplayEdge.top.rawValue, forKey: "session.controlsEdge")
        #expect(fixture.makeModel().uiState.controlStripPosition == ControlStripPosition(edge: .top))
    }

    @Test func movingTheHandleSurvivesFoldingAndReconnecting() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        #expect(model.uiState.controlStripPosition == nil)
        model.setControlsCollapsed(true)
        let position = ControlStripPosition(edge: .left, fraction: 0.7)
        model.moveControls(to: position)
        model.setDeckDocked(true)
        model.moveControls(to: ControlStripPosition(edge: .top))
        model.setDeckDocked(false)
        #expect(model.uiState.controlStripPosition == position)
        let next = fixture.makeModel()
        #expect(next.uiState.controlStripPosition == position)
        #expect(next.uiState.areControlsCollapsed)
    }

    @Test func muteIsRemembered() throws {
        let fixture = try Fixture()
        fixture.makeModel().setAudioMuted(true)
        #expect(SessionPreferences(defaults: fixture.defaults).isAudioMuted)
    }

    @Test func aPinchedZoomIsNotRememberedButTheModeBeforeItIs() throws {
        let fixture = try Fixture()
        let first = fixture.makeModel()
        first.setZoomMode(.actualSize)
        first.uiState.viewport.setMode(.free)
        first.setInputPanel(.trackpad)   // saves again while the zoom is free
        #expect(fixture.makeModel().uiState.zoomMode == .actualSize)
    }

    @Test func aComputerFoundOnTheNetworkIsSavedWhenTheUserKeepsItsPassword() async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.computer = ComputerConfiguration(name: "Found Mac", host: "found.local")
        let model = fixture.makeModel()
        #expect(!model.prompts.isComputerSaved)
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { model.phase == .connected }

        let saved = try #require(fixture.repository.record(id: model.computer.id))
        #expect(saved.configuration.host == "found.local")
        #expect(saved.configuration.username == "demo")
        #expect(saved.lastConnected != nil)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: model.computer)) == "demo")
        #expect(model.prompts.isComputerSaved)
        model.disconnect()
    }

    @Test func aComputerFoundOnTheNetworkIsLeftOutWhenTheUserDoesNotKeepIt() async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.computer = ComputerConfiguration(name: "Found Mac", host: "found.local")
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: false)
        try await waitUntil { model.phase == .connected }

        #expect(fixture.repository.record(id: model.computer.id) == nil)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: model.computer)) == nil)
        model.disconnect()
    }

    @Test func theAddressDemoIsTheDemo() {
        #expect(ComputerConfiguration(host: "demo").isDemoAddress)
        #expect(ComputerConfiguration(host: " Demo ").isDemoAddress)
        #expect(!ComputerConfiguration(host: "demo.local").isDemoAddress)
        #expect(!ComputerConfiguration.demo.isDemoAddress)
    }
}
