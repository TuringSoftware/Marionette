#!/bin/bash
# Copyright © 2026 Stagehand contributors
# SPDX-License-Identifier: Apache-2.0
#
# Run only on the disposable GitHub-hosted Mac in the apple-release environment.
set -euo pipefail
umask 077
fail() { echo "::error::$*" >&2; exit 1; }
[[ "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${GITHUB_REF:-}" == refs/heads/main ]] \
    || fail "Signing requires a hosted runner on main."
[[ $# == 1 && -f "$1/Info.plist" ]] || fail "Expected the verified Stagehand archive."
for setting in APPLE_API_KEY_ID APPLE_API_ISSUER_ID APPLE_API_PRIVATE_KEY APPLE_TEAM_ID \
    IOS_DISTRIBUTION_CERTIFICATE_BASE64 IOS_DISTRIBUTION_CERTIFICATE_PASSWORD IOS_APP_STORE_PROFILE_BASE64; do
    [[ -n "${!setting:-}" ]] || fail "Missing apple-release secret $setting."
done

work="$(mktemp -d "$RUNNER_TEMP/stagehand.XXXXXXXX")"
keychain="$work/signing.keychain-db"
installed=""
cleanup() {
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    if [[ -n "$installed" ]]; then rm -f "$installed"; fi
    rm -rf "$work"
}
trap cleanup EXIT

export STAGEHAND_DISTRIBUTION_PROFILE="$work/app.mobileprovision"
export STAGEHAND_ASC_KEY="$work/AuthKey.p8"
export STAGEHAND_ASC_KEY_ID="$APPLE_API_KEY_ID"
export STAGEHAND_ASC_ISSUER="$APPLE_API_ISSUER_ID"
export STAGEHAND_RELEASE_TEAM="$APPLE_TEAM_ID"
printf '%s\n' "$APPLE_API_PRIVATE_KEY" > "$STAGEHAND_ASC_KEY"
printf '%s' "$IOS_APP_STORE_PROFILE_BASE64" | base64 -D > "$STAGEHAND_DISTRIBUTION_PROFILE"
printf '%s' "$IOS_DISTRIBUTION_CERTIFICATE_BASE64" | base64 -D > "$work/distribution.p12"
unset APPLE_API_PRIVATE_KEY IOS_APP_STORE_PROFILE_BASE64 IOS_DISTRIBUTION_CERTIFICATE_BASE64

# Do not replace an existing profile. The signing script installs this copy after validation.
uuid="$(security cms -D -i "$STAGEHAND_DISTRIBUTION_PROFILE" | plutil -extract UUID raw -o - -)"
[[ "$uuid" =~ ^[0-9A-Fa-f-]{36}$ ]] || fail "Invalid profile identifier."
path="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/$uuid.mobileprovision"
[[ ! -e "$path" ]] || fail "A profile with this ID is already installed."
installed="$path"

password="$(openssl rand -hex 32)"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/distribution.p12" -k "$keychain" -P "$IOS_DISTRIBUTION_CERTIFICATE_PASSWORD" \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null
unset IOS_DISTRIBUTION_CERTIFICATE_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain"

Scripts/sign-archive.sh upload "$1"
