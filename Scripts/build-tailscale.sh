#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
#
# Builds the embedded Tailscale node (libtailscale, a pinned submodule) into
# ThirdParty/TailscaleKit.xcframework, which project.yml links. The UDP relay
# patch adds the export High Performance media needs; it is applied to a
# scratch copy so the submodule stays clean. Skipped when the stamp matches,
# as OpenSSL's build is, so CI can cache the result.
#
# Needs Go (brew install go). Run by Scripts/bootstrap.sh and by CI.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*" >&2; exit 1; }
command -v go >/dev/null || fail "Go is needed to build libtailscale: brew install go"
[[ -f ThirdParty/libtailscale/swift/Makefile ]] || fail "libtailscale sources are missing. Run: Scripts/bootstrap.sh"

OUTPUT="ThirdParty/TailscaleKit.xcframework"
STAMP_FILE="ThirdParty/TailscaleKit.stamp"
STAMP="libtailscale=$(git -C ThirdParty/libtailscale rev-parse HEAD) patch=$(git hash-object ThirdParty/libtailscale-udp-relay.patch) go=$(go version) xcode=$(xcodebuild -version | tr '\n' ' ')"
if [[ "${1:-}" != "--force" && -d "$OUTPUT" && -f "$STAMP_FILE" && "$(cat "$STAMP_FILE")" == "$STAMP" ]]; then
    echo "TailscaleKit.xcframework is up to date."
    exit 0
fi

build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
cp -R ThirdParty/libtailscale/. "$build/"
rm -rf "$build/.git"
repo_root="$(pwd)"
(cd "$build" && git init -q && git apply "$repo_root/ThirdParty/libtailscale-udp-relay.patch")
make -C "$build/swift" ios-fat
rm -rf "$OUTPUT"
cp -R "$build/swift/build/Build/Products/Release-iphonefat/TailscaleKit.xcframework" ThirdParty/
printf '%s\n' "$STAMP" > "$STAMP_FILE"
