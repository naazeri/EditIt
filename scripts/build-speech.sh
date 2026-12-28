#!/bin/zsh
# The speech engines (Rust): editit-speak reads aloud, editit-listen takes dictation. Separate programs
# inside the app that EditIt starts only while they're used. The voice and the dictation model aren't
# part of the app; people download them from there.
#
#   scripts/build-speech.sh               build them, if their sources changed
#   scripts/build-speech.sh --install APP copy them into APP (Xcode post-build step)
#
# Uses the Rust in build/rust.noindex if there is one, else the cargo on the PATH. To put Rust just
# there, touching nothing else on the Mac:
#   export RUSTUP_HOME=$PWD/build/rust.noindex/rustup CARGO_HOME=$PWD/build/rust.noindex/cargo
#   curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --no-modify-path
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/build/speech.noindex"
engines=(editit-speak editit-listen)

if [[ "${1:-}" == "--install" ]]; then
  app="$2"
  # Not built yet (plain Xcode build before scripts/build.sh): the app works, just without speech.
  for engine in $engines; do
    [[ -x "$out/$engine" ]] || { echo "note: speech engines not built; run scripts/build-speech.sh"; exit 0; }
  done
  mkdir -p "$app/Contents/Helpers" "$app/Contents/Resources"
  for engine in $engines; do rsync -a "$out/$engine" "$app/Contents/Helpers/"; done
  cp "$root/Speech/LICENSES.md" "$app/Contents/Resources/Speech Licenses.md"
  cp "$root/Speech/editit-listen/LICENSE" "$app/Contents/Resources/GPL-3.0.txt"
  exit 0
fi

local_rust="$root/build/rust.noindex"
if [[ -x "$local_rust/cargo/bin/cargo" ]]; then
  export RUSTUP_HOME="$local_rust/rustup" CARGO_HOME="$local_rust/cargo" PATH="$local_rust/cargo/bin:$PATH"
fi
export MACOSX_DEPLOYMENT_TARGET=26.0 CARGO_TARGET_DIR="$local_rust/target"
# Keep this machine's folder names out of the programs.
export RUSTFLAGS="--remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo --remap-path-prefix=$root=/editit"
mkdir -p "$out"
for engine in $engines; do
  source="$root/Speech/$engine"
  stamp=$(cat "$source/Cargo.toml" "$source/Cargo.lock" "$source/src/main.rs" "$0" | shasum -a 256 | cut -d' ' -f1)
  [[ -x "$out/$engine" && "$(cat "$out/$engine.stamp" 2>/dev/null)" == "$stamp" ]] && continue
  command -v cargo >/dev/null || { echo "error: Rust is needed for the speech engines (see scripts/build-speech.sh)"; exit 1; }
  echo "Building $engine (a few minutes the first time)"
  cargo build --quiet --release --locked --manifest-path "$source/Cargo.toml"
  cp "$CARGO_TARGET_DIR/release/$engine" "$out/$engine"
  codesign --force --sign - "$out/$engine"
  echo "$stamp" > "$out/$engine.stamp"
done
