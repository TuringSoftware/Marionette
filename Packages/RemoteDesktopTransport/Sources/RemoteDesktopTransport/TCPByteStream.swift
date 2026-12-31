// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Network
public import RemoteDesktopCore
import Synchronization

/// A TCP connection as a ``ByteStream``.
public final class TCPByteStream: ByteStream {
    private let connection: NWConnection
    private let queue: DispatchQueue

    /// The address the connection reached, as a numeric host (IPv6 with its `%scope`) and port.
    /// Of the addresses a name resolves to, this is the one TCP got through to, so datagrams for
    /// the same machine should go there. `nil` when a proxy carries the connection.
    public let connectedPeer: Endpoint?
    /// Whether a proxy carries the connection. The far end then cannot send datagrams back.
    public let usesProxy: Bool
    /// Whether that proxy is the app's embedded Tailscale node, whose UDP
    /// relay can carry datagrams back after all (see ``EmbeddedDatagramRelay``).
    public let viaEmbeddedProxy: Bool
    /// How long the SOCKS proxy took to connect onwards, from the CONNECT
    /// request to its reply: for the embedded node that is the tailnet path
    /// to the peer and back, without the loopback greeting, authentication
    /// or proxy lookup around it. `nil` on a direct connection, whose
    /// ``handshakeRoundTrip()`` is the round trip instead.
    public let proxyConnectRoundTrip: Duration?

    public var supportsDatagramRelay: Bool {
        viaEmbeddedProxy && EmbeddedDatagramRelay.isAvailable
    }

    /// Waits before each new attempt when the first finds no usable path: the first packet to an
    /// on-demand VPN (Tailscale, say) wakes the tunnel before any route through it exists.
    static let redialDelays: [Duration] = [.seconds(1), .seconds(2)]

    /// Keepalive: first probe after 30 s of silence, then every 10 s, giving up after 6, so a
    /// vanished peer is found within about 90 s rather than the system's ~11 minutes. Not shorter:
    /// rootshell-vnc found 15 s / 5 s / 3 ended healthy idle sessions over power-saving Wi-Fi.
    /// Screen Sharing is never silent that long: the Mac's status heartbeat comes every 2.1 s.
    static let keepalive = (idle: 30, interval: 10, count: 6)

    /// Whether the interface this connection uses is metered. Not the device's default route: a
    /// phone on Wi-Fi to a Mac can have cellular as its default route all the same (a network
    /// without internet access), while this connection runs over Wi-Fi.
    public var isMetered: Bool? {
        connection.currentPath.map { $0.isExpensive || $0.usesInterfaceType(.cellular) }
    }

    /// Bytes that arrived with the SOCKS reply (a server that speaks first, RFB, sends its
    /// banner in the same segment); served to the first reads before the connection is asked.
    private let inbound = Mutex(Data())
    private let loggedFirstRead = Mutex(false)
    private let loggedFirstWrite = Mutex(false)

    private init(connection: NWConnection, queue: DispatchQueue, connectedPeer: Endpoint?, usesProxy: Bool, viaEmbeddedProxy: Bool = false, leftover: Data = Data(), proxyConnectRoundTrip: Duration? = nil) {
        self.connection = connection
        self.queue = queue
        self.connectedPeer = connectedPeer
        self.usesProxy = usesProxy
        self.viaEmbeddedProxy = viaEmbeddedProxy
        self.proxyConnectRoundTrip = proxyConnectRoundTrip
        inbound.withLock { $0 = leftover }
    }

    deinit {
        connection.cancel()
    }

    /// The round-trip time measured by the TCP handshake, without the time the name took to resolve.
    public func handshakeRoundTrip() async -> Duration? {
        await withCheckedContinuation { continuation in
            connection.requestEstablishmentReport(queue: queue) { report in
                continuation.resume(returning: report?.handshakes.first.map { .seconds($0.handshakeRTT) })
            }
        }
    }

    /// Connects to `endpoint`, failing after `timeout`, through the system's SOCKS proxy if any
    /// (see ``SystemSOCKSProxy``). The 30 s default covers waking a sleeping Mac with "Wake for
    /// network access": it accepts only once fully awake, 9–11 s after the first attempt (measured,
    /// macOS 15.6); rootshell allows 3 × 10 s.
    /// An embedded proxy (Tailscale) the app supplies for tailnet destinations.
    public struct EmbeddedProxy: Sendable {
        public let endpoint: Endpoint
        public let username: String
        public let password: String
        public init(endpoint: Endpoint, username: String, password: String) {
            self.endpoint = endpoint; self.username = username; self.password = password
        }
    }

    /// What the app's embedded Tailscale node can offer a tailnet dial right
    /// now: its proxy when the node is running, else why not, for the error
    /// the person sees. The lookup may wait for the node to finish starting.
    public struct EmbeddedProxyLookup: Sendable {
        public let proxy: EmbeddedProxy?
        public let detail: String
        /// The embedded node is off by choice: dial directly, so a system
        /// Tailscale VPN (or any other route) keeps working as it did
        /// before the embedded node existed.
        public let dialDirectly: Bool
        public init(proxy: EmbeddedProxy?, detail: String, dialDirectly: Bool = false) {
            self.proxy = proxy; self.detail = detail; self.dialDirectly = dialDirectly
        }
    }

    /// Set by the app at launch. Asked only for tailnet addresses
    /// (100.64.0.0/10, fd7a:115c:a1e0::/48, *.ts.net).
    public static let embeddedProxyProvider = Mutex<(@Sendable () async -> EmbeddedProxyLookup)?>(nil)

    /// Receives one line per dial step (target, proxy, SOCKS negotiation, outcome) for the app's
    /// copyable diagnostic log. Set by the app at launch; credentials are never included.
    public static let diagnosticSink = Mutex<(@Sendable (String) -> Void)?>(nil)

    public static func diagnose(_ line: String) {
        diagnosticSink.withLock { $0 }?(line)
    }

    /// A host name as peers are matched by: case does not matter, and a
    /// trailing dot (a fully-qualified `mac.example.ts.net.`) names the
    /// same peer as without it.
    public static func normalisedHost(_ host: String) -> String {
        var host = host.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        return host
    }

    public static func isTailnetHost(_ host: String) -> Bool {
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        if h.hasSuffix(".ts.net") { return true }
        if h.hasPrefix("fd7a:115c:a1e0:") {
            return h.dropFirst("fd7a:115c:a1e0:".count).allSatisfy { $0.isHexDigit || $0 == ":" }
        }
        let parts = h.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let octets = parts.map { part -> Int? in
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber),
                  !(part.count > 1 && part.first == "0") else { return nil }
            return Int(part)
        }
        guard let first = octets[0], let second = octets[1],
              let third = octets[2], let fourth = octets[3],
              (0...255).contains(third), (0...255).contains(fourth) else { return false }
        return first == 100 && (64...127).contains(second)
    }

    /// `quiet` is for the toolbar's once-a-second ping: its dials would
    /// otherwise flush every real diagnostic line out of the log.
    public static func connect(to endpoint: Endpoint, timeout: Duration = .seconds(30), quiet: Bool = false) async throws -> TCPByteStream {
        if !quiet { diagnose("dial \(endpoint) tailnet=\(isTailnetHost(endpoint.host)) timeout=\(timeout)") }
        if isTailnetHost(endpoint.host), let provider = embeddedProxyProvider.withLock({ $0 }) {
            // With the embedded node on, a tailnet address answers through
            // it; dialling directly while it is not ready fails as if the
            // computer were asleep, so say what is wrong. With it off, the
            // lookup says to dial directly and a system VPN keeps working.
            // A node that has just (re)started reports Running before any
            // peer path exists, and the first dial through it fails; retry
            // with a fresh lookup until the path settles, instead of making
            // the person pull to refresh and tap again.
            let deadline = ContinuousClock.now + min(timeout, .seconds(20))
            while true {
                let lookup = await provider()
                if !quiet { diagnose("embedded proxy lookup: \(lookup.detail)\(lookup.proxy.map { " proxy=\($0.endpoint)" } ?? "")") }
                if lookup.dialDirectly { break }
                guard let proxy = lookup.proxy else {
                    throw TransportError.unreachable(detail: "embedded Tailscale is not ready: \(lookup.detail)")
                }
                do {
                    let remaining = deadline - ContinuousClock.now
                    let stream = try await connect(to: endpoint, timeout: max(remaining, .seconds(1)), socksProxy: proxy.endpoint, credential: (proxy.username, proxy.password))
                    if !quiet { diagnose("dial \(endpoint) via embedded proxy OK") }
                    return stream
                } catch let error as TransportError {
                    if !quiet { diagnose("dial \(endpoint) via embedded proxy FAILED: \(error.explanation)") }
                    // Only a path that may still be settling is retried; a
                    // refusal or a bad address will not change by waiting,
                    // and repeated dials can throttle screensharingd.
                    let retryable = switch error { case .unreachable, .timedOut: true; default: false }
                    guard retryable, ContinuousClock.now + .seconds(2) < deadline, !Task.isCancelled else {
                        throw TransportError.unreachable(detail: "via embedded Tailscale proxy \(proxy.endpoint) to \(endpoint): \(error.explanation)")
                    }
                    try await Task.sleep(for: .seconds(1))
                }
            }
        }
        return try await connect(to: endpoint, timeout: timeout, socksProxy: SystemSOCKSProxy.endpoint(forHost: endpoint.host, port: endpoint.port))
    }

    static func connect(to endpoint: Endpoint, timeout: Duration, socksProxy: Endpoint?, credential: (String, String)? = nil) async throws -> TCPByteStream {
        guard NWEndpoint.Port(rawValue: endpoint.port) != nil else {
            throw TransportError.unreachable(detail: String(localized: "invalid port \(endpoint.port)", bundle: #bundle))
        }
        let deadline = ContinuousClock.now + timeout
        if let socksProxy {
            let (connection, queue) = try await dial(socksProxy, bypassingProxies: true, deadline: deadline)
            do {
                let (leftover, connectRoundTrip) = try await negotiateSOCKS5(on: connection, queue: queue, to: endpoint, deadline: deadline, credential: credential)
                transportLog.info("TCP to \(endpoint, privacy: .private) through the SOCKS proxy \(socksProxy, privacy: .private)")
                return TCPByteStream(connection: connection, queue: queue, connectedPeer: nil, usesProxy: true, viaEmbeddedProxy: credential != nil, leftover: leftover, proxyConnectRoundTrip: connectRoundTrip)
            } catch SOCKS5.Failure.authenticationRequired {
                connection.cancel()
                // The embedded proxy's credential is ours: if it is refused,
                // dialling the tailnet address directly can only fail (or
                // worse, reach something else), so report it instead. The
                // system-proxy fallback below is for a proxy whose login
                // only the system holds.
                if credential != nil { throw SOCKS5.Failure.authenticationRequired.transportError }
                transportLog.info("the SOCKS proxy \(socksProxy, privacy: .private) wants a login; the system connects instead")
            } catch {
                connection.cancel()
                throw error
            }
        }
        let (connection, queue) = try await dial(endpoint, bypassingProxies: false, deadline: deadline)
        let peer = numericPeer(of: connection)
        // A direct connection reaches the port it asked for. Any other port is a proxy the system
        // chose: one from a PAC file, or the SOCKS proxy that needed the system's saved login.
        let proxied = socksProxy != nil || peer.map { $0.port != endpoint.port } ?? false
        transportLog.info("TCP to \(endpoint, privacy: .private) reached \(peer?.description ?? "an unknown address", privacy: .private)\(proxied ? ", a proxy" : "")")
        return TCPByteStream(connection: connection, queue: queue, connectedPeer: proxied ? nil : peer, usesProxy: proxied)
    }

    /// Opens a connection and waits for it to be ready, trying again while the path is unusable.
    private static func dial(_ endpoint: Endpoint, bypassingProxies: Bool, deadline: ContinuousClock.Instant) async throws -> (NWConnection, DispatchQueue) {
        guard let port = NWEndpoint.Port(rawValue: endpoint.port) else {
            throw TransportError.unreachable(detail: String(localized: "invalid port \(endpoint.port)", bundle: #bundle))
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = keepalive.idle
        tcp.keepaliveInterval = keepalive.interval
        tcp.keepaliveCount = keepalive.count
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.serviceClass = .responsiveData
        parameters.preferNoProxies = bypassingProxies
        let queue = DispatchQueue(label: "llc.turing.Marionette.tcp")
        let connection = NWConnection(host: NWEndpoint.Host(endpoint.host), port: port, using: parameters)
        let attempt = ConnectAttempt()

        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    attempt.arm(continuation)
                    connection.stateUpdateHandler = { state in
                        attempt.noteState(isWaiting: { if case .waiting = state { true } else { false } }())
                        switch state {
                        case .ready:
                            attempt.finish(.success(()))
                        case .failed(let error):
                            attempt.finish(.failure(map(error)))
                        case .waiting(let error):
                            if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                                // iOS shows its Local Network alert meanwhile, and the connection
                                // proceeds once the user allows it; if not, the timeout reports it.
                                attempt.noteWaiting(.localNetworkDenied)
                                return
                            }
                            let reason = map(error)
                            guard let delay = attempt.nextRedial(reason, delays: redialDelays) else {
                                attempt.finish(.failure(reason))
                                return
                            }
                            queue.asyncAfter(deadline: .now() + dispatchInterval(delay)) {
                                if attempt.isStillWaiting { connection.restart() }
                            }
                        case .cancelled:
                            attempt.finish(.failure(TransportError.closed))
                        default:
                            break
                        }
                    }
                    connection.start(queue: queue)
                    queue.asyncAfter(deadline: .now() + dispatchInterval(deadline - .now)) {
                        attempt.finish(.failure(attempt.waitingReason ?? TransportError.timedOut))
                    }
                }
            } onCancel: {
                attempt.finish(.failure(CancellationError()))
            }
        } catch {
            connection.stateUpdateHandler = nil
            connection.cancel()
            throw error
        }
        connection.stateUpdateHandler = nil
        return (connection, queue)
    }

    /// Asks the proxy to connect to `endpoint`, reading exactly its reply so that whatever the
    /// server sent behind it stays in the connection for the caller.
    /// Returns whatever arrived behind the CONNECT reply: reading the reply in small exact
    /// pieces can lose a server-speaks-first banner (RFB) that shared its segment, so the
    /// negotiation reads in large chunks and hands the remainder to the stream.
    private static func negotiateSOCKS5(on connection: NWConnection, queue: DispatchQueue, to endpoint: Endpoint, deadline: ContinuousClock.Instant, credential: (String, String)? = nil) async throws -> (leftover: Data, connectRoundTrip: Duration) {
        let expired = Mutex(false)
        let finished = Mutex(false)
        queue.asyncAfter(deadline: .now() + dispatchInterval(deadline - .now)) {
            guard !finished.withLock({ $0 }) else { return }
            expired.withLock { $0 = true }
            connection.cancel()
        }
        defer { finished.withLock { $0 = true } }
        do {
            return try await withTaskCancellationHandler {
                let reader = NegotiationReader(connection: connection)
                diagnose("SOCKS5 to proxy for \(endpoint): greeting auth=\(credential != nil)")
                try await send(credential == nil ? SOCKS5.methodRequest : SOCKS5.authenticatedMethodRequest, on: connection)
                let method = try SOCKS5.selectedMethod(try await reader.take(2))
                diagnose("SOCKS5 method selected: \(method)")
                if method == 0x02 {
                    guard let credential else { throw SOCKS5.Failure.authenticationRequired }
                    try await send(SOCKS5.credentialRequest(username: credential.0, password: credential.1), on: connection)
                    let reply = try await reader.take(2)
                    diagnose("SOCKS5 auth reply status: \([UInt8](reply)[1])")
                    guard [UInt8](reply)[1] == 0x00 else { throw SOCKS5.Failure.authenticationRequired }
                }
                diagnose("SOCKS5 CONNECT \(endpoint.host):\(endpoint.port) (name sent to proxy for resolution)")
                let connectStart = ContinuousClock.now
                try await send(try SOCKS5.connectRequest(host: endpoint.host, port: endpoint.port), on: connection)
                let replyHeader = try await reader.take(4)
                diagnose("SOCKS5 CONNECT reply: \([UInt8](replyHeader).map { String(format: "%02x", $0) }.joined(separator: " "))")
                switch try SOCKS5.boundAddress(afterReplyHeader: replyHeader) {
                case .fixed(let count):
                    _ = try await reader.take(count)
                case .domain:
                    let length = try await reader.take(1)
                    _ = try await reader.take(Int(length[length.startIndex]) + 2)
                }
                let connectRoundTrip = ContinuousClock.now - connectStart
                let leftover = reader.leftover
                diagnose("SOCKS5 negotiation done, \(leftover.count) byte(s) already in hand")
                return (leftover, connectRoundTrip)
            } onCancel: {
                connection.cancel()
            }
        } catch let failure as SOCKS5.Failure {
            if failure == .authenticationRequired { throw failure }
            throw failure.transportError
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if expired.withLock({ $0 }) { throw TransportError.timedOut }
            throw error
        }
    }

    private static func send(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: map(error)) } else { continuation.resume() }
            })
        }
    }


    /// The connection's remote address in numbers, with the interface of a scoped IPv6 address.
    private static func numericPeer(of connection: NWConnection) -> Endpoint? {
        guard let path = connection.currentPath, case .hostPort(let host, let port) = path.remoteEndpoint else { return nil }
        switch host {
        case .ipv4(let address):
            return Endpoint(host: numeric(address.rawValue, family: AF_INET), port: port.rawValue)
        case .ipv6(let address):
            var text = numeric(address.rawValue, family: AF_INET6)
            // A link-local address means nothing without the interface it was reached on.
            let localInterface: NWInterface? = if case .hostPort(.ipv6(let local), _) = path.localEndpoint { local.interface } else { nil }
            if let interface = address.interface ?? (address.isLinkLocal ? localInterface ?? path.availableInterfaces.first : nil) {
                text += "%" + interface.name
            }
            return Endpoint(host: text, port: port.rawValue)
        default:
            return nil
        }
    }

    private static func numeric(_ bytes: Data, family: Int32) -> String {
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        _ = bytes.withUnsafeBytes { inet_ntop(family, $0.baseAddress, &text, socklen_t(text.count)) }
        return text.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    public func read(upTo maxLength: Int) async throws -> Data? {
        let buffered: Data? = inbound.withLock { buffer in
            guard !buffer.isEmpty else { return nil }
            let chunk = buffer.prefix(max(1, maxLength))
            buffer.removeFirst(chunk.count)
            return Data(chunk)
        }
        if let buffered {
            logFirstRead(buffered)
            return buffered
        }
        let data: Data? = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: max(1, maxLength)) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if let error {
                    continuation.resume(throwing: Self.map(error))
                } else if isComplete {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(throwing: TransportError.closed)
                }
            }
        }
        if let data { logFirstRead(data) }
        return data
    }

    private func logFirstRead(_ data: Data) {
        let first = loggedFirstRead.withLock { was in defer { was = true }; return !was }
        if first {
            Self.diagnose("stream first read: \(data.count) byte(s): \(String(decoding: data.prefix(32), as: UTF8.self).debugDescription)")
        }
    }

    public func write(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        let first = loggedFirstWrite.withLock { was in defer { was = true }; return !was }
        if first { Self.diagnose("stream first write: \(data.count) byte(s)") }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: Self.map(error))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    public func close() async {
        connection.cancel()
    }

    fileprivate static func mapForNegotiation(_ error: NWError) -> TransportError { map(error) }

    private static func map(_ error: NWError) -> TransportError {
        switch error {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED, .EHOSTUNREACH, .ENETUNREACH, .EHOSTDOWN, .ENETDOWN:
                .unreachable(detail: String(describing: code))
            case .ETIMEDOUT:
                .timedOut
            case .ECONNRESET, .EPIPE, .ENOTCONN, .ECANCELED:
                .closed
            default:
                .other(detail: String(describing: code))
            }
        case .dns(let code):
            .unreachable(detail: String(localized: "name lookup failed (\(code))", bundle: #bundle))
        default:
            .other(detail: error.localizedDescription)
        }
    }
}

/// A duration as dispatch understands it; negative ones are now.
func dispatchInterval(_ duration: Duration) -> DispatchTimeInterval {
    let (seconds, attoseconds) = duration.components
    guard seconds >= 0, duration > .zero else { return .nanoseconds(0) }
    return .nanoseconds(Int(clamping: seconds.multipliedReportingOverflow(by: 1_000_000_000).partialValue + attoseconds / 1_000_000_000))
}

/// Reads a SOCKS negotiation in large chunks, keeping whatever arrived behind the reply
/// (the server's first bytes) instead of asking the connection for exact small pieces.
private final class NegotiationReader: Sendable {
    private let connection: NWConnection
    private let buffer = Mutex(Data())

    init(connection: NWConnection) { self.connection = connection }

    var leftover: Data { buffer.withLock { $0 } }

    func take(_ count: Int) async throws -> Data {
        while buffer.withLock({ $0.count }) < count {
            let chunk = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, error in
                    if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: error.map(TCPByteStream.mapForNegotiation) ?? TransportError.closed)
                    }
                }
            }
            buffer.withLock { $0.append(chunk) }
        }
        return buffer.withLock { buffer in
            let taken = Data(buffer.prefix(count))
            buffer.removeFirst(count)
            return taken
        }
    }
}

/// Resumes a connect continuation exactly once, whichever of ready, failure, timeout or cancellation
/// comes first, and keeps what the connection last waited for.
private final class ConnectAttempt: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, any Error>?
        var early: Result<Void, any Error>?
        var isWaiting = false
        var waitingReason: TransportError?
        var redials = 0
    }

    private let state = Mutex(State())

    /// Why the connection is waiting, if it is: what to report if time runs out.
    var waitingReason: TransportError? { state.withLock { $0.isWaiting ? $0.waitingReason : nil } }
    var isStillWaiting: Bool { state.withLock { $0.early == nil && $0.isWaiting } }

    func arm(_ continuation: CheckedContinuation<Void, any Error>) {
        let early: Result<Void, any Error>? = state.withLock { state in
            if let early = state.early { return early }
            state.continuation = continuation
            return nil
        }
        if let early { continuation.resume(with: early) }
    }

    func noteState(isWaiting: Bool) {
        state.withLock { $0.isWaiting = isWaiting }
    }

    func noteWaiting(_ reason: TransportError) {
        state.withLock { $0.waitingReason = reason }
    }

    /// Notes `reason`, and says how long to wait before the next attempt, or `nil` once there have
    /// been as many as `delays` allows.
    func nextRedial(_ reason: TransportError, delays: [Duration]) -> Duration? {
        state.withLock { state in
            state.waitingReason = reason
            guard state.redials < delays.count else { return nil }
            defer { state.redials += 1 }
            return delays[state.redials]
        }
    }

    func finish(_ result: Result<Void, any Error>) {
        let continuation: CheckedContinuation<Void, any Error>? = state.withLock { state in
            guard state.early == nil else { return nil }
            state.early = result
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume(with: result)
    }
}
