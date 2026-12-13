# Stagehand — Remote Desktop

<p align="center">
  <img src="Docs/images/icon.png" width="128" alt="Stagehand app icon">
</p>

Control your Mac from an iPhone, iPhone Duo or iPad. Fold the Duo like a laptop to put a
keyboard and trackpad under the Mac display. Open it flat for a full-screen desktop.

Stagehand works with the Screen Sharing server built into macOS, including High Performance
mode, and with VNC servers.

<p align="center">
  <img src="Docs/images/laptop-controls.jpg" width="32%"
       alt="A folded iPhone Duo with the Mac above the hinge and the controls, keyboard and trackpad below it">
  <img src="Docs/images/desktop-only.jpg" width="65%"
       alt="The same session unfolded with the Mac desktop filling the available width and no controls on top">
</p>
<p align="center">
  <em>iPhone Duo simulator running the built-in demo session.</em>
</p>

## Using the session controls

- **Move the toolbar.** Drag it to any edge of the display. It turns to follow the edge and remembers
  its position. Tap the six-dot grip to collapse the toolbar. Tap the grip again to reopen it.
  When there’s room, zoom controls, Files, Mute Sound, View and Quality move out of More and onto
  the toolbar. During a transfer, tap the progress ring to open Files. Disconnect is in More and in
  the computer name menu.
- **Fold like a laptop.** Type on the Mac keyboard and use the trackpad below the space bar.
  The switch on the right expands the trackpad or brings back the keys. Tap the computer name
  on the left to check the connection or disconnect.
- **Unfold for the desktop.** Choose **More → Desktop Only** to fit the whole Mac, hide the keyboard
  and collapse the controls. Tap the grip to reopen the toolbar.
  Folding and unfolding restores the last layout for each position.
- **Type on the remote computer.** Outside laptop mode the keyboard button opens the system
  keyboard. Hold the button to choose the trackpad instead.

## Features

- **Apple Screen Sharing.** Signs in with the Mac's account (SRP), encrypts the whole session, and
  supports both of the Mac's modes:
  - *High Performance*: low-latency HEVC 4:4:4 video (H.264 where the device cannot decode it), the
    Mac's sound, Retina virtual displays sized to this device or like the Mac's own, and up to two
    displays.
  - *Standard*: Full or Adaptive quality, any of the Mac's physical displays, and curtain mode.
  - Asking the signed-in user for permission, or opening a session of one's own.
- **Any VNC server**, through LibVNCClient, at Full quality or Adaptive, which lowers JPEG quality and
  then colours as the network slows.
- **SSH.** Tunnels a session over SSH, and browses, uploads and downloads the computer's files over SFTP,
  with Ed25519, ECDSA, RSA and Secure Enclave keys, and known hosts. Passwords and keys can require
  Face ID or Touch ID and be kept out of backups; keys can also go to iCloud Keychain.
- **Files and clipboard.** Sends files to a Mac and drags them in and out with Apple's native file
  transfer; shares the clipboard on request or automatically.
- **Input.** Touch or Mac-style trackpad, with magnify, rotate, smart zoom, swipe and momentum scrolling
  passed through as real trackpad gestures; a hardware keyboard, mouse, trackpad or Apple Pencil; a
  keyboard bar with modifiers and function keys, and a Mac keyboard with an expandable trackpad.
- **Displays.** Fits the remote display to the device, shows a second display in its own window on
  iPad, and drives an external monitor (mirrored, external only, or both displays).
- **Discovery.** Finds Macs and SSH servers nearby with Bonjour; passwords and keys stay in the keychain.
- **Resilience.** Falls back from High Performance to Standard on a poor network and reconnects after
  interruptions.

## Installing alongside Marionette

Stagehand has its own app identifier (`app.stagehand.remotedesktop`), storage and Keychain
service. Add your computers in Stagehand to get started. Your existing Marionette library,
passwords and SSH keys stay in that app.

## Building

Needs a Mac with Xcode 27.1 or later (with the iOS platform) and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). The app runs on iOS and iPadOS 26 or later.

```
git clone <repository> Stagehand && cd Stagehand
Scripts/bootstrap.sh          # fetches the pinned dependencies, builds OpenSSL (about ten minutes), makes the Xcode project
open Stagehand.xcodeproj      # choose your team under Signing & Capabilities, then run the Stagehand scheme
```

The Xcode project is generated from `project.yml` and is not checked in; run `xcodegen generate` after
changing that file or adding, moving or removing a source file. To sign from the command line, pass `STAGEHAND_PROVISIONING_PROFILE=<uuid>` to
`xcodebuild` in place of `PROVISIONING_PROFILE`.

On the Mac you connect to, turn on **Screen Sharing** (System Settings › General › Sharing). Turn on
**Remote Login** as well to use SSH tunnels and file browsing.

## Documentation

- [Architecture](Docs/architecture.md): the layers, the packages and the decisions behind them.
- [Testing](Docs/testing.md): unit, UI, screenshot and live tests, `stagehandctl`, continuous
  integration and releases.
- [TestFlight](Docs/testflight.md) covers automatic iOS betas, protected signing and build recovery.
- [Test machines](Docs/test-machines.md): setting up the Macs and VNC servers the live tests use.
- [App Store assets](Docs/app-store-assets.md): making the screenshots, promo images, product page
  header and search result image.
- [Apple Screen Sharing protocol](Docs/protocol/apple-screen-sharing.md): what the app relies on, and
  how each part was verified.
- [Coding guide](Docs/coding-guide.md)
- [Contributing](CONTRIBUTING.md): what a pull request needs, and how AI assistance is attributed.

## Licence

Stagehand is an independent fork of [Turing Software’s Marionette](https://github.com/TuringSoftware/Marionette).
It preserves the original history and licences. Changes since 12 December 2026 include the
laptop controls, Desktop Only mode and the Stagehand name and artwork.

Marionette copyright © 2026 Turing Software, LLC. Stagehand changes © 2026 Stagehand contributors.

Stagehand as a whole is licensed under the [GNU General Public License, version 3 or later](LICENSE),
because it links LibVNCClient (GPL-2.0-or-later). Source that contains no GPL code, which includes
every package under `Packages/` except `SwiftVNCClient`, is licensed under the
[Apache License 2.0](LICENSE-APACHE). Each source file states its licence in an SPDX header.
Third-party work is listed in [NOTICE](NOTICE).
