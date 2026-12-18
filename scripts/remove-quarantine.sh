#!/bin/bash
# SwipeSortTool is not signed with an Apple Developer ID, so macOS quarantines it when it is
# downloaded and refuses to open it ("can’t be opened" / "is damaged"). This removes the
# quarantine flag so it opens normally.
#
# Usage:  bash remove-quarantine.sh [path to SwipeSortTool.app]
# Default path: /Applications/SwipeSortTool.app
set -euo pipefail

APP="${1:-/Applications/SwipeSortTool.app}"

if [[ ! -d "$APP" ]]; then
    echo "Can’t find $APP. Drag SwipeSortTool into Applications first, or pass its path." >&2
    exit 1
fi

xattr -dr com.apple.quarantine "$APP"
echo "Removed the quarantine flag from $APP. You can open it now."
