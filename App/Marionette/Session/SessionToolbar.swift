// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MarionetteKit
import SwiftUI
import TipKit

/// The session's toolbar: Disconnect, and as one piece of glass the button that hides the rest, the
/// tools the user chose, and a More menu with everything else.
///
/// The app draws it, on every device and in full screen or not: the system stands a bar up only on an
/// iPhone Duo, keeps the touches beside its buttons, which here are the Mac's, and has no button that
/// fades. The system does say where it belongs (``ToolbarRulerReader``).
///
/// What is on screen follows from the state alone, by way of ``ToolbarLayout``. A change of it is one
/// animation, from however things are to how they are to be, and waits for no other, so that none can
/// come at a bad moment.
struct SessionToolbar: View {
    let session: SessionModel
    let ruler: ToolbarRuler
    let flow: ToolbarLayout.Flow

    private let hiddenControlsTip = HiddenControlsTip()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    private var ui: SessionUIState { session.uiState }

    /// What the bar is animated by.
    private struct Look: Equatable {
        let ruler: ToolbarRuler
        let flow: ToolbarLayout.Flow
        let slots: [ToolbarLayout.Slot]?
        let isOut, isFullScreen, showsFold, showsPing: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            let bar = ToolbarLayout(window: proxy.size, ruler: ruler, flow: flow)
            // Folded like a laptop, only the upper half has the picture.
            let bottom = ui.isDeckDocked ? proxy.size.height / 2 : proxy.size.height - session.toolbarObstruction
            // The button that hides the bar, the tools and the More menu, as far as there is room. The menu has
            // everything, and is the last to go.
            let places = bar.places(above: bottom)
            // The ping circle takes the bar's last place when there is one
            // to spare beyond the fold button and the More menu.
            let showsPing = ui.showsToolbar && places >= 3
            let tools = SessionTool.fitting(ui.toolbarTools.filter(session.offers), room: places - (showsPing ? 3 : 2))
            let slots = ui.showsToolbar && places > 0 ? bar.slots(for: tools, afterFold: places > 1) : nil
            let pingIndex = showsPing ? (slots?.map(\.index).max() ?? 0) + 1 : nil
            let isFullScreen = ui.showsFullScreen
            // Hidden in full screen, the button fades after a few seconds without a touch, so that nothing is
            // left over the picture when a mouse is used. With VoiceOver it stays: the touch that brings it
            // back cannot be found by ear.
            let isFaded = !ui.showsToolbar && isFullScreen && !ui.isControlsHandleVisible && !voiceOverEnabled
            let showsFold = !isFaded && places > (ui.showsToolbar ? 1 : 0)
            let motion: Animation? = reduceMotion ? nil : .smooth(duration: 0.4)
            ZStack {
                ZStack {
                    if !isFullScreen { title(beside: bar, slots: slots, pingIndex: pingIndex) }
                    if showsFold || slots != nil {
                        // It hangs on that button, and goes where it goes as one.
                        rest(of: bar, slots: slots, showsFold: showsFold, pingIndex: pingIndex)
                            .geometryGroup()
                            .offset(x: bar.fold.x, y: bar.fold.y)
                            .transition(.opacity)
                    }
                    if ui.showsToolbar || !isFullScreen { leaveButton(of: bar).position(bar.leave).transition(.opacity) }
                    tips(beside: bar, slots: slots, isFaded: isFaded)
                }
                // On an iPhone Duo that is turned over it does not fly across the window.
                .id(bar.isLeft)
                .transition(.opacity)
            }
            // A window that is turned is animated by the system, and the bar moves in it. In one that is opened
            // or dragged to another size it is in its place at once.
            .animation(UIView.inheritedAnimationDuration > 0 ? motion : nil, value: proxy.size)
            .animation(motion, value: Look(ruler: ruler, flow: flow, slots: slots, isOut: ui.showsToolbar, isFullScreen: isFullScreen, showsFold: showsFold, showsPing: showsPing))
            // The touch that brought the button back is what the tip asks for.
            .onChange(of: isFaded) { if !isFaded { hiddenControlsTip.invalidate(reason: .actionPerformed) } }
        }
        .ignoresSafeArea()
        .labelStyle(BarGlyphLabelStyle())
        .buttonStyle(BarGlyphButtonStyle())
        .toggleStyle(BarGlyphToggleStyle())
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .tint(.primary)
        // Dark glass with light glyphs in either appearance: it floats over a remote screen and its
        // black surround, and has to read on both.
        .environment(\.colorScheme, .dark)
    }

    private func leaveButton(of bar: ToolbarLayout) -> some View {
        Button("Disconnect", systemImage: "xmark") { session.disconnect() }
            .frame(width: bar.thickness, height: bar.thickness)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityIdentifier("close-session")
    }

    /// The button that hides the bar and what is between it and the bar's end, which rolls up into it. All
    /// of it is laid out around that button.
    ///
    /// Hidden and shown, the glass goes over the buttons, which stay where they are. When there is room for
    /// more of them or for fewer, those that stay move together or apart, and the others come after that and
    /// go before it. Along the way that the bar does not go there is no more than that first button: going
    /// the other way is rolling up there and out here.
    private func rest(of bar: ToolbarLayout, slots: [ToolbarLayout.Slot]?, showsFold: Bool, pingIndex: Int?) -> some View {
        let glass = glass(of: bar, slots: slots, pingIndex: pingIndex)
        // Of what comes and goes while others move.
        let givesWay = AnyTransition.asymmetric(
            insertion: .opacity.animation(.smooth(duration: 0.2).delay(0.25)),
            removal: .opacity.animation(.smooth(duration: 0.1))
        )
        // A little smaller than that button's, so as not to show at the bar's end.
        let rolledUp = bar.glass(to: 0).insetBy(dx: 1, dy: 1)
        return ZStack {
            GlassEffectContainer(spacing: 0) {
                ZStack {
                    ForEach(ToolbarLayout.Flow.allCases, id: \.self) { way in
                        Color.clear
                            .glassEffect(.regular, in: .rect(cornerRadius: bar.thickness / 2))
                            .placed(at: way == flow ? glass : rolledUp)
                    }
                }
            }
            ForEach(ToolbarLayout.Flow.allCases, id: \.self) { way in
                ZStack {
                    // Keeps the mask in its place, with buttons or without.
                    Color.clear
                    if way == flow, let slots {
                        ZStack {
                            // The Mac gets no touch that falls between two buttons.
                            Color.clear.contentShape(.rect).onTapGesture {}.accessibilityHidden(true).placed(at: glass)
                            if let pingIndex {
                                ConnectionPing(session: session)
                                    .position(bar.place(pingIndex))
                                    .transition(givesWay)
                            }
                            ForEach(slots) { slot in
                                Group {
                                    if let tool = slot.tool {
                                        SessionToolControl(session: session, tool: tool)
                                    } else {
                                        Menu("More", systemImage: "ellipsis") { SessionMoreMenu(session: session, barTools: slots.compactMap(\.tool)) }
                                            .accessibilityIdentifier("more-menu")
                                    }
                                }
                                .position(bar.place(slot.index))
                                .transition(givesWay)
                            }
                        }
                        // After the glass, and after the clock: when that comes back there can be room for fewer.
                        .transition(.asymmetric(insertion: .opacity.animation(.smooth(duration: 0.3).delay(0.12)), removal: .opacity))
                    }
                }
                .mask {
                    RoundedRectangle(cornerRadius: bar.thickness / 2).placed(at: way == flow ? glass : rolledUp)
                }
            }
            if showsFold { FoldToolbarButton(session: session, bar: bar).position(.zero).transition(givesWay) }
        }
    }

    private func glass(of bar: ToolbarLayout, slots: [ToolbarLayout.Slot]?, pingIndex: Int?) -> CGRect {
        bar.glass(to: pingIndex ?? slots?.map(\.index).max() ?? 0)
    }

    // MARK: Title

    /// Where the system has it: in the middle of the window or, if the bar is in the way there, beside
    /// Disconnect; and at the top over a bar at the side. Without room for it there is none.
    @ViewBuilder
    private func title(beside bar: ToolbarLayout, slots: [ToolbarLayout.Slot]?, pingIndex: Int?) -> some View {
        let glass = glass(of: bar, slots: slots, pingIndex: pingIndex).offsetBy(dx: bar.fold.x, dy: bar.fold.y)
        let free: ClosedRange<Double>? = switch flow {
        case .row where bar.isLeft: Self.range(from: glass.maxX + 12, to: bar.leave.x - bar.thickness / 2 - 12)
        case .row: Self.range(from: bar.leave.x + bar.thickness / 2 + 12, to: glass.minX - 12)
        case .column: Self.range(from: bar.isLeft ? ruler.side : 20, to: bar.window.width - (bar.isLeft ? 20 : ruler.side))
        }
        if let free {
            TitleLayout(free: free, line: ruler.titleLine, isCentred: flow == .row) {
                Text(session.title).font(.headline)
                Text(session.statusLine).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .dynamicTypeSize(BarGlyph.textSizes)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            // Not before what crosses its place has passed.
            .transition(.asymmetric(insertion: .opacity.animation(.smooth(duration: 0.25).delay(0.25)), removal: .opacity))
        }
    }

    private static func range(from start: Double, to end: Double) -> ClosedRange<Double>? {
        end - start < 90 ? nil : start...end
    }

    // MARK: Tips

    @ViewBuilder
    private func tips(beside bar: ToolbarLayout, slots: [ToolbarLayout.Slot]?, isFaded: Bool) -> some View {
        // In place of the button, the first time it has faded.
        if isFaded, session.phase == .connected {
            TipView(hiddenControlsTip)
                .frame(maxWidth: 340)
                .fixedSize(horizontal: false, vertical: true)
                // It is on the screen that it says to tap.
                .simultaneousGesture(TapGesture().onEnded { session.screenTouched() })
                .modifier(PlainControls())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: bar.isLeft ? .topLeading : .topTrailing)
                .padding(.top, bar.fold.y - bar.thickness / 2)
                .padding(bar.isLeft ? .leading : .trailing, (bar.isLeft ? bar.fold.x : bar.window.width - bar.fold.x) - bar.thickness / 2)
                .padding(bar.isLeft ? .trailing : .leading, 16)
                .transition(.opacity)
        }
        if let slot = slots?.first(where: { $0.tool == .paste }) {
            let place = bar.place(slot.index)
            let paste = CGRect(x: bar.fold.x + place.x, y: bar.fold.y + place.y, width: 0, height: 0).insetBy(dx: -19, dy: -19)
            PasteOptionsTipView(button: paste, barEdge: bar.edge)
                .modifier(PlainControls())
        }
    }
}

extension ToolbarLayout {
    /// The side the bar stands along, or nil at the top.
    var edge: HorizontalEdge? { flow == .row ? nil : isLeft ? .leading : .trailing }

    /// What the bar takes from the window's edges, for what is laid out beside it.
    var insets: EdgeInsets {
        switch edge {
        case nil: EdgeInsets(top: fold.y + thickness / 2, leading: 0, bottom: 0, trailing: 0)
        case .leading: EdgeInsets(top: 0, leading: fold.x + thickness / 2, bottom: 0, trailing: 0)
        case .trailing: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: window.width - fold.x + thickness / 2)
        }
    }
}

private extension View {
    func placed(at rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}

/// Two lines around a third: in the middle of the window if they fit there, or else from the start of what is free.
private struct TitleLayout: Layout {
    let free: ClosedRange<Double>
    let line: Double
    let isCentred: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let room = ProposedViewSize(width: free.upperBound - free.lowerBound, height: nil)
        let sizes = subviews.map { $0.sizeThatFits(room) }
        let half = (sizes.map(\.width).max() ?? 0) / 2
        let fits = isCentred && bounds.width / 2 - half >= free.lowerBound && bounds.width / 2 + half <= free.upperBound
        var y = bounds.minY + line - sizes.map(\.height).reduce(0, +) / 2
        for (subview, size) in zip(subviews, sizes) {
            subview.place(at: CGPoint(x: bounds.minX + (fits ? (bounds.width - size.width) / 2 : free.lowerBound), y: y), anchor: .topLeading, proposal: room)
            y += size.height
        }
    }
}

/// Hides the toolbar and shows it again. A screen with its bar where the bar is, and a chevron the way
/// the bar goes: into this button, and out of it.
private struct FoldToolbarButton: View {
    let session: SessionModel
    let bar: ToolbarLayout

    var body: some View {
        let isOut = session.uiState.showsToolbar
        // The screen, the middle of what its bar leaves free, and the way into this button.
        let (screen, middle, inward) = switch bar.edge {
        case nil: ("rectangle.topthird.inset.filled", UnitPoint(x: 0.5, y: 0.65), Angle.degrees(bar.isLeft ? -90 : 90))
        case .leading: ("rectangle.leadingthird.inset.filled", UnitPoint(x: 0.63, y: 0.5), Angle.zero)
        case .trailing: ("rectangle.trailingthird.inset.filled", UnitPoint(x: 0.37, y: 0.5), Angle.zero)
        }
        Button {
            session.setControlsCollapsed(isOut)
        } label: {
            Label {
                Text(isOut ? "Hide Toolbar" : "Show Toolbar")
            } icon: {
                Image(systemName: screen).font(.system(size: 20, weight: .medium)).imageScale(.medium).overlay {
                    GeometryReader { proxy in
                        Image(systemName: "chevron.up")
                            .font(.system(size: 8, weight: .black))
                            .imageScale(.medium)
                            .rotationEffect(isOut ? inward : inward + .degrees(180))
                            .position(x: proxy.size.width * middle.x, y: proxy.size.height * middle.y)
                    }
                }
            }
        }
        .accessibilityIdentifier(isOut ? "collapse-controls" : "expand-controls")
    }
}

/// A bar's glyph, its title for VoiceOver and, held, the Large Content Viewer.
private struct BarGlyphLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon
            .modifier(BarGlyph.Size())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel { _ in configuration.title }
            .accessibilityShowsLargeContentViewer { configuration.title; configuration.icon }
    }
}

/// On, a tool is drawn on a lighter ground.
private struct BarGlyphToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .background(.primary.opacity(configuration.isOn ? 0.22 : 0), in: .circle.inset(by: 4))
            .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// For what is among the bar's buttons but not one of them.
private struct PlainControls: ViewModifier {
    func body(content: Content) -> some View {
        content.labelStyle(.automatic).buttonStyle(.automatic).tint(.accentColor)
    }
}

/// Said once, when the button of the hidden toolbar fades for the first time and nothing on screen
/// shows how to get the controls back.
struct HiddenControlsTip: Tip {
    var title: Text { Text("Toolbar Button Is Hidden") }
    var message: Text? { Text("Tap the screen to show it again.") }
    var image: Image? { Image(systemName: "hand.tap") }
}

/// A plain glyph button that dims while it cannot be used, as the system's bar buttons do.
struct BarGlyphButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
            .contentShape(.hoverEffect, .circle)
            .hoverEffect()
    }
}

/// A glyph on glass of this app's own, sized like a bar button's.
struct BarGlyph: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .foregroundStyle(.primary)
            .modifier(Size())
    }

    /// As far as what is in a bar grows with the text size, in the system's bars too.
    static let textSizes = DynamicTypeSize.large ... .xxLarge

    /// The system's own for the buttons of a bar.
    struct Size: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(.body.weight(.medium))
                .imageScale(.large)
                .dynamicTypeSize(BarGlyph.textSizes)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
    }
}
