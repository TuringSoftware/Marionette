# Copyright © 2026 Stagehand contributors
# SPDX-License-Identifier: Apache-2.0

# Runtime identifiers can include a hardware suffix after the iOS version.
.devices | to_entries | map(
    (.key | capture("\\.SimRuntime\\.iOS-(?<version>[0-9]+(?:-[0-9]+)*)(?:-|$)")) as $runtime |
    {version: ($runtime.version | split("-") | map(tonumber)),
     id: (.value[] | select(.name == "iPhone 17") | .udid)}
) | max_by(.version) // error("No iPhone 17 simulator available") |
# The first StoreKit test process on a new iOS 27.0–27.2 simulator can miss its configuration.
[.id, (.version >= [27] and .version < [27, 3])] | @tsv
