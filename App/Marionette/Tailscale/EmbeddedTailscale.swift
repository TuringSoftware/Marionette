// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Network
import Observation
import RemoteDesktopCore
import RemoteDesktopTransport
import Synchronization
import TailscaleKit
import UIKit

/// The embedded Tailscale node (tsnet via TailscaleKit): no system VPN needed.
/// State lives in the app sandbox, so login survives relaunch. Tailnet
/// destinations are routed through its loopback SOCKS5 proxy by
/// ``TCPByteStream/embeddedProxyProvider``.
@MainActor
@Observable
final class EmbeddedTailscale {
    static let shared = EmbeddedTailscale()

    enum Phase: Equatable {
        case off, starting, needsLogin(URL), running, failed(String)
    }

    struct Device: Identifiable, Equatable {
        var id: String { address }
        let name: String
        /// The MagicDNS name (``*.ts.net``) when the peer has one, else its
        /// Tailscale IP. The name is what people connect by, and the SOCKS5
        /// proxy resolves it inside the tailnet.
        let address: String
        /// Every name/address this peer answers to (MagicDNS and tailnet
        /// IPs), so a saved computer matches whichever form it was saved in.
        let addresses: [String]
        let online: Bool
        /// How this peer is reached, for the session ping circle's colour.
        let path: PeerPath?
    }

    /// The path to the peer answering to `host`, judged from that peer
    /// alone: with several machines active, another peer's direct path
    /// says nothing about this one's.
    func peerPath(forHost host: String) -> PeerPath? {
        let wanted = TCPByteStream.normalisedHost(host)
        return devices.first { $0.addresses.contains { TCPByteStream.normalisedHost($0) == wanted } }?.path
    }


    /// Whether any of `hosts` is a tailnet peer the node currently sees
    /// online. The home card's dot uses this for Tailscale addresses:
    /// Bonjour only ever finds the local `.local` name, so a card saved
    /// by its tailnet name/IP would never light up from discovery alone.
    func isPeerOnline(hosts: [String]) -> Bool {
        let wanted = Set(hosts.map(TCPByteStream.normalisedHost))
        return devices.contains { device in
            device.online && !wanted.isDisjoint(with: device.addresses.map(TCPByteStream.normalisedHost))
        }
    }

    private(set) var phase: Phase = .off

    /// What the home-screen globe shows: grey not connected, orange
    /// connecting, green connected. Direct versus relay is a per-computer
    /// question -- with several machines it has no single answer -- so the
    /// globe does not try: that is shown inside a session instead.
    enum GlobeState: Equatable { case off, connecting, connected }
    var globeState: GlobeState {
        switch phase {
        case .off, .needsLogin, .failed: .off
        case .starting: .connecting
        case .running: .connected
        }
    }

    /// How the active peer is reached: green direct, orange DERP relay, in
    /// the session toolbar's ping circle. Nil until a path settles.
    enum PeerPath: Equatable { case direct, relay }
    private(set) var devices: [Device] = []
    /// The node's own tailnet address and backend state, for Settings.
    private(set) var selfAddress: String?
    private(set) var backendState: String?
    private(set) var health: [String] = []

    /// Timestamped diagnostic lines (node lifecycle, proxy, every dial and its outcome), newest
    /// last, capped so a long session cannot grow it without bound; credentials are never
    /// recorded. Kept in memory only, for debugging in a debugger.
    private(set) var logLines: [String] = []
    private var lastStatusSummary: String?

    func log(_ message: String) {
        let stamp = Date.now.formatted(date: .omitted, time: .standard)
        logLines.append("[\(stamp)] \(message)")
        if logLines.count > 600 { logLines.removeFirst(logLines.count - 600) }
    }

    /// Off until the person turns it on (the globe or Settings): someone
    /// who never uses Tailscale gets no node, no Go runtime and no request
    /// to the coordination server. Once turned on, the choice persists.
    /// Stored, not read from UserDefaults on each access, so @Observable
    /// notices the change and Settings refreshes the moment Enable or
    /// the toggle is tapped.
    private(set) var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    private static func loadEnabled() -> Bool {
        if let enabled = UserDefaults.standard.object(forKey: enabledKey) as? Bool { return enabled }
        // Builds before the switch recorded only the sign-in flag; someone
        // who signed in there had turned it on, and stays on. Everyone
        // else starts off.
        return UserDefaults.standard.object(forKey: hasSignedInKey) as? Bool == true
    }
    private static let enabledKey = "embeddedTailscale.enabled"

    private init() {
        isEnabled = Self.loadEnabled()
        // Asked for every tailnet dial, including before the node is up:
        // wait for it rather than dial the address directly.
        TCPByteStream.embeddedProxyProvider.withLock { provider in
            provider = { await EmbeddedTailscale.shared.awaitProxy() }
        }
        TCPByteStream.diagnosticSink.withLock { sink in
            sink = { line in Task { @MainActor in EmbeddedTailscale.shared.log(line) } }
        }
        // High Performance media is UDP to this device; through the
        // embedded node it arrives at the node's tailnet address, and
        // the node's UDP relay forwards it to a loopback port.
        EmbeddedDatagramRelay.starter.withLock { starter in
            starter = { remoteHost, tailnetPort in
                let node = try await MainActor.run { () throws -> TailscaleNode in
                    let shared = EmbeddedTailscale.shared
                    guard case .running = shared.phase, let node = shared.node else {
                        throw TransportError.unreachable(
                            detail: "embedded Tailscale is not running, so UDP media cannot be relayed")
                    }
                    return node
                }
                let relay = try await node.startUDPRelay(remoteHost: remoteHost, tailnetPort: tailnetPort)
                await MainActor.run {
                    EmbeddedTailscale.shared.log(
                        "UDP relay started: \(remoteHost):\(tailnetPort) via 127.0.0.1:\(relay.loopbackPort)")
                }
                // Stop acts on the node instance that started the relay,
                // even if the node has since been restarted.
                let stop: @Sendable () -> Void = {
                    Task {
                        await node.stopUDPRelay(relay)
                        await MainActor.run {
                            EmbeddedTailscale.shared.log("UDP relay stopped: loopback \(relay.loopbackPort)")
                        }
                    }
                }
                return (loopbackPort: relay.loopbackPort, stop: stop)
            }
        }
        log("app launch: enabled=\(isEnabled)")
    }

    /// The home-screen globe: one tap routes tailnet addresses through the embedded node, the
    /// next tap stops it. The choice persists, so the next launch keeps it.
    func toggle() {
        log("globe tapped: phase=\(phase) enabled=\(isEnabled)")
        switch phase {
        case .starting, .needsLogin:
            // Still coming up (or waiting to sign in): a tap means "finish
            // signing in", not stop/start churn against a half-started node.
            signIn()
        case .running, .failed:
            if isEnabled { stop() } else { start() }
        case .off:
            start()
        }
    }

    /// The Sign In button, from any state: make sure the node is started,
    /// ask control for an interactive login (the official LocalAPI call;
    /// the auth URL arrives as BrowseToURL on the IPN bus), and open it in
    /// the browser as soon as it lands.
    func signIn() {
        log("sign-in requested: phase=\(phase)")
        if case .needsLogin(let url) = phase { UIApplication.shared.open(url); return }
        pendingLoginOpen = true
        if node == nil { start() } else { requestLogin() }
    }

    private var pendingLoginOpen = false
    private var loginRequested = false

    private func requestLogin() {
        guard let client, !loginRequested else { return }
        loginRequested = true
        log("calling startLoginInteractive()")
        Task {
            do { try await client.startLoginInteractive(); log("startLoginInteractive() returned") }
            catch { log("startLoginInteractive() FAILED: \(String(describing: error))"); loginRequested = false }
        }
    }

    /// The proxy once the node is running, waiting up to 20 s for it to
    /// start; otherwise why it cannot carry a connection right now.
    func awaitProxy() async -> TCPByteStream.EmbeddedProxyLookup {
        let deadline = ContinuousClock.now + .seconds(20)
        while true {
            switch phase {
            case .running:
                if let proxy { return .init(proxy: proxy, detail: "node running") }
                return .init(proxy: nil, detail: "node running but no loopback proxy published")
            case .off:
                // Off by choice is not an error: dial directly, so a
                // system Tailscale VPN keeps carrying tailnet addresses.
                if !isEnabled { return .init(proxy: nil, detail: "turned off", dialDirectly: true) }
                return .init(proxy: nil, detail: "node is off")
            case .needsLogin:
                return .init(proxy: nil, detail: "sign-in not finished (Settings › Tailscale)")
            case .failed(let message):
                return .init(proxy: nil, detail: "node failed: \(message)")
            case .starting:
                guard ContinuousClock.now < deadline else {
                    return .init(proxy: nil, detail: "node still starting after 20 s (state \(backendState ?? "unknown"))")
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private var node: TailscaleNode?
    private var client: LocalAPIClient?
    private var bus: MessageProcessor?
    private var proxy: TCPByteStream.EmbeddedProxy?

    private var stateDirectory: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("tailscale", isDirectory: true).path
    }

    /// Starts the node and publishes its loopback SOCKS5 proxy. The flow is
    /// the official TailscaleKit example's: create the node (which starts
    /// it), watch the IPN bus, then ``up()`` blocks until the node is
    /// authorized; interactive sign-in surfaces as ``BrowseToURL`` on the
    /// bus. No ``startLoginInteractive``: on an already signed-in node that
    /// asks control for a fresh login.
    /// The last thing asked for. A start asked while the old node is still
    /// closing is remembered and honoured when teardown finishes, instead
    /// of being dropped and leaving the globe green over a dead node.
    private var wantsRunning = false

    func start(authKey: String? = nil) {
        isEnabled = true
        wantsRunning = true
        log("start requested authKey=\(authKey != nil) node=\(node != nil) starting=\(isStarting) phase=\(phase)")
        guard node == nil, !isStarting else {
            // An auth key for a node that already exists but is not
            // running: recreate the node with the key, rather than
            // silently dropping it.
            if let authKey, phase != .running {
                isStarting = true
                phase = .starting
                Task {
                    await teardown()
                    guard wantsRunning, isEnabled else { isStarting = false; return }
                    await run(authKey: authKey, isRestart: true)
                }
            } else if phase == .off { phase = .starting }
            return
        }
        isStarting = true
        phase = .starting
        Task { await run(authKey: authKey, isRestart: false) }
    }

    private var isStarting = false

    private func run(authKey: String?, isRestart: Bool) async {
        defer { isStarting = false }
        let generation = self.generation
        do {
            try FileManager.default.createDirectory(atPath: stateDirectory, withIntermediateDirectories: true)
            let config = Configuration(hostName: "Marionette", path: stateDirectory,
                                       authKey: authKey, controlURL: kDefaultControlURL, ephemeral: false)
            let node = try TailscaleNode(config: config, logger: nil)
            self.node = node
            let client = LocalAPIClient(localNode: node, logger: nil)
            self.client = client
            bus = try await client.watchIPNBus(
                mask: [.initialState, .initialStatus, .peerChanges],
                consumer: BusConsumer { [weak self] notify in
                    Task { @MainActor in self?.handle(notify, generation: generation) }
                })
            // Creating the node starts it (WantRunning). Deliberately no
            // up() here: up() blocks the TailscaleNode actor until Running,
            // so at NeedsLogin it hangs forever and close()/loopback()
            // queue behind it -- the node can then neither sign in nor
            // stop. The IPN bus reports every state instead; Running
            // publishes the proxy in handle(), NeedsLogin asks control for
            // an interactive login whose BrowseToURL opens the browser.
            log("node created, watching IPN bus (no blocking up())")
            startWatchdog(generation: generation)
        } catch {
            log("node start FAILED: \(String(describing: error))")
            phase = .failed(String(describing: error))
            await teardown()
        }
    }

    /// If the node neither runs nor asks to sign in within 30 s, fail
    /// loudly and tear down so the switch and Sign In work again, instead
    /// of sitting in "starting" forever.
    private func startWatchdog(generation: Int) {
        Task {
            try? await Task.sleep(for: .seconds(30))
            guard generation == self.generation, phase == .starting else { return }
            log("watchdog: still starting after 30 s (backend \(backendState ?? "unknown")); failing for retry")
            phase = .failed("Tailscale did not start within 30 seconds. Tap Sign In to try again.")
            await teardown()
        }
    }

    private var generation = 0

    /// Node reached Running: publish the loopback proxy, then verify the
    /// listener (iOS can reclaim it while suspended, e.g. the sign-in
    /// browser trip; a fresh node gets a fresh listener and the sandbox
    /// state means no new sign-in).
    private var isPublishingProxy = false

    private func becameRunning(generation: Int) async {
        guard generation == self.generation, let node, phase != .running, !isPublishingProxy else { return }
        isPublishingProxy = true
        defer { isPublishingProxy = false }
        do {
            try await publishProxy(from: node)
            log("loopback proxy published: \(proxy.map { "\($0.endpoint)" } ?? "none")")
            if let proxy, !(await Self.loopbackAccepts(proxy.endpoint)) {
                log("loopback listener dead; restarting node for a fresh listener")
                isStarting = true
                phase = .starting
                await teardown()
                // Turned off while the old node was closing: stay off.
                guard wantsRunning, isEnabled else { isStarting = false; return }
                await run(authKey: nil, isRestart: true)
                return
            }
            phase = .running
            startPathPolling(generation: generation)
            loginRequested = false
            pendingLoginOpen = false
            UserDefaults.standard.set(true, forKey: Self.hasSignedInKey)
            log("node running")
            await refreshDevices()
            // No automatic probe: dialling every peer's 5900 unauthenticated
            // races the real connection to the same screensharingd and can
            // throttle it.
        } catch {
            log("publish proxy FAILED: \(String(describing: error))")
            phase = .failed(String(describing: error))
            await teardown()
        }
    }

    private func publishProxy(from node: TailscaleNode) async throws {
        let loopback = try await node.loopback()
        guard let ip = loopback.ip, let port = loopback.port, let port16 = UInt16(exactly: port) else {
            throw CocoaError(.fileReadUnknown)
        }
        // tsnet's loopback proxy credential is the SOCKS5 password; user is fixed.
        proxy = TCPByteStream.EmbeddedProxy(endpoint: Endpoint(host: ip, port: port16),
                                            username: "tsnet", password: loopback.proxyCredential)
    }

    /// Whether the loopback listener still accepts a TCP connection.
    private static func loopbackAccepts(_ endpoint: Endpoint) async -> Bool {
        guard let port = NWEndpoint.Port(rawValue: endpoint.port) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(endpoint.host), port: port, using: .tcp)
        defer { connection.cancel() }
        return await withCheckedContinuation { continuation in
            let resumed = Mutex(false)
            @Sendable func finish(_ ok: Bool) {
                guard !resumed.withLock({ let was = $0; $0 = true; return was }) else { return }
                continuation.resume(returning: ok)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { finish(false) }
        }
    }

    /// On returning to the foreground the loopback listener may have been
    /// reclaimed while suspended; restart the node if it no longer accepts.
    func checkLoopbackHealth() {
        guard phase == .running, let proxy, !isStarting else { return }
        Task {
            guard !(await Self.loopbackAccepts(proxy.endpoint)) else { return }
            // Turned off while the listener was being checked: stay off.
            guard phase == .running, wantsRunning, isEnabled, !isStarting else { return }
            isStarting = true
            phase = .starting
            await teardown()
            guard wantsRunning, isEnabled else { isStarting = false; return }
            await run(authKey: nil, isRestart: true)
        }
    }

    /// Closes the node and unpublishes the proxy, keeping sign-in state.
    private var pathPoll: Task<Void, Never>?

    /// Peer paths settle after Running (direct punching can take seconds,
    /// and can fall back to DERP), so the session's direct/relay colour
    /// follows the status while the node runs instead of freezing.
    private func startPathPolling(generation: Int) {
        pathPoll?.cancel()
        pathPoll = Task {
            while !Task.isCancelled, generation == self.generation, phase == .running {
                await refreshDevices()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func teardown() async {
        generation += 1
        loginRequested = false
        proxy = nil
        pathPoll?.cancel()
        pathPoll = nil
        await bus?.cancel()
        bus = nil
        client = nil
        let node = node
        self.node = nil
        try? await node?.close()
        // A start asked for while this node was closing (globe off, then
        // straight back on) runs now, with no refresh needed.
        if wantsRunning, phase == .starting, !isStarting { start() }
    }

    private static let hasSignedInKey = "embeddedTailscale.hasSignedIn"

    /// Starts the node at launch only if it was turned on, so a tailnet
    /// address connects without a trip to Settings. Off by default: a
    /// first launch starts nothing and asks for nothing.
    func startAtLaunch() {
        guard isEnabled else { return }
        start()
    }

    func stop() {
        log("stop requested")
        wantsRunning = false
        isEnabled = false
        UserDefaults.standard.set(false, forKey: Self.hasSignedInKey)
        phase = .off
        pendingLoginOpen = false
        devices = []
        backendState = nil
        health = []
        selfAddress = nil
        Task { await teardown() }
    }

    /// Whether a previous sign-in left node state on disk.
    var hasStoredSignIn: Bool {
        FileManager.default.fileExists(atPath: stateDirectory)
    }

    /// Signs out and deletes the node's stored keys and login state.
    /// Turning the node off keeps them, so turning it back on needs no
    /// new sign-in; this is the way to remove them.
    func signOut() {
        stop()
        Task {
            await teardown()
            try? FileManager.default.removeItem(atPath: stateDirectory)
            log("signed out; node state deleted")
        }
    }

    func refreshDevices() async {
        let generation = self.generation
        guard let node, let data = try? await node.statusJSON(),
              generation == self.generation,
              let status = try? JSONDecoder().decode(IpnState.Status.self, from: data) else { return }
        backendState = status.BackendState
        // Only warnings that mean the connection itself is broken are
        // shown. Everything else the node reports -- subnet routes this
        // app does not use, a node update it cannot install, the OS DNS
        // config an embedded node cannot read, MagicDNS, relay use -- is
        // always there, cannot be acted on
        // from inside the app, and is dropped.
        let connectionBroken = ["state=NeedsLogin", "state=NeedsMachineAuth",
                                "not in map poll",
                                "Tailscale hasn't received a network map",
                                "Tailscale is offline", "You are offline",
                                "no DERP connection",
                                "Tailscale could not connect to any relay",
                                "Tailscale is not running"]
        health = (status.Health ?? []).filter { message in
            connectionBroken.contains { message.hasPrefix($0) }
        }
        let paths = (try? JSONDecoder().decode(PeerPaths.self, from: data))?.Peer ?? [:]
        // Each peer's path is its own: a direct path to one machine must
        // not paint a relayed session to another green.
        func path(dnsName: String, ips: [String]) -> PeerPath? {
            guard let judged = paths.values.first(where: {
                ($0.DNSName ?? "") == dnsName && ($0.TailscaleIPs ?? []) == ips
            }) else { return nil }
            if !(judged.CurAddr ?? "").isEmpty { return .direct }
            if !(judged.Relay ?? "").isEmpty { return .relay }
            return nil
        }
        selfAddress = status.TailscaleIPs?.first.map { "\($0)" }
        let summary = "status: backend=\(backendState ?? "unknown") self=\(selfAddress ?? "none") peers=\((status.Peer ?? [:]).count) health=\(health.count)"
        if summary != lastStatusSummary { lastStatusSummary = summary; log(summary) }
        devices = (status.Peer ?? [:]).values.compactMap { peer in
            let dnsName = peer.DNSName.hasSuffix(".") ? String(peer.DNSName.dropLast()) : peer.DNSName
            let ips = (peer.TailscaleIPs ?? []).map { "\($0)" }
            guard let address = dnsName.isEmpty ? ips.first : dnsName else { return nil }
            return Device(name: peer.ComputedName(status), address: address,
                          addresses: (dnsName.isEmpty ? [] : [dnsName]) + ips, online: peer.Online,
                          path: path(dnsName: peer.DNSName, ips: ips))
        }.sorted { $0.name < $1.name }
    }

    private func handle(_ notify: Ipn.Notify, generation: Int) {
        guard generation == self.generation else { return }
        // Turned off by choice: a late notification from the closing node
        // must not turn that into an error or a sign-in prompt.
        guard isEnabled else { return }
        if let state = notify.State { log("IPN state: \(state)") }
        if notify.BrowseToURL != nil { log("IPN browseToURL (sign-in)") }
        if let error = notify.ErrMessage, !error.isEmpty { log("IPN error: \(error)") }
        if notify.LoginFinished != nil { log("IPN login finished") }
        if let state = notify.State {
            backendState = "\(state)"
            switch state {
            case .NeedsLogin:
                // No stored credentials (first run, or the container was
                // replaced by a re-signed overwrite): ask control for the
                // interactive login URL instead of waiting in "starting".
                if phase != .running { phase = .starting }
                requestLogin()
            case .NeedsMachineAuth:
                phase = .failed("This device is waiting for approval in the Tailscale admin console.")
            case .Running:
                Task { await becameRunning(generation: generation) }
            default:
                break
            }
        }
        if let url = notify.BrowseToURL, let parsed = URL(string: url), parsed.scheme == "https" {
            loginRequested = false
            phase = .needsLogin(parsed)
            if pendingLoginOpen {
                pendingLoginOpen = false
                log("opening sign-in URL in browser")
                UIApplication.shared.open(parsed)
            }
        }
        if let error = notify.ErrMessage, !error.isEmpty {
            phase = .failed(error)
        }
        if notify.LoginFinished != nil {
            loginRequested = false
            if phase != .running { phase = .starting }
            Task { await refreshDevices() }
        }
    }
}

/// The slice of `tailscale status` JSON that says how peers are reached:
/// a non-empty CurAddr is a direct path, a non-empty Relay is DERP.
private struct PeerPaths: Decodable {
    struct Peer: Decodable {
        let DNSName: String?
        let TailscaleIPs: [String]?
        let CurAddr: String?
        let Relay: String?
    }
    let Peer: [String: Peer]?
}

/// Bridges the IPN bus (actor-isolated in TailscaleKit) to the main actor.
private actor BusConsumer: MessageConsumer {
    let onNotify: @Sendable (Ipn.Notify) -> Void
    init(onNotify: @escaping @Sendable (Ipn.Notify) -> Void) { self.onNotify = onNotify }
    func notify(_ notify: Ipn.Notify) async { onNotify(notify) }
    func error(_ error: any Error) {}
}
