// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopCore
import Synchronization

/// Reaches a machine directly over the network: TCP for streams, UDP for datagrams.
public struct DirectTransportProvider: TransportProvider {
    public let peer: Endpoint
    public var connectTimeout: Duration
    private let route = Route()

    /// Shared by every copy of the provider.
    private final class Route: Sendable {
        struct State {
            var connectedPeer: Endpoint?
            var usesProxy = false
            var viaEmbeddedProxy = false
            var opened: TCPByteStream?
        }

        let state = Mutex(State())
    }

    /// `connectTimeout` covers waking a sleeping Mac: 9–11 s measured (see
    /// ``TCPByteStream/connect(to:timeout:)``); rootshell allows 3 × 10 s attempts.
    ///
    /// `opened`: a connection to `peer` that is open already, which the first stream is.
    public init(peer: Endpoint, connectTimeout: Duration = .seconds(30), opened: TCPByteStream? = nil) {
        self.peer = peer
        self.connectTimeout = connectTimeout
        route.state.withLock { $0.opened = opened }
    }

    public var isTunnelled: Bool { false }

    /// False once a stream went through a proxy: the Mac would send its
    /// datagrams to the proxy. The embedded Tailscale node's proxy is
    /// the exception: its UDP relay forwards media addressed to the
    /// node, so datagrams work through it.
    public var supportsDatagrams: Bool {
        route.state.withLock { state in
            !state.usesProxy || (state.viaEmbeddedProxy && EmbeddedDatagramRelay.isAvailable)
        }
    }

    /// Whether the last stream opened went through a proxy from the system settings.
    public var usesProxy: Bool { route.state.withLock { $0.usesProxy } }

    /// The numeric address the last stream reached, which datagrams go to as well.
    public var connectedPeer: Endpoint? { route.state.withLock { $0.connectedPeer } }

    public func openStream(port: UInt16) async throws -> any ByteStream {
        let stream: TCPByteStream
        if port == peer.port, let opened = route.state.withLock({ $0.opened.take() }) {
            stream = opened
        } else {
            stream = try await TCPByteStream.connect(to: Endpoint(host: peer.host, port: port), timeout: connectTimeout)
        }
        route.state.withLock { state in
            state.usesProxy = stream.usesProxy
            state.viaEmbeddedProxy = stream.viaEmbeddedProxy
            if let reached = stream.connectedPeer { state.connectedPeer = reached }
        }
        return stream
    }

    /// Opens UDP to the address and family the streams reached, not to whatever the host name
    /// resolves to first now: for a `.local` name or a dual-stack host the two can differ (TCP over
    /// IPv6 link-local, UDP over IPv4, say), and the Mac sends its media to the address its TCP
    /// peer is at, so nothing would arrive.
    public func openDatagramChannel(_ options: DatagramOptions) async throws -> any DatagramChannel {
        let snapshot = route.state.withLock { state in
            (usesProxy: state.usesProxy, viaEmbeddedProxy: state.viaEmbeddedProxy, connectedPeer: state.connectedPeer)
        }
        if snapshot.viaEmbeddedProxy, EmbeddedDatagramRelay.isAvailable {
            // The Mac sends media to the embedded node's tailnet address
            // at the media port; the node's relay forwards it to a
            // loopback port, which is where this channel actually binds.
            let port = options.localPort ?? options.remotePort
            let relay = try await EmbeddedDatagramRelay.start(remoteHost: peer.host, tailnetPort: port)
            do {
                let inner = try UDPDatagramChannel.open(
                    host: "127.0.0.1",
                    options: DatagramOptions(localPort: nil, remotePort: relay.loopbackPort,
                                             receiveBufferSize: options.receiveBufferSize)
                )
                return RelayDatagramChannel(localPort: port, inner: inner, stopRelay: relay.stop)
            } catch {
                relay.stop()
                throw error
            }
        }
        let host = snapshot.usesProxy ? peer.host : (snapshot.connectedPeer?.host ?? peer.host)
        return try UDPDatagramChannel.open(host: host, options: options)
    }
}
