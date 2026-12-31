// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopTransport
import SwiftUI
import MarionetteKit

/// One saved computer in the library grid: the last frame seen and its name.
struct ComputerCard: View {
    let item: LibraryModel.Item
    let now: Date
    /// False while a session or sheet covers the library: no probing then,
    /// so a card never dials the computer a session is using.
    var isInFront = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var tailscale = EmbeddedTailscale.shared
    @State private var probe: Probe = .checking

    private enum Probe { case checking, reachable, unreachable }

    private var configuration: ComputerConfiguration { item.configuration }

    /// The dot at the card's top right. Upstream it meant one thing only:
    /// Bonjour sees this computer on the local network (`item.isOnline`),
    /// which a card saved by a Tailscale or public address can never match.
    /// Keep that, and add the other routes: a tailnet peer the embedded
    /// node sees online, or a plain address answering a probe every five
    /// seconds. Green reachable, orange still checking (or the tailnet
    /// node still coming up), grey not reachable.
    private var dotColour: Color {
        if configuration.isDemo || item.isOnline
            || tailscale.isPeerOnline(hosts: configuration.endpoints.map(\.host))
            || probe == .reachable {
            // The system's green is too pale against a light surround.
            return colorScheme == .dark ? .green : Color(red: 0.141, green: 0.541, blue: 0.239)
        }
        if probe == .checking || tailscale.globeState == .connecting { return .orange }
        return .gray
    }

    private var dotValue: String {
        if item.isOnline { return String(localized: "On this network") }
        switch dotColour {
        case .orange: return String(localized: "Checking")
        case .gray: return String(localized: "Not reachable")
        default: return String(localized: "Reachable")
        }
    }

    /// Addresses worth a TCP probe: everything except tailnet ones (the
    /// node's peer list already says whether those are online, and dialling
    /// a peer's 5900 every few seconds can throttle its screensharingd).
    /// Behind an SSH tunnel only the tunnel server is dialled directly.
    private var probeEndpoints: [Endpoint] {
        guard !configuration.isDemo else { return [] }
        let endpoints = configuration.tunnel.isEnabled
            ? [configuration.tunnelServer] : configuration.endpoints
        return endpoints.filter { !$0.host.isEmpty && !TCPByteStream.isTailnetHost($0.host) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Thumbnail(data: item.record.thumbnail)
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(dotColour)
                        .stroke(.background, lineWidth: 2)
                        .frame(width: 12, height: 12)
                        .padding(8)
                        .accessibilityHidden(true)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(configuration.displayName)
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(configuration.displayName)
        .accessibilityValue([subtitle, dotValue].joined(separator: ", "))
        .task(id: isInFront && scenePhase == .active ? probeEndpoints : []) { await watchReachability() }
        .accessibilityHint("Connects to this computer")
        .accessibilityAddTraits(.isButton)
    }

    /// Probes the plain addresses at once, then every five seconds while
    /// the card is on screen. Any one answering is enough.
    private func watchReachability() async {
        let endpoints = probeEndpoints
        guard isInFront, scenePhase == .active else { return }
        guard !endpoints.isEmpty else { probe = .unreachable; return }
        while !Task.isCancelled {
            let started = ContinuousClock.now
            let reachable = await withTaskGroup(of: Bool.self) { group in
                for endpoint in endpoints {
                    group.addTask {
                        guard let stream = try? await TCPByteStream.connect(
                            to: endpoint, timeout: .seconds(3), quiet: true) else { return false }
                        await stream.close()
                        return true
                    }
                }
                for await ok in group where ok { group.cancelAll(); return true }
                return false
            }
            guard !Task.isCancelled else { return }
            probe = reachable ? .reachable : .unreachable
            let elapsed = ContinuousClock.now - started
            if elapsed < .seconds(5) { try? await Task.sleep(for: .seconds(5) - elapsed) }
        }
    }

    private var subtitle: String {
        if let date = item.record.lastConnected {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .full
            return String(localized: "Connected \(formatter.localizedString(for: date, relativeTo: now))")
        }
        return configuration.name.isEmpty ? String(localized: "Never connected") : configuration.host
    }
}

/// A machine found on the network that is not saved yet.
struct DiscoveredCard: View {
    let computer: DiscoveredComputer
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Thumbnail(data: nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(computer.name)
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(computer.host)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The last frame of a computer's screen, or a placeholder in the same shape.
private struct Thumbnail: View {
    let data: Data?
    var symbolName = "desktopcomputer"

    var body: some View {
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                if let data, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Rectangle().fill(.fill.tertiary)
                        Image(systemName: symbolName)
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.separator, lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}
