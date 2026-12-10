#!/bin/zsh
# Compares cold launch time (after a force quit) of EditIt with other editors.
#   scripts/bench-launch.sh [runs]
# Apps that are already running are skipped, so nothing you have open gets killed.
set -euo pipefail
cd "$(dirname "$0")/.."
runs=${1:-10}
app=build/app.noindex/EditIt.app
[[ -d $app ]] || scripts/build.sh release
sample=$(mktemp -d)/sample.py
cp scripts/fixtures/sample.py "$sample" 2>/dev/null || printf 'def greet(name):\n    return f"Hello, {name}!"\n' > "$sample"
candidates=("$PWD/$app")
for other in "/Applications/Zed.app" "/Applications/Sublime Text.app"; do
  [[ -d $other ]] && candidates+=("$other")
done
swiftc -O scripts/LaunchBench.swift -o build/LaunchBench 2>/dev/null
echo "Cold launch to first window, $(date '+%Y-%m-%d'), $(sysctl -n machdep.cpu.brand_string)"
build/LaunchBench "$runs" "$sample" "${candidates[@]}"
