// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore
import Synchronization

/// The app's embedded Tailscale node's UDP relay, offered to the
/// transport layer the way ``TCPByteStream/embeddedProxyProvider``
/// offers its SOCKS5 proxy: this package never imports TailscaleKit,
/// the app registers how a relay is started.
///
/// A relay listens on the node's tailnet address at the media port
/// and forwards datagrams to and from a loopback port, so High
/// Performance media addressed to the node reaches a channel bound
/// to loopback even though the session's TCP runs through the proxy.
public enum EmbeddedDatagramRelay {
    /// Starts a relay for `tailnetPort` towards `remoteHost` (the
    /// peer as the user addressed it; the node resolves it), returning
    /// the loopback port to send to and a stop that ends the relay.
    public typealias Starter = @Sendable (
        _ remoteHost: String, _ tailnetPort: UInt16
    ) async throws -> (loopbackPort: UInt16, stop: @Sendable () -> Void)

    /// Set by the app at launch when it embeds a Tailscale node.
    public static let starter = Mutex<Starter?>(nil)

    public static var isAvailable: Bool {
        starter.withLock { $0 != nil }
    }

    public static func start(
        remoteHost: String,
        tailnetPort: UInt16
    ) async throws -> (loopbackPort: UInt16, stop: @Sendable () -> Void) {
        let starter = starter.withLock { $0 }
        guard let starter else {
            throw TransportError.unsupported(detail: "the embedded Tailscale UDP relay is not available")
        }
        return try await starter(remoteHost, tailnetPort)
    }
}

/// A datagram channel whose far end is the embedded node's UDP relay:
/// the inner channel talks to the relay's loopback port, while the
/// port the Mac sends to — and the one reported here — is the media
/// port on the node's tailnet address. Closing the channel, or the
/// inner channel closing, stops the relay exactly once.
final class RelayDatagramChannel: DatagramChannel {
    let localPort: UInt16

    private struct State {
        var isClosed = false
        var didStopRelay = false
    }

    private let inner: any DatagramChannel
    private let stopRelay: @Sendable () -> Void
    private let state = Mutex(State())

    init(localPort: UInt16, inner: any DatagramChannel, stopRelay: @escaping @Sendable () -> Void) {
        self.localPort = localPort
        self.inner = inner
        self.stopRelay = stopRelay
    }

    deinit {
        close()
    }

    func start(
        onReceive: @escaping @Sendable (Datagram) -> Void,
        onClose: @escaping @Sendable (TransportError?) -> Void
    ) {
        inner.start(onReceive: onReceive) { [weak self] error in
            self?.stopRelayOnce(markClosed: true)
            onClose(error)
        }
    }

    func send(_ payload: Data) {
        inner.send(payload)
    }

    func close() {
        let shouldCloseInner = state.withLock { state in
            if state.isClosed { return false }
            state.isClosed = true
            return true
        }
        if shouldCloseInner { inner.close() }
        stopRelayOnce(markClosed: false)
    }

    private func stopRelayOnce(markClosed: Bool) {
        let shouldStop = state.withLock { state in
            if markClosed { state.isClosed = true }
            if state.didStopRelay { return false }
            state.didStopRelay = true
            return true
        }
        if shouldStop { stopRelay() }
    }
}
