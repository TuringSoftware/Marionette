// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Group the movable session controls and adapt them to the available space.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import StagehandKit

/// A movable toolbar on the remote display, or a fixed row above the laptop keyboard.
struct ControlStrip: View {
    let session: SessionModel
    /// No floating layout when the deck has a pane of its own.
    var placement: ControlStripLayout?

    @State private var gripFrame = CGRect.zero
    @State private var inputPanelFrame = CGRect.zero
    @State private var fullScreenFrame = CGRect.zero
    @State private var previousTarget: CGRect?
    @GestureState private var translation: CGSize = .zero
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        let vertical = placement.vertical
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            grip(collapsed: collapsed, vertical: vertical)
                .id(collapsed)
                .trackTarget($gripFrame)
            if !collapsed {
                inputModeButton
                inputPanelButton
                    .trackTarget($inputPanelFrame)
                if session.acceptsInput {
                    SessionPasteControl(session: session, tipArrowEdge: tipEdge(placement.edge))
                }
                groupDivider(spacing: placement.actions.groupSpacing, vertical: vertical)
                if placement.actions.inline.contains(.zoom) {
                    actualSizeButton
                    fitButton
                }
                if !ui.isWindowed {
                    Group {
                        if ui.isFullScreen {
                            item("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left") { setFullScreen(false) }
                                .accessibilityIdentifier("exit-full-screen")
                        } else {
                            item("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") { setFullScreen(true) }
                                .accessibilityIdentifier("enter-full-screen")
                        }
                    }
                    .trackTarget($fullScreenFrame)
                }
                if placement.actions.hasViewControls {
                    groupDivider(spacing: placement.actions.groupSpacing, vertical: vertical)
                }
            }
            if session.transfers.hasActivity {
                StripTransferIndicator(session: session, compact: true)
            }
            if !collapsed {
                additionalControls(placement.actions)
            }
        }
        .padding(vertical ? .vertical : .horizontal, collapsed ? 0 : 4)
        .frame(width: placement.frame.width, height: placement.frame.height)
        .glassEffect(.regular, in: .capsule)
        .contentShape(.rect)
        .environment(\.layoutDirection, layoutDirection)
        .highPriorityGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("session-stage"))
                .updating($translation) { drag, translation, _ in translation = drag.translation }
                .onEnded { drag in
                    session.moveControls(to: placement.drop(at: drag.location, translation: drag.translation))
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-strip")
        .position(placement.centre(translation: translation))
        .animation(reduceMotion ? nil : .snappy, value: ui.controlStripPosition)
        .animation(reduceMotion ? nil : .snappy, value: ui.bottomObstruction)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A second tap where a button was can land on Paste or the desktop as the strip moves.
        .overlay {
            if let previousTarget {
                Color.clear.contentShape(.rect)
                    .onTapGesture {}
                    .frame(width: previousTarget.width, height: previousTarget.height)
                    .position(x: previousTarget.midX, y: previousTarget.midY)
                    .accessibilityHidden(true)
            }
        }
        .task(id: previousTarget) {
            guard previousTarget != nil else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { previousTarget = nil }
        }
        .coordinateSpace(name: "session-stage")
        // The position and drag use physical screen edges. The buttons keep the reading order.
        .environment(\.layoutDirection, .leftToRight)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Laptop

    /// Keep both switches in place when the trackpad expands, clear of every key and gesture.
    private var laptopControls: some View {
        GeometryReader { proxy in
            let actions = ControlStripActions.laptop(
                width: proxy.size.width, available: session.controlStripActions,
                acceptsInput: session.acceptsInput, transferring: session.transfers.hasActivity
            )
            // The row already adds two points on each side of a divider.
            let gap = max(0, actions.groupSpacing - 4)
            HStack(spacing: 2) {
                connectionMenu
                Spacer(minLength: 0)
                inputModeButton
                if session.acceptsInput {
                    SessionPasteControl(session: session)
                }
                groupDivider(spacing: gap)
                if actions.inline.contains(.zoom) {
                    actualSizeButton
                    fitButton
                    groupDivider(spacing: gap)
                }
                if session.transfers.hasActivity {
                    StripTransferIndicator(session: session)
                }
                additionalControls(actions)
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

    private func groupDivider(spacing: CGFloat, vertical: Bool = false) -> some View {
        Rectangle()
            .fill(Color.primary.opacity(0.32))
            .frame(width: vertical ? 18 : 1, height: vertical ? 1 : 18)
            .frame(width: vertical ? 44 : spacing, height: vertical ? spacing : 44)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func grip(collapsed: Bool, vertical: Bool) -> some View {
        Button {
            previousTarget = gripFrame
            session.setControlsCollapsed(!collapsed)
        } label: {
            gripDots(vertical: vertical, diameter: 3.5)
                .foregroundStyle(.white.opacity(collapsed ? 1 : 0.7))
                .controlStripTarget()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Drag to move the controls to another edge.")
        .accessibilityAction(named: "Move Left") { session.moveControls(to: ControlStripPosition(edge: .left)) }
        .accessibilityAction(named: "Move Right") { session.moveControls(to: ControlStripPosition(edge: .right)) }
        .accessibilityAction(named: "Move Up") { session.moveControls(to: ControlStripPosition(edge: .top)) }
        .accessibilityAction(named: "Move Down") { session.moveControls(to: ControlStripPosition(edge: .bottom)) }
        .accessibilityLabel(collapsed ? "Show Controls" : "Hide Controls")
        .accessibilityShowsLargeContentViewer {
            Label {
                Text(collapsed ? "Show Controls" : "Hide Controls")
            } icon: {
                gripDots(vertical: vertical, diameter: 8)
            }
        }
        .accessibilityIdentifier(collapsed ? "expand-controls" : "collapse-controls")
    }

    private func gripDots(vertical: Bool, diameter: CGFloat) -> some View {
        VStack(spacing: diameter) {
            ForEach(0..<2, id: \.self) { _ in
                HStack(spacing: diameter) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().frame(width: diameter, height: diameter)
                    }
                }
            }
        }
        .rotationEffect(.degrees(vertical ? 0 : 90))
    }

    private func tipEdge(_ edge: DisplayEdge) -> Edge {
        switch edge {
        case .left: layoutDirection == .leftToRight ? .leading : .trailing
        case .right: layoutDirection == .leftToRight ? .trailing : .leading
        case .top: .top
        case .bottom: .bottom
        }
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
        return Button {
            previousTarget = inputPanelFrame
            session.toggleInputPanel()
        } label: {
            glyph(Self.symbol(for: session.panelForKeyboardControl))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("On-Screen Input")
        .accessibilityValue(panel.title)
        .accessibilityHint("Shows or hides the on-screen input. Press and hold to choose input type")
        .accessibilityIdentifier("input-panel")
        .contextMenu {
            ForEach(InputPanel.choices(docked: false), id: \.self) { option in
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
        previousTarget = fullScreenFrame
        withAnimation(reduceMotion ? nil : .smooth) { session.setFullScreen(fullScreen) }
    }

    // MARK: Adaptive controls

    @ViewBuilder
    private func additionalControls(_ actions: ControlStripActions) -> some View {
        if actions.inline.contains(.files) {
            item("Files…", systemImage: "folder") { session.setFilesPresented(true) }
                .accessibilityIdentifier("open-files")
        }
        if actions.inline.contains(.mute) {
            let muted = session.isAudioMuted
            item("Mute Sound", systemImage: muted ? "speaker.slash" : "speaker.wave.2") {
                session.setAudioMuted(!muted)
            }
            .accessibilityAddTraits(muted ? .isSelected : [])
            .accessibilityIdentifier("mute-sound")
        }
        if actions.inline.contains(.displays) {
            stripMenu("View", symbol: "display.2") { viewMenuContent(includesZoom: false) }
                .accessibilityIdentifier("view-menu")
        }
        if actions.inline.contains(.quality) {
            stripMenu("Quality", symbol: "dial.medium") { qualityPicker.pickerStyle(.inline) }
                .accessibilityIdentifier("quality-menu")
        }
        // Keyboard Shortcuts and Disconnect always stay in More.
        moreMenu(actions.overflow)
    }

    private func stripMenu(_ title: LocalizedStringKey, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) { glyph(symbol) }
            .tint(.primary)
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private var qualityPicker: some View {
        Picker("Quality", systemImage: "dial.medium", selection: Binding(get: { session.quality }, set: { session.setQuality($0) })) {
            ForEach(session.features.qualityPresets, id: \.self) { preset in
                Text(preset == .adaptive ? "Adaptive Quality" : "Full Quality").tag(preset)
            }
        }
    }

    private func moreMenu(_ overflow: Set<ControlStripAction>) -> some View {
        stripMenu("More", symbol: "ellipsis") {
            if !session.uiState.isDeckDocked {
                Button("Desktop Only", systemImage: "display") { session.showDesktopOnly() }
                    .accessibilityIdentifier("desktop-only")
            }
            if overflow.contains(.zoom) || overflow.contains(.displays) {
                Menu("View", systemImage: "display.2") { viewMenuContent(includesZoom: overflow.contains(.zoom)) }
                    .accessibilityIdentifier("view-menu")
            }
            if overflow.contains(.quality) {
                qualityPicker.pickerStyle(.menu)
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
            if overflow.contains(.files) {
                Button("Files…", systemImage: "folder") { session.setFilesPresented(true) }
                    .accessibilityIdentifier("open-files")
            }
            if overflow.contains(.mute) {
                Toggle("Mute Sound", systemImage: "speaker.slash", isOn: Binding(get: { session.isAudioMuted }, set: { session.setAudioMuted($0) }))
                    .accessibilityIdentifier("mute-sound")
            }
            Section {
                Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { session.disconnect() }
            }
        }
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
                .accessibilityIdentifier("scale-to-fit")
            Button("Actual Size", systemImage: "1.magnifyingglass") { session.setZoomMode(.actualSize) }
                .accessibilityIdentifier("actual-size")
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

/// A view of its own so that progress, which changes many times a second, redraws only this and not
/// the strip and its menus.
private struct StripTransferIndicator: View {
    let session: SessionModel
    var compact = false

    var body: some View {
        if let activity = session.transfers.activity {
            TransferIndicator(activity: activity, compact: compact) { session.setFilesPresented(true) }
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
            .controlStripTarget()
    }
}

private extension View {
    /// Preserve the hit area of controls that move the strip when tapped.
    func trackTarget(_ target: Binding<CGRect>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("session-stage")) } action: { target.wrappedValue = $0 }
    }

    /// Shrink only on the narrowest phones, where the strip would run past the screen's edges.
    func controlStripTarget() -> some View {
        frame(minWidth: 36, idealWidth: 44, maxWidth: 44, minHeight: 36, idealHeight: 44, maxHeight: 44)
            .contentShape(.rect)
    }
}
