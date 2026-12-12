// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Adapt session controls to the fold and full-screen desktop.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MarionetteKit

/// The floating controls and the fitted picture share the same measurements. The stage itself
/// stays the size of the window, so changing controls cannot request a new resolution from the Mac.
@MainActor
struct ControlStripLayout {
    let insets: EdgeInsets
    let barEdge: HorizontalEdge?
    let isVertical: Bool
    let usesSides: Bool
    let bottom: CGFloat
    let fittedInsets: EdgeInsets

    init(insets: EdgeInsets, barEdge: HorizontalEdge?, session: SessionModel, docked: Bool, landscapeWidth: CGFloat) {
        self.insets = insets
        self.barEdge = barEdge
        let ui = session.uiState
        isVertical = barEdge != nil && ui.bottomObstruction == 0 && !ui.isPasswordEntryPresented
        // A short landscape keyboard leaves space beside the picture for two groups of buttons.
        // Each group needs at most 156 points, plus 12 points at the edge and 8 by the Mac.
        let sideWidth = 156.0 + 12 + 8
        usesSides = landscapeWidth >= 2 * sideWidth + 220 && barEdge == nil && ui.bottomObstruction > 0
            && !ui.isPasswordEntryPresented && !session.transfers.hasActivity
        bottom = max(ui.bottomObstruction + 8, ui.showsFullScreen ? 10 : insets.bottom + 4)
        var fit = insets
        // The Duo keeps a side inset for its vertical navigation bar even when the bar is
        // hidden. Return that space to the desktop. Preserve the opposite edge and camera.
        if ui.showsFullScreen {
            if !ui.isWindowed { fit.bottom = 0 }
            if barEdge == .leading { fit.leading = 0 }
            if barEdge == .trailing { fit.trailing = 0 }
        }
        let showsStrip = !docked && (!ui.areControlsCollapsed || session.transfers.hasActivity)
        if showsStrip || ui.isPasswordEntryPresented {
            // A row of 44-point buttons and a little separation from the edge of the picture.
            if isVertical {
                if barEdge == .leading { fit.leading = max(insets.leading, 60) }
                if barEdge == .trailing { fit.trailing = max(insets.trailing, 60) }
            } else if usesSides {
                fit.leading += sideWidth
                fit.trailing += sideWidth
                fit.bottom = ui.bottomObstruction
            } else {
                fit.bottom = bottom + 44 + 6
            }
        } else if !docked {
            // The handle is transient. Never move the Mac each time a finger reveals it.
            fit.bottom = max(fit.bottom, ui.bottomObstruction)
        }
        fittedInsets = fit
    }
}

/// The controls live in the lower pane of a folded device. Elsewhere they float in a glass strip
/// that collapses into a fading handle. On the outer display of a closed iPhone Duo the system can
/// put its bars on one side, in which case the floating strip stands vertically.
struct ControlStrip: View {
    let session: SessionModel
    /// No floating layout when the deck has a pane of its own.
    var placement: ControlStripLayout?

    @Namespace private var glass
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.foldContext) private var fold

    /// Held like a book, the fold runs down the screen: the strip keeps to the half after it rather
    /// than sit across it.
    private var foldClearance: CGFloat {
        guard fold.pose == .book, let division = fold.division else { return 0 }
        return division.maxX
    }

    var body: some View {
        if let placement {
            floatingControls(placement)
        } else {
            laptopControls
        }
    }

    private func floatingControls(_ placement: ControlStripLayout) -> some View {
        let ui = session.uiState
        let collapsed = ui.areControlsCollapsed
        let vertical = placement.isVertical
        let bottom = placement.bottom
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return GlassEffectContainer(spacing: 10) {
            layout {
                // Before the controls, so that the fold button keeps its place at the end.
                if session.transfers.hasActivity {
                    StripTransferIndicator(session: session, vertical: vertical)
                        .glassEffectID("transfers", in: glass)
                }
                if !collapsed {
                    if placement.usesSides {
                        sideControls
                    } else if vertical {
                        // The column shares the side strip with the title bar's own buttons above
                        // it, except in full screen, where there are none.
                        controls(vertical: true, compact: !ui.showsFullScreen)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            controls(vertical: false, compact: false)
                            controls(vertical: false, compact: true)
                        }
                    }
                }
                // Faded means removed: a merely transparent view stops taking taps once shown again.
                // With VoiceOver it stays, since the touch that brings it back cannot be found by ear.
                ZStack {
                    if !collapsed || ui.isControlsHandleVisible || voiceOverEnabled {
                        foldButton(collapsed: collapsed, vertical: vertical)
                            .transition(.opacity)
                    }
                }
                // A fixed slot keeps the touch target in place as the handle reappears.
                .frame(width: 44, height: 44)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: vertical ? .infinity : nil, alignment: alignment(collapsed: collapsed, placement: placement))
        .padding(.leading, sidePadding(.leading, placement: placement))
        .padding(.trailing, sidePadding(.trailing, placement: placement))
        .padding(.bottom, bottom)
        // The handle is the way back. A sliding hit target can pass a quick second tap to the Mac.
        .animation(nil, value: collapsed)
        .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: vertical)
        .animation(reduceMotion || ui.isControlsHandleVisible ? nil : .easeOut(duration: 0.2), value: ui.isControlsHandleVisible)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: session.transfers.hasActivity)
        .animation(reduceMotion ? nil : .snappy, value: bottom)
        // Like the session's title bar, the strip is dark glass with light glyphs in either
        // appearance: it floats over a remote screen and its black surround, and has to read on both.
        .environment(\.colorScheme, .dark)
    }

    private func alignment(collapsed: Bool, placement: ControlStripLayout) -> Alignment {
        if placement.isVertical { return placement.barEdge == .leading ? .bottomLeading : .bottomTrailing }
        return collapsed ? .trailing : .center
    }

    /// Centre a column in the side strip the system reserves for its bar.
    private func sidePadding(_ side: HorizontalEdge, placement: ControlStripLayout) -> CGFloat {
        let inset = side == .leading ? placement.insets.leading : placement.insets.trailing
        if placement.isVertical, side == placement.barEdge { return max((inset - 44) / 2, 10) }
        if side == .leading { return max(12 + inset, placement.isVertical ? 0 : foldClearance + 8) }
        return 12 + inset
    }

    // MARK: Laptop

    /// Keep both switches in place when the trackpad expands, clear of every key and gesture.
    private var laptopControls: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 540
            HStack(spacing: 2) {
                connectionMenu
                Spacer(minLength: 0)
                if session.transfers.hasActivity {
                    StripTransferIndicator(session: session, vertical: false)
                }
                inputModeButton
                if session.acceptsInput {
                    SessionPasteControl(session: session, tipArrowEdge: .top)
                }
                if wide {
                    actualSizeButton
                    fitButton
                }
                moreMenu(includesZoom: !wide)
                HStack(spacing: 0) {
                    deckChoice(.deckKeyboard, symbol: "keyboard", id: "show-mac-keyboard")
                    deckChoice(.trackpad, symbol: Self.symbol(for: .trackpad), id: "expand-trackpad")
                }
                .background(.quaternary, in: .capsule)
                .padding(.leading, 6)
                .disabled(!session.acceptsInput)
            }
            .padding(.horizontal, 10)
            .frame(height: 48)
        }
        .frame(height: 48)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("laptop-controls")
    }

    private var connectionMenu: some View {
        let warning = session.info != nil && !session.isSessionEncrypted
        return Menu {
            SessionConnectionMenu(session: session)
        } label: {
            HStack(spacing: 6) {
                if session.info != nil {
                    Image(systemName: warning ? "lock.open.fill" : "lock.fill")
                        .foregroundStyle(warning ? .yellow : Color.secondary)
                }
                Text(warning ? String(localized: "Not Secure") : session.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 5)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .tint(.primary)
        .accessibilityLabel(session.title)
        .accessibilityValue(session.statusLine)
        .accessibilityIdentifier("connection-menu")
    }

    private func deckChoice(_ panel: InputPanel, symbol: String, id: String) -> some View {
        let selected = session.uiState.inputPanel.docked == panel
        return Button {
            session.setInputPanel(panel)
        } label: {
            glyph(symbol)
                .frame(width: 48, height: 40)
                .background(selected ? Color(uiColor: .systemGray3) : .clear, in: .capsule)
                .contentShape(.rect)
                .frame(height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(panel.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(panel.title, systemImage: symbol) }
        .accessibilityIdentifier(id)
    }

    // MARK: Pieces

    private func foldButton(collapsed: Bool, vertical: Bool) -> some View {
        let symbol = vertical
            ? (collapsed ? "chevron.up" : "chevron.down")
            : (collapsed ? "chevron.backward" : "chevron.forward")
        return Button {
            session.setControlsCollapsed(!collapsed)
        } label: {
            glyph(symbol)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .glassEffectID("fold", in: glass)
        .accessibilityLabel(collapsed ? "Show Controls" : "Hide Controls")
        .accessibilityShowsLargeContentViewer { Label(collapsed ? "Show Controls" : "Hide Controls", systemImage: symbol) }
        .accessibilityIdentifier(collapsed ? "expand-controls" : "collapse-controls")
    }

    @ViewBuilder
    private func inputButtons(vertical: Bool) -> some View {
        inputModeButton
        inputPanelButton
        if session.acceptsInput {
            SessionPasteControl(session: session, tipArrowEdge: vertical ? (placement?.barEdge == .leading ? .leading : .trailing) : .bottom)
        }
    }

    private var canExitFullScreen: Bool { session.uiState.isFullScreen && !session.uiState.isWindowed }

    private var exitFullScreenButton: some View {
        item("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left") { setFullScreen(false) }
            .accessibilityIdentifier("exit-full-screen")
    }

    /// On a landscape phone, keep the entire height above the keyboard for the picture.
    private var sideControls: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) { inputButtons(vertical: false) }
                .padding(.horizontal, 6)
                .glassEffect(.regular, in: .capsule)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                if !canExitFullScreen { fitButton }
                moreMenu(includesZoom: true)
                if canExitFullScreen { exitFullScreenButton }
            }
            .padding(.horizontal, 6)
            .glassEffect(.regular, in: .capsule)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-strip")
    }

    private func controls(vertical: Bool, compact: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        return layout {
            inputButtons(vertical: vertical)
            StripDivider(vertical: vertical)
            if !compact { actualSizeButton }
            fitButton
            StripDivider(vertical: vertical)
            moreMenu(includesZoom: compact)
            if canExitFullScreen { exitFullScreenButton }
        }
        .padding(vertical ? .vertical : .horizontal, 6)
        .glassEffect(.regular, in: .capsule)
        .glassEffectID("controls", in: glass)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-strip")
    }

    private var actualSizeButton: some View {
        item("Actual Size", systemImage: "1.magnifyingglass") { session.setZoomMode(.actualSize) }
            .accessibilityIdentifier("actual-size")
    }

    private var fitButton: some View {
        item("Scale to Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { session.setScaleToFit(true) }
            .disabled(session.uiState.zoomMode == .fit)
            .accessibilityIdentifier("scale-to-fit")
    }

    private func glyph(_ systemImage: String) -> some View {
        ControlStripGlyph(systemImage: systemImage)
    }

    /// The strip cannot grow with the text size, so each glyph offers the Large Content Viewer.
    private func item(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(systemImage) }
            .buttonStyle(StripButtonStyle())
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: systemImage) }
    }

    private var inputModeButton: some View {
        let mode = session.uiState.inputMode
        return item("Touch Mode", systemImage: mode == .touch ? "hand.tap" : "cursorarrow.motionlines") {
            session.toggleInputMode()
        }
        .accessibilityValue(mode == .touch ? "Direct Input" : "Trackpad")
        .accessibilityHint("Switches between touching the screen directly and using it as a trackpad")
        .accessibilityIdentifier("toggle-input-mode")
        // The picture is on the monitor: this screen can only be a trackpad.
        .disabled(session.externalDisplayMode == .externalOnly)
    }

    /// A press shows or hides the last panel. A long press chooses one.
    private var inputPanelButton: some View {
        let panel = session.uiState.inputPanel
        // No Large Content Viewer here, unlike the other glyphs: it is shown by holding, and holding
        // this one opens its menu.
        // The glyph is the panel on screen, or the one a press brings up: never a "hide" glyph.
        return Button { session.toggleInputPanel() } label: { glyph(Self.symbol(for: session.panelForKeyboardControl)) }
        .buttonStyle(.plain)
        .accessibilityLabel("On-Screen Input")
        .accessibilityValue(panel.title)
        .accessibilityHint("Shows or hides the on-screen input. Press and hold to choose input type")
        .accessibilityIdentifier("input-panel")
        .contextMenu {
            ForEach(InputPanel.allCases, id: \.self) { option in
                Toggle(isOn: Binding(get: { session.uiState.inputPanel == option }, set: { if $0 { session.setInputPanel(option) } })) {
                    Label(option.title, systemImage: Self.symbol(for: option))
                }
            }
        }
        .disabled(!session.acceptsInput)
    }

    /// The glyph for a panel, here and on the deck's own button.
    static func symbol(for panel: InputPanel) -> String {
        switch panel {
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .deckKeyboard: "command.square"
        case .systemKeyboard: "keyboard"
        case .hidden: "keyboard.chevron.compact.down"
        }
    }

    private func setFullScreen(_ fullScreen: Bool) {
        if reduceMotion {
            session.setFullScreen(fullScreen)
        } else {
            withAnimation(.smooth) { session.setFullScreen(fullScreen) }
        }
    }

    // MARK: More

    private func moreMenu(includesZoom: Bool) -> some View {
        Menu {
            if !session.uiState.isDeckDocked {
                Button("Desktop Only", systemImage: "display") { session.showDesktopOnly() }
                    .accessibilityIdentifier("desktop-only")
                if session.uiState.inputPanel != .deckKeyboard {
                    Button("Mac Keyboard", systemImage: Self.symbol(for: .deckKeyboard)) { session.setInputPanel(.deckKeyboard) }
                        .disabled(!session.acceptsInput)
                        .accessibilityIdentifier("open-mac-keyboard")
                }
            }
            if includesZoom || session.layout.displays.count > 1 || !session.availableExternalDisplayModes.isEmpty {
                Menu("View", systemImage: "display.2") { viewMenuContent(includesZoom: includesZoom) }
                    .accessibilityIdentifier("view-menu")
            }
            if !session.features.qualityPresets.isEmpty {
                Picker("Quality", systemImage: "dial.medium", selection: Binding(get: { session.quality }, set: { session.setQuality($0) })) {
                    ForEach(session.features.qualityPresets, id: \.self) { preset in
                        Text(preset == .adaptive ? "Adaptive Quality" : "Full Quality").tag(preset)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("quality-menu")
            }
            if session.offersHDR {
                // Screen Sharing's symbol for the same setting. Off and disabled where HDR cannot
                // happen; the choice itself is kept for when it can.
                Toggle("High Dynamic Range", systemImage: "square.stack.3d.up", isOn: Binding(get: { session.isHDREnabled && session.isHDRAvailable }, set: { session.setHDREnabled($0) }))
                    .disabled(!session.isHDRAvailable)
                    .accessibilityIdentifier("high-dynamic-range")
            }
            if !session.features.remoteActions.isEmpty || session.features.curtain != .unavailable(.notSupportedByBackend) {
                Section("On the Computer") {
                    ForEach(session.features.remoteActions, id: \.self) { action in
                        Button(action.title, systemImage: action.symbolName) { session.perform(action) }
                    }
                    curtainControl
                }
            }
            Menu("Keyboard Shortcuts", systemImage: "command") {
                ForEach(ShortcutCatalog.Category.allCases, id: \.self) { category in
                    Section(category.title) {
                        ForEach(ShortcutCatalog.shortcuts(in: category)) { shortcut in
                            Button("\(shortcut.title)  \(shortcut.symbols)") { session.perform(shortcut) }
                        }
                    }
                }
            }
            .disabled(!session.acceptsInput)
            Button("Files…", systemImage: "folder") { session.setFilesPresented(true) }
                .accessibilityIdentifier("open-files")
            if session.features.audio.isAvailable {
                Toggle("Mute Sound", systemImage: "speaker.slash", isOn: Binding(get: { session.isAudioMuted }, set: { session.setAudioMuted($0) }))
            }
            Section {
                Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { session.disconnect() }
            }
        } label: {
            glyph("ellipsis")
        }
        // A menu's label takes the accent colour by default; on the strip every glyph is the same.
        .tint(.primary)
        .accessibilityLabel("More")
        .accessibilityShowsLargeContentViewer { Label("More", systemImage: "ellipsis") }
        .accessibilityIdentifier("more-menu")
    }

    /// Curtain mode hides the computer's own screen.
    @ViewBuilder
    private var curtainControl: some View {
        switch session.features.curtain {
        case .available:
            Toggle("Curtain Mode", systemImage: "lock.display", isOn: Binding(get: { session.features.isCurtained }, set: { session.setCurtained($0) }))
                .accessibilityIdentifier("curtain-mode")
        case .unavailable(.notSupportedByBackend):
            EmptyView()
        case .unavailable(let reason):
            // A menu shows the second text as a subtitle, which wraps.
            Button {} label: {
                Label {
                    Text("Curtain Mode")
                    Text(reason.explanation)
                } icon: {
                    Image(systemName: "lock.display")
                }
            }
            .disabled(true)
        }
    }

    @ViewBuilder
    private func viewMenuContent(includesZoom: Bool) -> some View {
        if includesZoom {
            Button("Scale to Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { session.setScaleToFit(true) }
                .disabled(session.uiState.zoomMode == .fit)
            Button("Actual Size", systemImage: "1.magnifyingglass") { session.setZoomMode(.actualSize) }
        }
        if session.layout.displays.count > 1 {
            Picker("Display", selection: Binding(get: { session.selectedDisplay?.id }, set: { if let id = $0 { session.selectDisplay(id) } })) {
                ForEach(session.layout.displays) { display in
                    Label(display.name, systemImage: "display").tag(Optional(display.id))
                }
            }
        }
        if session.layout.displays.count > 1, ExternalDisplayController.shared.offersDisplayWindow {
            Button("Show Other Display in New Window", systemImage: "macwindow.badge.plus") {
                let other = session.layout.displays.first { $0.id != session.selectedDisplay?.id } ?? session.layout.displays[0]
                openWindow(id: "session", value: SessionWindowID(sessionID: session.id, displayID: other.id.rawValue))
            }
            .accessibilityIdentifier("open-display-window")
        }
        if !session.availableExternalDisplayModes.isEmpty {
            Section(ExternalDisplayController.shared.isWindow ? "Other Window" : "External Display") {
                Picker("External Display", selection: Binding(get: { session.externalDisplayMode }, set: { session.setExternalDisplayMode($0) })) {
                    ForEach(session.availableExternalDisplayModes, id: \.self) { mode in
                        Label(mode.title, systemImage: mode.symbolName).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                .accessibilityIdentifier("external-display-mode")
            }
        }
    }
}

/// A plain glyph button that dims while it cannot be used, as the system's bar buttons do.
struct StripButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
    }
}

private struct StripDivider: View {
    let vertical: Bool

    var body: some View {
        Capsule()
            .fill(.white.opacity(0.25))
            .frame(width: vertical ? 22 : 1, height: vertical ? 1 : 22)
            .padding(vertical ? .vertical : .horizontal, 4)
            .accessibilityHidden(true)
    }
}

/// A view of its own so that progress, which changes many times a second, redraws only this and not
/// the strip and its menus.
private struct StripTransferIndicator: View {
    let session: SessionModel
    let vertical: Bool

    var body: some View {
        if let activity = session.transfers.activity {
            TransferIndicator(activity: activity, vertical: vertical) { session.setFilesPresented(true) }
        }
    }
}

/// A glyph on the control strip, sized like a bar button's.
struct ControlStripGlyph: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(.primary)
            // 44 points where there is room; a little less on the narrowest phones, where the strip
            // would otherwise run past the screen's edges.
            .frame(minWidth: 36, idealWidth: 44, maxWidth: 44, minHeight: 36, idealHeight: 44, maxHeight: 44)
            .contentShape(.rect)
    }
}
