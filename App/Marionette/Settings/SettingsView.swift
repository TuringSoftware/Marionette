// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MarionetteKit

/// App-wide settings, the SSH keys, and what the app is built from and lives on.
struct SettingsView: View {
    let environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    @State private var preferences = SessionPreferences()

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Default Input", selection: $preferences.defaultInputPanel) {
                        ForEach(InputPanel.shown, id: \.self) { panel in
                            Text(panel.title).tag(panel)
                        }
                    }
                    .accessibilityIdentifier("default-input-panel")
                    Toggle("Natural Scrolling", isOn: $preferences.naturalScrolling)
                        .accessibilityIdentifier("natural-scrolling")
                    VStack(alignment: .leading) {
                        // The slider says its own name; this one is for the eye.
                        Text("Trackpad Speed").accessibilityHidden(true)
                        Slider(value: $preferences.pointerSpeed, in: SessionPreferences.pointerSpeedRange, step: 0.25) {
                            Text("Trackpad Speed")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise").accessibilityLabel("Slow")
                        } maximumValueLabel: {
                            Image(systemName: "hare").accessibilityLabel("Fast")
                        }
                        .accessibilityValue(preferences.pointerSpeed.formatted(.percent))
                    }
                    Picker("Secondary Display Position", selection: $preferences.secondaryDisplayEdge) {
                        ForEach(DisplayEdge.allCases, id: \.self) { edge in
                            Text(edge.title).tag(edge)
                        }
                    }
                    .accessibilityIdentifier("secondary-display-edge")
                    Toggle("Press Return After Login Password", isOn: $preferences.pressesReturnAfterLoginPassword)
                        .accessibilityIdentifier("return-after-login-password")
                    Toggle("Use Option-Tab as Command-Tab", isOn: $preferences.optionTabIsCommandTab)
                        .accessibilityIdentifier("option-tab-is-command-tab")
                } header: {
                    Text("Input")
                }
                Section {
                    if CameraReader.isSupported {
                        Toggle("Avoid Camera", isOn: $preferences.avoidsCamera)
                            .accessibilityIdentifier("avoid-camera")
                    }
                    Picker("Display Zoom", selection: $preferences.displayZoom) {
                        ForEach(DisplayZoom.allCases, id: \.self) { zoom in
                            Text(zoom.title).tag(zoom)
                        }
                    }
                    .accessibilityIdentifier("display-zoom")
                } header: {
                    Text("Display")
                } footer: {
                    Text("Display Zoom applies to computers set to Fit This Device.")
                }
                Section {
                    NavigationLink("Toolbar") { ToolbarSettingsView(tools: $preferences.toolbarTools) }
                        .accessibilityIdentifier("toolbar-settings")
                }
                Section {
                    Picker("Clipboard Sharing", selection: $preferences.clipboardMode) {
                        ForEach(ClipboardMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("clipboard-mode")
                } header: {
                    Text("Clipboard Sharing")
                }
                Section {
                    NavigationLink {
                        TailscaleSettingsView()
                    } label: {
                        Label("Tailscale", systemImage: "network")
                    }
                    .accessibilityIdentifier("tailscale-settings")
                }
                Section {
                    NavigationLink {
                        SSHKeysPage(store: environment.sshKeys, hostKeys: environment.hostKeys, owner: environment.owner)
                    } label: {
                        Label("SSH Keys", systemImage: "key")
                    }
                    .accessibilityIdentifier("ssh-keys")
                }
                Section("About") {
                    LabeledContent("Version", value: version)
                    NavigationLink {
                        LicencesView()
                    } label: {
                        Label("Licences", systemImage: "doc.text")
                    }
                    NavigationLink {
                        SupportPage(support: environment.support)
                    } label: {
                        Label("Support Us", systemImage: "heart")
                    }
                    .accessibilityIdentifier("support-us")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    ConfirmButton { dismiss() }
                }
            }
            .onAppear { preferences = SessionPreferences(defaults: environment.defaults) }
            .onChange(of: preferences) { _, new in
                // Only these settings are this screen's; the rest is written by sessions.
                var stored = SessionPreferences(defaults: environment.defaults)
                // The new default replaces whichever input was shown last.
                if stored.defaultInputPanel != new.defaultInputPanel { stored.lastInputPanel = nil }
                stored.defaultInputPanel = new.defaultInputPanel
                stored.naturalScrolling = new.naturalScrolling
                stored.pointerSpeed = new.pointerSpeed
                stored.secondaryDisplayEdge = new.secondaryDisplayEdge
                stored.clipboardMode = new.clipboardMode
                stored.pressesReturnAfterLoginPassword = new.pressesReturnAfterLoginPassword
                stored.optionTabIsCommandTab = new.optionTabIsCommandTab
                stored.avoidsCamera = new.avoidsCamera
                stored.displayZoom = new.displayZoom
                stored.toolbarTools = new.toolbarTools
                stored.save(to: environment.defaults)
                environment.sessions.displaySettingsChanged()
            }
        }
    }
}

/// The notices of the third-party work Marionette includes, as shipped in the app bundle.
struct LicencesView: View {
    private var notice: String {
        guard let url = Bundle.main.url(forResource: "NOTICE", withExtension: nil), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Marionette is free software under the GNU General Public License, version 3 or later. It comes with no warranty.")
                Text(notice)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }
}
