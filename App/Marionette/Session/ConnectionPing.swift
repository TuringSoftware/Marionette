// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MarionetteKit
import RemoteDesktopCore
import RemoteDesktopTransport
import SwiftUI

/// The circle at the end of the expanded toolbar: the ping to the computer
/// this session connected to, measured once a second while it is on screen.
/// Its colour says how that computer is reached -- over Tailscale, green
/// direct and orange through a DERP relay; any other connection, blue.
struct ConnectionPing: View {
    let session: SessionModel
    @State private var tailscale = EmbeddedTailscale.shared
    @State private var milliseconds: Int?

    /// Nothing to measure for a demo, or through an SSH tunnel: dialling
    /// the computer directly would bypass the tunnel the session took.
    private var endpoint: Endpoint? {
        guard !session.computer.isDemo, !session.computer.tunnel.isEnabled else { return nil }
        return session.connectedEndpoint
    }

    private var colour: Color {
        guard let endpoint, TCPByteStream.isTailnetHost(endpoint.host) else { return .blue }
        // Unknown is grey, never a guessed green: the peer may be reached
        // by a system VPN, or its path may not have settled yet.
        switch tailscale.peerPath(forHost: endpoint.host) {
        case .direct: return .green
        case .relay: return .orange
        case nil: return .gray
        }
    }

    private var pathName: String {
        guard let endpoint, TCPByteStream.isTailnetHost(endpoint.host) else {
            return String(localized: "Other connection")
        }
        switch tailscale.peerPath(forHost: endpoint.host) {
        case .direct: return String(localized: "Direct")
        case .relay: return String(localized: "Relay")
        case nil: return String(localized: "Checking")
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(.white)
            Circle().strokeBorder(colour, lineWidth: 2)
            VStack(spacing: -2) {
                Text(milliseconds.map { "\($0)" } ?? "--")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                Text("ms").font(.system(size: 7, weight: .medium))
                    .foregroundStyle(colour.opacity(0.75))
            }
            .foregroundStyle(colour)
        }
        .frame(width: 40, height: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ping")
        .accessibilityValue("\(pathName), \(milliseconds.map { "\($0) ms" } ?? "--")")
        .accessibilityIdentifier("connection-ping")
        .task(id: endpoint) { await measure() }
    }

    /// One TCP handshake a second, closed at once, through the embedded
    /// node for a tailnet address and directly otherwise -- the same route
    /// the session itself took. The number is the handshake's round trip
    /// alone, never the whole dial: timing that would count resolving a
    /// `.local` name (about 100 ms of mDNS) on a local connection, and the
    /// loopback proxy negotiation, lookup and any retry wait on a tailnet
    /// one, so the two could not be compared and neither was the latency.
    private func measure() async {
        milliseconds = nil
        guard let endpoint else { return }
        while !Task.isCancelled {
            if let stream = try? await TCPByteStream.connect(to: endpoint, timeout: .seconds(2), quiet: true) {
                // Direct, the kernel's handshake RTT; through a proxy that
                // handshake only reached the proxy, so the proxy's own
                // onwards connect -- the path to the peer -- is the round
                // trip. A proxy the system chose reports neither, and the
                // circle shows "--" rather than a wrong number.
                let roundTrip = stream.usesProxy
                    ? stream.proxyConnectRoundTrip
                    : await stream.handshakeRoundTrip()
                await stream.close()
                milliseconds = roundTrip.map { Int($0 / .milliseconds(1)) }
            } else {
                milliseconds = nil
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
