#!/bin/bash
# Copyright © 2026 Stagehand contributors
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

# A move out of Packages must count as a deletion, even if its destination is documentation.
docs=(':(exclude)Docs/**' ':(exclude).agents/**' ':(exclude,glob)*.md')
if git diff --quiet --no-renames "$1" "$2" -- "${docs[@]}"; then
    echo docs
elif git diff --quiet --no-renames "$1" "$2" -- "${docs[@]}" ':(exclude)App/**'; then
    echo app
else
    echo full
fi
