#!/bin/zsh
# Builds EditIt.
#   scripts/build.sh            Debug build
#   scripts/build.sh release    Release build, signed, packed as a .zip and a .dmg
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "Missing xcodegen: brew install xcodegen"; exit 1; }

config=Debug
[[ "${1:-}" == "release" ]] && config=Release

xcodegen generate --quiet
# Built apps live in folders ending in ".noindex", which Spotlight skips; otherwise every built
# copy shows up as another EditIt in Launchpad and the app list.
mkdir -p build
actions=(build)
[[ $config == Release ]] && actions=(clean build)
extra=()
[[ -n "${SPARKLE_PUBLIC_KEY:-}" ]] && extra+=("SPARKLE_PUBLIC_KEY=$SPARKLE_PUBLIC_KEY")
[[ -f .sparkle-public-key ]] && extra+=("SPARKLE_PUBLIC_KEY=$(cat .sparkle-public-key)")
scripts/build-grammars.sh | grep -v "^Grammars ready" || true
scripts/build-speech.sh
log=build/xcodebuild.log
if ! xcodebuild -project EditIt.xcodeproj -scheme EditIt -configuration $config \
  -derivedDataPath build/DerivedData.noindex "${actions[@]}" "${extra[@]}" > $log 2>&1; then
  grep -E "error:" $log | sort -u | head -30
  echo "Build failed (full log: $log)"
  exit 1
fi
grep -E "warning: .*\.swift" $log | sort -u | head -20 || true

app="build/DerivedData.noindex/Build/Products/$config/EditIt.app"
[[ -d "$app" ]] || { echo "Build failed"; exit 1; }
# Keep build outputs out of Launch Services, so opening a file always uses the installed app
# instead of a copy that the next build replaces.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
unregister() { "$lsregister" -u "$1" 2>/dev/null || true; }
unregister "$app"

if [[ $config == Release ]]; then
  rm -rf "build/app.noindex"
  mkdir -p "build/app.noindex"
  cp -R "$app" "build/app.noindex/EditIt.app"
  app="build/app.noindex/EditIt.app"
  # A fixed signing identity keeps the app's identity the same across updates, so macOS keeps
  # the folder permissions people granted (with ad-hoc signing every build is a new app to it).
  identity="${SIGN_IDENTITY:-EditIt Code Signing}"
  if ! security find-identity -p codesigning | grep -q "\"$identity\""; then
    echo "warning: signing identity \"$identity\" not found, signing ad-hoc (folder permissions reset with every update)"
    identity=-
  fi
  # Grammar libraries and the speech engines first, then the frameworks, then the app itself.
  for lib in "$app/Contents/Frameworks/Grammars/"*.dylib(N); do codesign --force --sign "$identity" "$lib"; done
  for engine in "$app/Contents/Helpers/"*; do codesign --force --sign "$identity" "$engine"; done
  codesign --force --deep --sign "$identity" "$app"
  unregister "$app"

  version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
  zip="build/EditIt-$version-macOS-arm64.zip"
  rm -f "$zip"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"

  # Disk image: the app plus an Applications shortcut to drag it onto.
  dmg="build/EditIt-$version-macOS-arm64.dmg"
  stage=$(mktemp -d)
  ditto "$app" "$stage/EditIt.app"
  ln -s /Applications "$stage/Applications"
  rm -f "$dmg"
  hdiutil create -quiet -volname "EditIt" -srcfolder "$stage" -fs APFS -format ULFO "$dmg"
  rm -rf "${stage:?}"
  codesign --force --sign - "$dmg"
  echo "Built $app ($(du -sh "$app" | cut -f1)), $zip ($(du -h "$zip" | cut -f1)) and $dmg ($(du -h "$dmg" | cut -f1))."
else
  echo "Built $app"
fi
