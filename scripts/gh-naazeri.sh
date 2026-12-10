#!/bin/zsh
# Runs one git/gh command as the naazeri GitHub account, then switches straight back to
# enolightit, even if the command fails or is interrupted.
#   scripts/gh-naazeri.sh git push origin main
#   scripts/gh-naazeri.sh gh release view v0.1.0
set -uo pipefail
[[ $# -gt 0 ]] || { echo "usage: $0 <command> [args...]"; exit 2; }
gh auth switch --hostname github.com --user naazeri >/dev/null || exit 1
trap 'gh auth switch --hostname github.com --user enolightit >/dev/null' EXIT INT TERM
"$@"
