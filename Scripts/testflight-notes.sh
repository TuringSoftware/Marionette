#!/bin/bash
# Copyright © 2026 Stagehand contributors
# SPDX-License-Identifier: Apache-2.0
#
#   Scripts/testflight-notes.sh <marketing version> <build number>
#
# Safe to repeat after a slow upload. Never pick a build by recency.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*" >&2; exit 1; }
[[ $# == 2 && "$1" =~ ^[0-9]+(\.[0-9]+){0,2}$ && "$2" =~ ^[1-9][0-9]*$ ]] || {
    echo "usage: Scripts/testflight-notes.sh <version> <build number>" >&2
    exit 2
}
notes="$(cat App/TestFlight.txt)"
[[ "$notes" =~ [^[:space:]] && ${#notes} -le 4000 ]] || fail "Check the length of App/TestFlight.txt."

result="$(asc builds wait --app app.stagehand.remotedesktop --platform IOS --version "$1" \
    --build-number "$2" --timeout 30m --fail-on-invalid --output json)"
id="$(jq -er --arg number "$2" '.data | select(.attributes.processingState == "VALID"
    and .attributes.version == $number) | .id | strings | select(length > 0)' <<<"$result")" \
    || fail "Apple did not return the requested, processed build."

# asc creates or updates the locale. Read it back from the build before reporting success.
asc builds test-notes create --build-id "$id" --locale en-US --whats-new "$notes" --output json >/dev/null
asc builds test-notes list --build-id "$id" --paginate --output json \
    | jq -e --arg notes "$notes" 'any(.data[].attributes; .locale == "en-US" and .whatsNew == $notes)' >/dev/null \
    || fail "Apple's en-US What to Test notes differ from App/TestFlight.txt."

echo "Verified Stagehand $1 ($2) processing and en-US What to Test notes."

# Apple's processing state can be VALID while internal distribution is still on hold.
state="$(asc builds build-beta-detail view --build-id "$id" --output json \
    | jq -er '.data.attributes.internalBuildState')"
case "$state" in
    READY_FOR_BETA_TESTING|IN_BETA_TESTING) ;;
    MISSING_EXPORT_COMPLIANCE|IN_EXPORT_COMPLIANCE_REVIEW)
        fail "Apple reports $state. Check export compliance in App Store Connect, then retry only this job." ;;
    *) fail "TestFlight reports $state for internal testing. Check this build before retrying." ;;
esac
asc testflight groups list --build-id "$id" --internal --output json \
    | jq -e --arg id "$id" '.complete and .buildId == $id and any(.groups[];
        .type == "internal" and .name == "Stagehand Internal" and .hasAccessToAllBuilds)' >/dev/null \
    || fail "Could not verify automatic access for Stagehand Internal."
echo "Verified Stagehand Internal access for $1 ($2). Apple reports $state."
