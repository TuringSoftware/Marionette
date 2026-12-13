#!/bin/bash
# Copyright © 2026 Stagehand contributors
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

git init -q
mkdir -p Docs App Packages
touch Packages/source.swift
git add Packages
base="$(git write-tree)"
check_scope() {
    git add -A
    actual="$("$root/.github/scripts/pr-scope.sh" "$base" "$(git write-tree)")"
    echo "Expected $1, selected $actual"
    [[ "$actual" == "$1" ]]
}
touch Docs/guide.md README.md
check_scope docs
touch App/View.swift
check_scope app
mv Packages/source.swift Docs/example.swift
check_scope full
touch Packages/source.swift project.yml
check_scope full

# Record the package paths sent to Swift without needing Xcode on the Linux runner.
mkdir Scripts
cp "$root/Scripts/test.sh" Scripts/
printf '#!/bin/bash\nexit 0\n' > Scripts/build-deps.sh
cat > Scripts/swift <<'FAKE'
#!/bin/bash
echo "$3" >> "$LOG"
[[ "$3" != "$FAIL" ]]
FAKE
chmod +x Scripts/build-deps.sh Scripts/swift
export PATH="$work/Scripts:$PATH" SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1
for manifest in "$root"/Packages/*/Package.swift; do
    package="${manifest%/Package.swift}"
    [[ -d "$package/Tests" ]] || continue
    mkdir -p "Packages/${package##*/}/Tests"
    touch "Packages/${package##*/}/Package.swift"
done
export LOG="$work/groups" FAIL=""
for group in apple app network; do
    Scripts/test.sh --group "$group"
done
printf '%s\n' Packages/*/Tests | sed 's|/Tests$||' | sort > expected
sort groups | diff -u expected -
export FAIL=Packages/StagehandKit
if Scripts/test.sh --group app; then
    echo "A failed suite must fail its group." >&2
    exit 1
fi
