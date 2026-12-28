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

## Read Aloud (2026-12-28)

The engine is a process of its own: it starts with the first sentence and ends 60 seconds after the last.
Launch time (median 301 ms against 290 ms for 1.2.1, 12 runs each, within the noise) and EditIt's memory after
launch (26 MB) are unchanged.

| | |
|---|---|
| Voice download (kept outside the app) | 490 MB |
| Engine load | 0.6–1.1 s |
| Speed | about 8 times faster than speech |
| Engine memory while reading | about 520 MB |
| EditIt memory while reading | about 35 MB; 105 MB with a 1.6 MB text open and selected |

Speed, pause and seeking are the player's work, not the engine's. The speed is changed by `VoiceTempo`, made for
voices: about 1 ms of work per second of speech, and at 2× the tone stays within about 1 dB of the original. The last 10 minutes of sound are kept to go
back to, at most 29 MB. While paused for a minute, the engine is let go too.

The mark on the text waits on a timer for the next word and leaves the gliding to Core Animation: with it and the
player, EditIt itself uses 2–3% of one core (debug build). The voice gives no word times; they are worked out from the
sound's pauses and the words' lengths, about 0.2 ms per sentence, and were within about a word in a check with speech recognition.

## Dictation (2026-12-28)

A process of its own as well, there only while the microphone is on. Measured with 39 s of real Persian speech.

| | |
|---|---|
| Model download (kept outside the app) | 32 MB |
| Engine load | 0.2–1 s; what's said meanwhile isn't lost |
| Engine memory while listening | about 40–50 MB, 77 MB for a moment while loading |
| Processor while listening | about 65% of one core |

## Size

| Part | Size |
|---|---|
| EditIt.app (unpacked) | 24 MB |
| — Tree-sitter grammars (18 dylibs) | 11.6 MB |
| — Read Aloud engine (`editit-speak`) | 4.7 MB |
| — Dictation engine (`editit-listen`) | 0.9 MB |
| — EditIt executable | 2.8 MB |
| — Sparkle.framework | 2.6 MB |
| `.dmg` / `.zip` download | 8 MB / 7 MB |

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
