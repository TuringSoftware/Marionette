#!/bin/zsh
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12-12 for Stagehand.
#
# Runs its argument as a shell command on the Mac named by STAGEHAND_TEST_HOST, over SSH, signed in
# as STAGEHAND_TEST_USER with STAGEHAND_TEST_PASSWORD. Scripts/with-test-host.sh sets all three
# and points STAGEHAND_MAC_SHELL here.
#
# The password goes to ssh through its askpass hook (this same script, called by ssh with
# STAGEHAND_ASKPASS set), never on a command line. A Mac not seen before is trusted on first
# contact and remembered in ~/.ssh/known_hosts; a changed key is refused.
set -euo pipefail

if [[ -n "${STAGEHAND_ASKPASS:-}" ]]; then
    print -r -- "${STAGEHAND_TEST_PASSWORD:?}"
    exit 0
fi

: "${STAGEHAND_TEST_HOST:?}" "${STAGEHAND_TEST_USER:?}" "${STAGEHAND_TEST_PASSWORD:?}"
STAGEHAND_ASKPASS=1 SSH_ASKPASS="${0:A}" SSH_ASKPASS_REQUIRE=force exec ssh \
    -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive \
    -o NumberOfPasswordPrompts=1 -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 \
    "$STAGEHAND_TEST_USER@$STAGEHAND_TEST_HOST" "$1"
