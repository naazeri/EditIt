#!/bin/zsh
# Tags the current version and pushes it; GitHub Actions then builds and publishes the release.
#   scripts/release.sh
# Before running: bump MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml, write
# docs/release-notes/v<version>.md, and commit everything.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
tag="v$version"
[[ -f "docs/release-notes/$tag.md" ]] || { echo "Missing docs/release-notes/$tag.md"; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first."; exit 1; }
key=$(sed -n 's/.*SPARKLE_PUBLIC_KEY: "\(.*\)"/\1/p' project.yml)
[[ -n "$key" ]] || { echo "SPARKLE_PUBLIC_KEY is empty in project.yml (see docs/RELEASING.md)."; exit 1; }
git rev-parse "$tag" >/dev/null 2>&1 && { echo "Tag $tag already exists."; exit 1; }
git tag -a "$tag" -m "EditIt $version"
scripts/gh-naazeri.sh git push origin main "$tag"
echo "Pushed $tag. Watch the build: https://github.com/naazeri/EditIt/actions"
