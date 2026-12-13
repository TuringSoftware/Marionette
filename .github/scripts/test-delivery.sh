#!/bin/bash
# Copyright © 2026 Stagehand contributors
# SPDX-License-Identifier: Apache-2.0
#
# Exercise the actual delivery scripts with no network or Apple credentials.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export PATH="$work:$PATH"
export FAKE_STORE="$work/store"

# Some Xcode images include device-specific runtimes alongside general releases.
selection="$(jq -erf .github/scripts/iphone.jq <<'RUNTIMES'
{"devices":{
  "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19,1":[{"name":"iPhone 18 Pro","udid":"different-model"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-26-9":[{"name":"iPhone 17","udid":"older"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-27-1":[{"name":"iPhone 17","udid":"selected"}],
  "com.apple.CoreSimulator.SimRuntime.watchOS-27-2":[{"name":"Apple Watch","udid":"not-ios"}]
}}
RUNTIMES
)"
[[ "$selection" == $'selected\ttrue' ]]

# A patched 27.2 simulator still needs the first launch. The fix ships with 27.3.
for version in 26-5 27-0 27-2-1 27-3 28-0; do
    case "$version" in
        27-0|27-2-1) warm=true ;;
        *) warm=false ;;
    esac
    selection="$(jq -erf .github/scripts/iphone.jq <<RUNTIME
{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-$version":[{"name":"iPhone 17","udid":"phone"}]}}
RUNTIME
)"
    [[ "$selection" == $'phone\t'"$warm" ]]
done

cat > "$work/asc" <<'FAKE'
#!/bin/bash
set -euo pipefail
case "$1 $2 $3" in
    "builds wait --app")
        [[ "$*" == "builds wait --app app.stagehand.remotedesktop --platform IOS --version 1.1.0 --build-number 42 --timeout 30m --fail-on-invalid --output json" ]]
        [[ "$CASE" != timeout ]] || exit 1
        number=42
        state=VALID
        [[ "$CASE" != other ]] || number=43
        [[ "$CASE" != invalid ]] || state=INVALID
        jq -n --arg number "$number" --arg state "$state" \
            '{data:{id:"build-id",attributes:{version:$number,processingState:$state}}}'
        ;;
    "builds test-notes create")
        [[ "$4 $5 $6 $7 $8" == "--build-id build-id --locale en-US --whats-new" ]]
        [[ "$9" == "$(cat App/TestFlight.txt)" ]]
        printf '%s' "$9" > "$FAKE_STORE"
        ;;
    "builds test-notes list")
        [[ "$*" == "builds test-notes list --build-id build-id --paginate --output json" ]]
        [[ "$CASE" != mismatch ]] || echo "old instructions" > "$FAKE_STORE"
        jq -n --rawfile notes "$FAKE_STORE" '{data:[{attributes:{locale:"en-US",whatsNew:$notes}}]}'
        ;;
    "builds build-beta-detail view")
        [[ "$*" == "builds build-beta-detail view --build-id build-id --output json" ]]
        state=IN_BETA_TESTING
        [[ "$CASE" != compliance ]] || state=MISSING_EXPORT_COMPLIANCE
        jq -n --arg state "$state" '{data:{attributes:{internalBuildState:$state}}}'
        ;;
    "testflight groups list")
        [[ "$*" == "testflight groups list --build-id build-id --internal --output json" ]]
        jq -n --arg test "$CASE" '{complete:true,buildId:"build-id",groups:[
            {type:"internal",name:"Stagehand Internal",hasAccessToAllBuilds:($test != "manual")}
        ]}'
        ;;
    *) exit 1 ;;
esac
FAKE
chmod +x "$work/asc"

reject() {
    if "$@" >"$work/log" 2>&1; then
        echo "Unexpected success in $1" >&2
        exit 1
    fi
}

for CASE in timeout other invalid; do
    export CASE
    reject Scripts/testflight-notes.sh 1.1.0 42
    [[ ! -e "$FAKE_STORE" ]]
done
export CASE=ok
Scripts/testflight-notes.sh 1.1.0 42
Scripts/testflight-notes.sh 1.1.0 42
export CASE=mismatch
reject Scripts/testflight-notes.sh 1.1.0 42
grep -q 'notes differ' "$work/log"
export CASE=compliance
reject Scripts/testflight-notes.sh 1.1.0 42
grep -q 'MISSING_EXPORT_COMPLIANCE' "$work/log"
export CASE=manual
reject Scripts/testflight-notes.sh 1.1.0 42
grep -q 'automatic access' "$work/log"

# No upload from a branch, a developer's Mac, or an unconfigured environment.
mkdir "$work/Stagehand.xcarchive"
touch "$work/Stagehand.xcarchive/Info.plist"
export GITHUB_REF=refs/heads/example RUNNER_ENVIRONMENT=github-hosted
unset APPLE_API_KEY_ID
reject .github/scripts/upload-ios.sh "$work/Stagehand.xcarchive"
grep -q 'hosted runner on main' "$work/log"
export GITHUB_REF=refs/heads/main RUNNER_ENVIRONMENT=self-hosted
reject .github/scripts/upload-ios.sh "$work/Stagehand.xcarchive"
grep -q 'hosted runner on main' "$work/log"
export RUNNER_ENVIRONMENT=github-hosted
reject .github/scripts/upload-ios.sh "$work/Stagehand.xcarchive"
grep -q 'Missing apple-release secret APPLE_API_KEY_ID' "$work/log"
echo "TestFlight delivery checks passed."
