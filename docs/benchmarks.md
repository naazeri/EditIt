# Benchmarks

Apple M1, macOS 27.2, release build (`scripts/build.sh release`), 2026-12-10.

## Cold launch (after a force quit)

`scripts/bench-launch.sh 10` — time from launch request to the first window on screen.
The machine was busy during this run (load average 6.6, `mediaanalysisd` at 140% CPU), so a bare
AppKit app that only opens a window with a text view was measured alongside as the floor:

| App | runs | min (ms) | median (ms) | p90 (ms) |
|---|---|---|---|---|
| EditIt | 10 | 1412 | 1897 | 2752 |
| Bare AppKit window (floor) | 10 | 1387 | 1741 | 4354 |
| Zed (separate run) | 10 | 982 | 2042 | 3472 |

EditIt adds roughly 25–150 ms over an empty AppKit app. On a quiet machine an earlier run measured
EditIt at 498 ms minimum. Re-run on an idle Mac for absolute numbers.

`EDITIT_TRACE=1` prints the time of each launch step (relative to process start) to stderr.

## Memory and CPU

`scripts/measure-idle.sh` on the running release build:

| State | Footprint | Resident | Threads | CPU (10 s) | Leaks |
|---|---|---|---|---|---|
| One window, 2 files open | 45–49 MB | 43–47 MB | 9–10 | 0.06% | 0 |
| All windows closed (in the Dock) | 30 MB | 15 MB | 5 | 0.00% | 0 |
| Closed again after more open/close cycles | 34 MB | 30 MB | 6 | 0.11% | 0 |

## Size

| Part | Size |
|---|---|
| EditIt.app (unpacked) | 17.3 MB |
| — Tree-sitter grammars (18 dylibs) | 11.6 MB |
| — Sparkle.framework | 2.6 MB |
| — EditIt executable | 2.3 MB |
| App without grammars | ~5.7 MB |
| `.dmg` / `.zip` download | 3.6 MB / 3.6 MB |

### Grammars (loaded only when a file of that language opens)

| Language | Grammar (KB) |
|---|---:|
| markdown | 405 |
| javascript | 439 |
| typescript | 1423 |
| tsx | 1471 |
| json | 33 |
| python | 470 |
| bash | 1372 |
| rust | 1117 |
| go | 244 |
| c | 647 |
| cpp | 3405 |
| html | 50 |
| css | 147 |
| yaml | 211 |
| toml | 49 |
| xml | 68 |
| dockerfile | 66 |
| ini | 33 |
| **Total** | **11649** |
