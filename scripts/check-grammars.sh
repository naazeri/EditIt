#!/bin/zsh
# Loads every bundled grammar in the built app and compiles its highlight query.
#   scripts/check-grammars.sh [path/to/EditIt.app]
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-build/DerivedData.noindex/Build/Products/Debug/EditIt.app}
EDITIT_CHECK_GRAMMARS=1 "$app/Contents/MacOS/EditIt"
