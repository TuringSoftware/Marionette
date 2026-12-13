// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import StoreKit
import SwiftUI
import TipKit
import UIKit
import StagehandKit

/// Home: the saved computers, and the Macs found on the network.
struct LibraryView: View {
    let environment: AppEnvironment

    @State private var editor: ComputerEditorModel?
    @State private var helpTopic: HelpTopic?
    @State private var pendingDeletion: LibraryModel.Item?
    @State private var showsSettings = false
    @State private var showsSSHKeys = false
    @State private var showsSupport = false
    private let addComputerTip = AddComputerTip()
    private let supportTip = SupportTip()
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var library: LibraryModel { environment.library }
    private var sessions: SessionStore { environment.sessions }
    private var support: SupportPrompts { environment.support }

    /// The library itself is what the person sees: no session and no sheet is over it.
    private var isInFront: Bool {
        sessions.presented == nil && editor == nil && helpTopic == nil && !showsSettings && !showsSSHKeys && !showsSupport
    }

    var body: some View {
        @Bindable var sessions = sessions
        NavigationStack {
            content
                .navigationTitle("Computers")
                .toolbar { toolbar }
                // SwiftUI's popover tips do not show on bar buttons (iOS 26 and 27); UIKit's do.
                .background {
                    VerticalBarEdgeReader { edge in
                        GeometryReader { proxy in
                            BarButtonTip(
                                tip: addComputerTip,
                                itemTitle: String(localized: "Add Computer"),
                                verticalEdge: edge,
                                isActive: isInFront
                            )
                            // On rotation the button moves along the vertical bar.
                            .id(edge == nil ? nil : proxy.size)
                        }
                        .id(edge)
                    }
                }
        }
        .sheet(item: $editor) { model in
            ComputerEditorView(model: model, sshKeys: environment.sshKeys, hostKeys: environment.hostKeys) { _ in
                editor = nil
            } onDelete: {
                editor = nil
                library.delete(model.configuration.id)
            }
        }
        .sheet(item: $helpTopic) { topic in
            HelpSheet(topic: topic)
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView(environment: environment)
        }
        .sheet(isPresented: $showsSSHKeys) {
            SSHKeysView(store: environment.sshKeys, hostKeys: environment.hostKeys, owner: environment.owner)
        }
        .sheet(isPresented: $showsSupport) {
            SupportSheet(support: support)
        }
        .fullScreenCover(item: $sessions.presented) { session in
            SessionScreen(session: session)
                .environment(\.launchOptions, environment.options)
        }
        .onChange(of: sessions.presented == nil) { _, dismissed in
            guard dismissed else { return }
            library.reload()
            if let id = sessions.editRequest {
                sessions.editRequest = nil
                editor = library.editor(for: id)
            }
        }
        // After the first computer the tip on + has done its job, even if all are deleted later.
        .onChange(of: library.isEmpty, initial: true) { _, isEmpty in
            if !isEmpty { AddComputerTip.hasHadComputer = true }
        }
        .task { library.startDiscovery() }
        // Asked for once only, so not before the scene is active: due from an earlier run, it would
        // otherwise be asked for while the app is still launching.
        .task(id: support.isReviewDue && isInFront && scenePhase == .active) {
            guard support.isReviewDue, isInFront, scenePhase == .active else { return }
            requestReview()
            support.reviewRequested()
        }
        // Restarts a search the system stopped while in the background or behind a session.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { library.resumeDiscovery() }
        }
        .onChange(of: sessions.presented == nil, initial: true) { _, showsLibrary in
            if showsLibrary { library.resumeDiscovery() }
            CommandTargets.shared.library = showsLibrary ? LibraryActions(
                newComputer: {
                    addComputerTip.invalidate(reason: .actionPerformed)
                    BarButtonTipPresenter.dismissShown { editor = library.editorForNewComputer() }
                },
                lookAgain: { Task { await library.refreshDiscovery() } },
                showSettings: { BarButtonTipPresenter.dismissShown { showsSettings = true } },
                showSSHKeys: { BarButtonTipPresenter.dismissShown { showsSSHKeys = true } },
                showHelp: { BarButtonTipPresenter.dismissShown { helpTopic = .enableScreenSharing } },
                showSupport: showSupport
            ) : nil
        }
    }

    // MARK: Pieces

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if support.isDonationDue {
                    TipView(supportTip) { action in
                        switch action.id {
                        case SupportTip.open: showSupport()
                        case SupportTip.notNow: support.donationPostponed()
                        case SupportTip.never: support.donationSettled()
                        default: break
                        }
                    }
                    .tipViewStyle(ProminentActionTipStyle())
                    // A card, not a banner, where the library is wide.
                    .frame(maxWidth: 480)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("support-tip")
                }
                if !library.isEmpty {
                    cardGrid {
                        ForEach(library.items) { item in
                            Button { connect(item.configuration) } label: {
                                ComputerCard(item: item, now: library.now)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { contextMenu(for: item) }
                            // On the card, so that where it shows as a popover (iPad, an open Duo)
                            // it points at the computer being deleted.
                            .confirmationDialog(
                                "Delete “\(item.configuration.displayName)”?",
                                isPresented: Binding(
                                    get: { pendingDeletion?.id == item.id },
                                    set: { if !$0, pendingDeletion?.id == item.id { pendingDeletion = nil } }
                                ),
                                titleVisibility: .visible
                            ) {
                                Button("Delete Computer", role: .destructive) { library.delete(item.id) }
                            }
                            .accessibilityIdentifier("computer-\(item.configuration.displayName)")
                        }
                    }
                }
                switch library.discoveryState {
                case .denied:
                    if library.isEmpty { emptyState }
                    localNetworkDenied
                case .searching where !library.discovered.isEmpty:
                    discoveryHeader
                    cardGrid {
                        ForEach(library.discovered) { computer in
                            Button { connect(library.unsavedConfiguration(for: computer)) } label: {
                                DiscoveredCard(computer: computer)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Connect", systemImage: "play") { connect(library.unsavedConfiguration(for: computer)) }
                                Button("Add…", systemImage: "plus") { BarButtonTipPresenter.dismissShown { editor = library.editor(for: computer) } }
                            }
                            .accessibilityHint("Connects to this computer")
                            .accessibilityIdentifier("discovered-\(computer.name)")
                        }
                    }
                default:
                    if library.isEmpty { emptyState }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .refreshable { await library.refreshDiscovery() }
    }

    /// Two columns on a phone; larger cards where there is room for them. At the largest text sizes
    /// a name needs the width: one column on a phone, wider cards elsewhere.
    private func cardGrid(@ViewBuilder content: () -> some View) -> some View {
        let large = dynamicTypeSize.isAccessibilitySize
        let regular = horizontalSizeClass == .regular
        let columns = large && !regular
            ? [GridItem(.flexible(), spacing: 16, alignment: .top)]
            : [GridItem(.adaptive(minimum: regular ? (large ? 320 : 220) : 158, maximum: large ? 480 : 360), spacing: 16, alignment: .top)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            content()
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Computers", systemImage: "desktopcomputer")
        } description: {
            Text("No Macs discovered on the network. To add one manually, tap +.")
        } actions: {
            Button("How to Turn On Screen Sharing") { BarButtonTipPresenter.dismissShown { helpTopic = .enableScreenSharing } }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    /// Across the whole width, not in a card's cell: it is about the list, not one computer.
    private var localNetworkDenied: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Local Network Access Is Off", systemImage: "network.slash")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("Stagehand needs it to find computers near you.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("local-network-denied")
    }

    private var discoveryHeader: some View {
        Text("On This Network")
            .font(.title3.bold())
            .padding(.top, library.isEmpty ? 0 : 8)
            .accessibilityAddTraits(.isHeader)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add Computer", systemImage: "plus") {
                addComputerTip.invalidate(reason: .actionPerformed)
                // On horizontal bars the popover must be gone before the editor can present.
                BarButtonTipPresenter.dismissShown { editor = library.editorForNewComputer() }
            }
            .accessibilityIdentifier("add-computer")
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("How to Turn On Screen Sharing", systemImage: "questionmark.circle") { BarButtonTipPresenter.dismissShown { helpTopic = .enableScreenSharing } }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("Settings", systemImage: "gear") { BarButtonTipPresenter.dismissShown { showsSettings = true } }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("SSH Keys", systemImage: "key") { BarButtonTipPresenter.dismissShown { showsSSHKeys = true } }
        }
        ToolbarItem(placement: .secondaryAction) {
            Section {
                Button("Support Us", systemImage: "heart", action: showSupport)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for item: LibraryModel.Item) -> some View {
        Button("Connect", systemImage: "play") { connect(item.configuration) }
        Button("Edit", systemImage: "pencil") { BarButtonTipPresenter.dismissShown { editor = library.editor(for: item.id) } }
        Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicate(item.id) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { BarButtonTipPresenter.dismissShown { pendingDeletion = item } }
    }

    /// Having looked at the sheet answers the tip like "Not Now", wherever the sheet was opened from.
    private func showSupport() {
        support.donationPostponed()
        BarButtonTipPresenter.dismissShown { showsSupport = true }
    }

    private func connect(_ configuration: ComputerConfiguration) {
        BarButtonTipPresenter.dismissShown {
            sessions.open(configuration)
            library.activeComputerIDs = sessions.activeComputerIDs
        }
    }
}

extension HelpTopic: @retroactive Identifiable {
    public var id: String { rawValue }
}

/// Points at + while there has never been a computer: the Macs nearby show up by themselves, but one
/// elsewhere has to be added by its address.
struct AddComputerTip: Tip {
    /// Set once any computer has been saved; the tip never comes back after that.
    @Parameter static var hasHadComputer: Bool = false

    var title: Text { Text("Add a Computer") }
    var message: Text? { Text("Tap + to add a new remote connection.") }
    var image: Image? { Image(systemName: "plus.circle") }

    var rules: [Rule] {
        #Rule(Self.$hasHadComputer) { $0 == false }
    }
}

/// Shows a tip pointing at the bar button with the given title, in the navigation bar of the
/// view this sits behind.
private struct BarButtonTip<T: Tip>: UIViewControllerRepresentable {
    let tip: T
    let itemTitle: String
    let verticalEdge: HorizontalEdge?
    /// Whether the screen the bar belongs to is the one in front.
    var isActive = true

    func makeUIViewController(context: Context) -> BarButtonTipPresenter {
        BarButtonTipPresenter(tip: tip, itemTitle: itemTitle, verticalEdge: verticalEdge)
    }

    func updateUIViewController(_ controller: BarButtonTipPresenter, context: Context) {
        controller.isActive = isActive
    }
}

/// Presents a tip from a bar button; see ``BarButtonTip``.
///
/// UIKit ignores a present or dismiss requested mid-transition (a dismissal while the popover is
/// still arriving leaves it on screen for good). So nothing presents or dismisses directly: the
/// presenter tracks what is wanted (`wantsShown`, and what others are waiting to present) and moves
/// one step towards it whenever a transition ends.
final class BarButtonTipPresenter: UIViewController {
    private enum Stage {
        case hidden
        case presenting
        case shown
        case dismissing
    }

    /// The presenter on screen. One at a time.
    private static weak var current: BarButtonTipPresenter?
    /// What is waiting for the tip to be out of the way before it presents something itself.
    private static var waiting: [() -> Void] = []

    /// Runs `action` once no tip is on screen: at once when there is none, after its dismissal
    /// otherwise. Presenting anything while a popover is on screen, or still going away, fails
    /// silently, so everything that presents goes through here.
    static func dismissShown(then action: @escaping () -> Void) {
        guard let presenter = current, presenter.stage != .hidden else {
            action()
            return
        }
        waiting.append(action)
        presenter.reconcile()
    }

    private let tip: any Tip
    private let shouldDisplayUpdates: AsyncStream<Bool>
    private let itemTitle: String
    private var watcher: Task<Void, Never>?
    private var stage = Stage.hidden
    /// The tip's own rules say it should show.
    private var isEligible = false
    /// The screen the bar belongs to is in front. Otherwise the tip, still eligible while a session
    /// covers the library, would present from behind it and swallow every touch.
    var isActive = true {
        didSet { if isActive != oldValue { reconcile() } }
    }
    private var wantsShown: Bool { isEligible && isActive }
    private var popover: UIViewController?
    private let verticalEdge: HorizontalEdge?
    private var sideTip: UIViewController?

    init(tip: some Tip, itemTitle: String, verticalEdge: HorizontalEdge?) {
        self.verticalEdge = verticalEdge
        self.tip = tip
        self.itemTitle = itemTitle
        shouldDisplayUpdates = AsyncStream { continuation in
            let task = Task {
                for await value in tip.shouldDisplayUpdates { continuation.yield(value) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Self.current = self
        watcher?.cancel()
        let updates = shouldDisplayUpdates
        watcher = Task { [weak self] in
            for await shouldDisplay in updates {
                // What the tip depends on is often still settling when the screen appears (a
                // computer just saved, say); show it only if it is still wanted a moment later.
                if shouldDisplay { try? await Task.sleep(for: .milliseconds(400)) }
                guard let self, !Task.isCancelled else { return }
                self.isEligible = shouldDisplay && self.tip.shouldDisplay
                self.reconcile()
            }
        }
        reconcile()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        watcher?.cancel()
        watcher = nil
        isEligible = false
        reconcile()
    }

    /// One step towards what is wanted. Called whenever that changes and whenever a transition ends.
    private func reconcile() {
        switch stage {
        case .hidden:
            if !Self.waiting.isEmpty {
                let actions = Self.waiting
                Self.waiting = []
                for action in actions { action() }
            } else if wantsShown {
                present()
            }
        case .shown:
            if !wantsShown || !Self.waiting.isEmpty { dismissTip() }
        case .presenting, .dismissing:
            break
        }
    }

    private func present() {
        guard let window = view.window, let host = hostController, host.presentedViewController == nil,
              window.rootViewController?.presentedViewController == nil,
              let item = barItem(in: host) else { return }
        if let verticalEdge, let frame = item.frame(in: host.view) {
            showSideTip(in: host, edge: verticalEdge, button: frame)
            stage = .shown
            return
        }
        let popover = TipUIPopoverViewController(tip, sourceItem: item) { _ in }
        // Everything behind the tip stays usable. Whatever is tapped closes the tip before presenting.
        if let behind = host.navigationController?.view ?? host.view {
            popover.popoverPresentationController?.passthroughViews = [behind]
        }
        self.popover = popover
        stage = .presenting
        host.present(popover, animated: true) { [weak self] in
            self?.stage = .shown
            self?.reconcile()
        }
    }

    /// A popover aligns its top with the vertical bar, squeezing the arrow into the corner.
    /// Centre the tip on the button, letting it move down if it would run off the top.
    private func showSideTip(in host: UIViewController, edge: HorizontalEdge, button: CGRect) {
        let container = host.view!
        let leading = edge == .leading
        let topInset: CGFloat = 8
        let shape = SideTipShape(
            pointsLeft: button.midX < container.bounds.midX,
            maximumArrowY: button.midY - topInset
        )
        let area = container.safeAreaLayoutGuide
        let width = min(420, area.layoutFrame.width - 20)
        let content = TipView(tip)
            .tipBackground(.clear)
            .foregroundStyle(.primary, Color.primary.opacity(0.75))
            .glassEffect(.regular, in: shape)
            .padding(leading ? .leading : .trailing, 12)
            .frame(width: width)
            .fixedSize()
        let controller = UIHostingController(rootView: content)
        // The button can be above the safe area in landscape. Its frame already accounts for the bar.
        controller.safeAreaRegions = []
        controller.sizingOptions = .intrinsicContentSize
        // The navigation title can otherwise draw over the tip in landscape.
        let overlayHost = host.navigationController?.parent ?? host
        overlayHost.addChild(controller)
        let tipView = controller.view!
        tipView.backgroundColor = .clear
        tipView.translatesAutoresizingMaskIntoConstraints = false
        overlayHost.view.addSubview(tipView)
        let center = tipView.centerYAnchor.constraint(equalTo: container.topAnchor, constant: button.midY)
        center.priority = .defaultLow
        NSLayoutConstraint.activate([
            center,
            tipView.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: topInset),
            leading ? tipView.leadingAnchor.constraint(equalTo: area.leadingAnchor)
                    : tipView.trailingAnchor.constraint(equalTo: area.trailingAnchor)
        ])
        controller.didMove(toParent: overlayHost)
        sideTip = controller
    }

    private func dismissTip() {
        guard let popover, popover.presentingViewController != nil else {
            sideTip?.willMove(toParent: nil)
            sideTip?.view.removeFromSuperview()
            sideTip?.removeFromParent()
            sideTip = nil
            self.popover = nil
            stage = .hidden
            reconcile()
            return
        }
        stage = .dismissing
        popover.dismiss(animated: true) { [weak self] in
            self?.popover = nil
            self?.stage = .hidden
            self?.reconcile()
        }
    }

    /// The controller whose navigation item SwiftUI filled from the toolbar.
    private var hostController: UIViewController? {
        var candidate: UIViewController? = parent
        while let controller = candidate {
            if controller.navigationController != nil { return controller.navigationController?.topViewController }
            candidate = controller.parent
        }
        return nil
    }

    private func barItem(in host: UIViewController) -> UIBarButtonItem? {
        let navigationItem = host.navigationItem
        let items = (navigationItem.rightBarButtonItems ?? [])
            + navigationItem.trailingItemGroups.flatMap(\.barButtonItems)
        return items.first { $0.title == itemTitle || $0.accessibilityLabel == itemTitle }
    }
}

/// A single glass surface so the arrow and the body share an uninterrupted rim.
private struct SideTipShape: Shape {
    let pointsLeft: Bool
    let maximumArrowY: CGFloat
    var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

    func path(in rect: CGRect) -> Path {
        let body = RoundedRectangle(cornerRadius: 26).path(in: rect)
        let x = pointsLeft ? rect.minX : rect.maxX
        // When the top edge stops the tip moving up, only the arrow moves up.
        let y = min(rect.midY, rect.minY + maximumArrowY)
        let pointer = RoundedRectangle(cornerRadius: 3)
            .rotation(.degrees(45))
            .path(in: CGRect(x: x - 9, y: y - 9, width: 18, height: 18))
        return body.union(pointer)
    }
}
