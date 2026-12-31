// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Embedded Tailscale: sign in once, then tailnet addresses connect through
/// the in-app node with no system VPN.
struct TailscaleSettingsView: View {
    @State private var tailscale = EmbeddedTailscale.shared
    @State private var authKey = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                Toggle("Embedded Tailscale", isOn: Binding(
                    get: { tailscale.isEnabled },
                    set: { $0 ? tailscale.start() : tailscale.stop() }))
                // Turned off (the home globe, or the toggle above) is a
                // choice, not an error and not a sign-in problem: say so,
                // and offer the way back on.
                if !tailscale.isEnabled {
                    Label("Not enabled", systemImage: "globe")
                        .foregroundStyle(.secondary)
                    Button("Enable") { tailscale.start() }
                }
                if tailscale.isEnabled { switch tailscale.phase {
                case .off:
                    Button("Sign In to Tailscale") { tailscale.signIn() }
                case .starting:
                    HStack { ProgressView(); Text("Starting…") }
                    Button("Sign In to Tailscale") { tailscale.signIn() }
                case .needsLogin(let url):
                    Button("Continue Sign-In in Browser") { openURL(url) }
                case .running:
                    Label("Connected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    if let address = tailscale.selfAddress {
                        LabeledContent("This device", value: address)
                    }
                case .failed(let message):
                    Label(localizedNodeMessage(message), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    Button("Sign In to Tailscale") { tailscale.signIn() }
                } }
            } header: {
                Text("Embedded Tailscale")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect to your tailnet from inside Marionette, without the Tailscale app. Add a computer with both its local and Tailscale addresses and Marionette picks whichever answers.")
                        .fixedSize(horizontal: false, vertical: true)
                    // What the colours mean, in two lines: the home
                    // globe outside, the ping circle inside a session.
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "globe").foregroundStyle(.secondary)
                            Image(systemName: "globe").foregroundStyle(.orange)
                            Image(systemName: "globe").foregroundStyle(.green)
                            Text("Home globe: grey off, orange connecting, green connected.")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 6) {
                            PingLegendCircle(milliseconds: 5, colour: .green)
                            PingLegendCircle(milliseconds: 120, colour: .orange)
                            PingLegendCircle(milliseconds: 30, colour: .blue)
                            Text("Session circle: green direct, orange relay, blue other.")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.caption)
                }
            }
            if tailscale.isEnabled && tailscale.phase != .running {
                Section("Auth Key") {
                    SecureField("tskey-auth-…", text: $authKey)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Sign In with Auth Key") {
                        tailscale.start(authKey: authKey)
                        authKey = ""
                    }
                    .disabled(authKey.isEmpty)
                }
            }
            if tailscale.isEnabled && (tailscale.backendState != nil || !tailscale.health.isEmpty) {
                Section("Status") {
                    if let state = tailscale.backendState {
                        LabeledContent("Node state", value: localizedBackendState(state))
                    }
                    ForEach(tailscale.health, id: \.self) { message in
                        Label(localizedHealthMessage(message), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
            if tailscale.hasStoredSignIn {
                Section {
                    Button("Sign Out and Delete Node State", role: .destructive) { tailscale.signOut() }
                } footer: {
                    Text("Turning the node off keeps its sign-in. Signing out deletes the node's keys and login state from this device.")
                }
            }
            if tailscale.isEnabled && !tailscale.devices.isEmpty {
                Section("Devices") {
                    ForEach(tailscale.devices) { device in
                        HStack {
                            Circle().fill(device.online ? .green : .gray).frame(width: 8, height: 8)
                            Text(device.name)
                            Spacer()
                            Text(device.address).foregroundStyle(.secondary)
                            Text(device.online ? LocalizedStringKey("Online") : LocalizedStringKey("Offline"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Tailscale")
        .navigationBarTitleDisplayMode(.inline)
        .task { await tailscale.refreshDevices() }
    }
}

/// The backend state names the node reports (``ipn.State``), in the user's
/// language. A state this build does not know is shown as reported.
private func localizedBackendState(_ state: String) -> String {
    switch state {
    case "NoState": String(localized: "Not started")
    case "NeedsLogin": String(localized: "Sign-in needed")
    case "NeedsMachineAuth": String(localized: "Waiting for device approval")
    case "Stopped": String(localized: "Stopped")
    case "Starting": String(localized: "Starting")
    case "Running": String(localized: "Running")
    default: state
    }
}

/// Failure messages this app itself raises, in the user's language. Anything
/// the node or the system reports verbatim is shown as reported.
private func localizedNodeMessage(_ message: String) -> String {
    switch message {
    case "Tailscale did not start within 30 seconds. Tap Sign In to try again.":
        String(localized: "Tailscale did not start within 30 seconds. Tap Sign In to try again.")
    case "This device is waiting for approval in the Tailscale admin console.":
        String(localized: "This device is waiting for approval in the Tailscale admin console.")
    default: message
    }
}

/// The connection-broken warnings that survive filtering in
/// ``EmbeddedTailscale``, shown in the user's language.
private func localizedHealthMessage(_ message: String) -> String {
    let known: [(prefix: String, localized: String)] = [
        ("state=NeedsLogin", String(localized: "Sign-in is needed.")),
        ("state=NeedsMachineAuth", String(localized: "This device is waiting for approval in the Tailscale admin console.")),
        ("not in map poll", String(localized: "Not connected to the Tailscale coordination server.")),
        ("Tailscale hasn't received a network map", String(localized: "No network map received from the Tailscale coordination server yet.")),
        ("Tailscale is offline", String(localized: "Tailscale is offline. Check the internet connection.")),
        ("You are offline", String(localized: "You are offline. No internet connection.")),
        ("no DERP connection", String(localized: "No DERP relay connection.")),
        ("Tailscale could not connect to any relay", String(localized: "Tailscale could not connect to any relay server.")),
        ("Tailscale is not running", String(localized: "Tailscale is not running.")),
    ]
    for entry in known where message.hasPrefix(entry.prefix) { return entry.localized }
    return message
}

/// Picks a tailnet device to fill an address field.
struct TailscaleDevicePicker: View {
    @State private var tailscale = EmbeddedTailscale.shared
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if tailscale.devices.isEmpty {
                    if tailscale.phase == .running {
                        Text("No devices found.").foregroundStyle(.secondary)
                    } else {
                        Text("Sign in to Tailscale in Settings first.").foregroundStyle(.secondary)
                    }
                }
                ForEach(tailscale.devices) { device in
                    Button {
                        onPick(device.address)
                        dismiss()
                    } label: {
                        HStack {
                            Circle().fill(device.online ? .green : .gray).frame(width: 8, height: 8)
                            Text(device.name).foregroundStyle(.primary)
                            Spacer()
                            Text(device.address).foregroundStyle(.secondary)
                            Text(device.online ? LocalizedStringKey("Online") : LocalizedStringKey("Offline"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Tailscale Devices")
            .navigationBarTitleDisplayMode(.inline)
            .task { await tailscale.refreshDevices() }
        }
    }
}

/// A miniature of the session ping circle for the Settings legend, with a
/// sample value: direct reads low, relay high.
private struct PingLegendCircle: View {
    let milliseconds: Int
    let colour: Color

    var body: some View {
        ZStack {
            Circle().fill(.white)
            Circle().strokeBorder(colour, lineWidth: 1.5)
            VStack(spacing: -2) {
                Text("\(milliseconds)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                Text("ms").font(.system(size: 5, weight: .medium))
            }
            .foregroundStyle(colour)
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}
