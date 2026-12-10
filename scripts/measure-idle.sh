#!/bin/zsh
# Memory and CPU of the running EditIt: phys footprint, RSS, threads, CPU over 10 s, and leaks.
#   scripts/measure-idle.sh            (measure EditIt as it is now)
# Typical use: open a few files, measure; close every window (⌘W), wait a few seconds, measure again.
set -uo pipefail
pid=$(pgrep -x EditIt | head -1)
[[ -n $pid ]] || { echo "EditIt is not running."; exit 1; }
footprint=$(footprint -p $pid 2>/dev/null | sed -n 's/.*phys_footprint: *\([0-9.]* [KMG]B\).*/\1/p' | head -1)
[[ -n $footprint ]] || footprint=$(footprint $pid 2>/dev/null | awk '/Footprint/ {print $(NF-1), $NF; exit}')
rss=$(ps -o rss= -p $pid | awk '{printf "%.1f MB", $1/1024}')
threads=$(ps -M -p $pid | tail -n +2 | wc -l | tr -d ' ')
windows=$(osascript -e 'tell application "System Events" to count windows of (first process whose unix id is '"$pid"')' 2>/dev/null || echo "?")
cpu=$(top -l 11 -s 1 -pid $pid -stats cpu 2>/dev/null | grep -E '^[0-9.]+ *$' | tail -10 | awk '{s+=$1} END {printf "%.2f%%", s/NR}')
echo "EditIt pid $pid, windows: $windows"
echo "  phys footprint: ${footprint:-?}"
echo "  resident:       $rss"
echo "  threads:        $threads"
echo "  CPU (10 s avg): $cpu"
leaks $pid 2>/dev/null | grep -E "^Process .*leaks for|total leaked" | head -2 | sed 's/^/  leaks: /'
