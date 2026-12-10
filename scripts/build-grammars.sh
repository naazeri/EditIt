#!/bin/zsh
# Tree-sitter grammars: each one becomes its own small dylib that EditIt loads with dlopen the
# first time a file of that language opens, so grammars cost nothing at launch.
#
#   scripts/build-grammars.sh               fetch (pinned tags) and build every grammar
#   scripts/build-grammars.sh --install APP copy built grammars into APP (Xcode post-build step)
#   scripts/build-grammars.sh --sizes       print each grammar's size (Markdown table)
#
# Sources:  build/grammars.noindex/src/<owner>__<repo>@<tag>   (downloaded once per tag)
# Output:   build/grammars.noindex/out/lib/libtree-sitter-<id>.dylib
#           build/grammars.noindex/out/queries/<id>/highlights.scm
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cache="$root/build/grammars.noindex"
out="$cache/out"
manifest="$root/Grammars/grammars.txt"

entries() { grep -v '^\s*#' "$manifest" | awk 'NF==5'; }
srcdir() { echo "$cache/src/${1//\//__}@$2"; }

if [[ "${1:-}" == "--install" ]]; then
  app="$2"
  # Nothing built yet (plain Xcode build before scripts/build.sh): the app works, just plain text.
  [[ -d "$out/lib" ]] || { echo "note: grammars not built; run scripts/build-grammars.sh"; exit 0; }
  mkdir -p "$app/Contents/Frameworks/Grammars" "$app/Contents/Resources/Grammars"
  rsync -a --delete "$out/lib/" "$app/Contents/Frameworks/Grammars/"
  rsync -a --delete "$out/queries/" "$app/Contents/Resources/Grammars/"
  exit 0
fi

if [[ "${1:-}" == "--sizes" ]]; then
  # Bytes each grammar adds to the app: its dylib plus its highlight query.
  total=0
  print "| Language | Grammar (KB) |"
  print "|---|---:|"
  entries | while read id repo tag dir symbol; do
    lib="$out/lib/libtree-sitter-$id.dylib"; q="$out/queries/$id/highlights.scm"
    [[ -f $lib ]] || continue
    bytes=$(( $(stat -f%z "$lib") + $(stat -f%z "$q" 2>/dev/null || echo 0) ))
    total=$(( total + bytes ))
    printf "| %s | %d |\n" "$id" $(( (bytes + 512) / 1024 ))
  done
  # The while loop runs in this shell under zsh, so total is visible here.
  printf "| **Total** | **%d** |\n" $(( (total + 512) / 1024 ))
  exit 0
fi

mkdir -p "$cache/src" "$cache/stamps" "$out/lib" "$out/queries"

# 1. Fetch pinned sources (a tarball per tag; never re-downloaded).
entries | awk '{print $2, $3}' | sort -u | while read repo tag; do
  dir=$(srcdir "$repo" "$tag")
  [[ -f "$dir/.complete" ]] && continue
  rm -rf "${dir:?}"; mkdir -p "$dir"
  echo "Fetching $repo@$tag"
  curl -fsSL "https://codeload.github.com/$repo/tar.gz/refs/tags/$tag" | tar -xz -C "$dir" --strip-components 1
  touch "$dir/.complete"
done

# Highlight queries, in the order the grammar's own tree-sitter.json lists them (earlier patterns
# win). Paths are relative to the repo; "lang:path" takes a file from another grammar's repo.
queries_for() {
  case $1 in
    markdown)   echo "tree-sitter-markdown/queries/highlights.scm" ;;
    javascript) echo "queries/highlights.scm queries/highlights-jsx.scm queries/highlights-params.scm" ;;
    typescript) echo "queries/highlights.scm javascript:queries/highlights.scm" ;;
    tsx)        echo "queries/highlights.scm javascript:queries/highlights.scm javascript:queries/highlights-jsx.scm" ;;
    cpp)        echo "c:queries/highlights.scm queries/highlights.scm" ;;
    xml)        echo "queries/xml/highlights.scm" ;;
    *)          echo "queries/highlights.scm" ;;
  esac
}
repo_of() { entries | awk -v id="$1" '$1==id {print $2, $3}'; }

# 2. Build each grammar into a dylib (rebuilt only when its source tag changes).
sdk=$(xcrun --sdk macosx --show-sdk-path)
entries | while read id repo tag dir symbol; do
  src="$(srcdir "$repo" "$tag")/$dir/src"
  lib="$out/lib/libtree-sitter-$id.dylib"
  stamp="$cache/stamps/$id"
  if [[ ! -f $lib || "$(cat "$stamp" 2>/dev/null)" != "$repo@$tag" ]]; then
    echo "Building $id"
    files=("$src/parser.c")
    [[ -f "$src/scanner.c" ]] && files+=("$src/scanner.c")
    xcrun clang -O2 -g0 -shared -fPIC -arch arm64 -mmacosx-version-min=26.0 -isysroot "$sdk" \
      -std=c11 -I "$src" -fvisibility=hidden \
      -Wl,-exported_symbol,_tree_sitter_$symbol -Wl,-dead_strip -Wl,-x \
      -install_name "@rpath/Grammars/libtree-sitter-$id.dylib" \
      "${files[@]}" -o "$lib"
    strip -x "$lib" 2>/dev/null || true
    echo "$repo@$tag" > "$stamp"
  fi
  # Queries: concatenated into one file per language.
  mkdir -p "$out/queries/$id"
  query="$out/queries/$id/highlights.scm"
  : > "$query"
  for part in $(queries_for "$id"); do
    if [[ $part == *:* ]]; then
      other=(${(s: :)$(repo_of "${part%%:*}")})
      file="$(srcdir "${other[1]}" "${other[2]}")/${part#*:}"
    else
      file="$(srcdir "$repo" "$tag")/$part"
    fi
    [[ -f $file ]] || { echo "error: missing query $file for $id"; exit 1; }
    cat "$file" >> "$query"
    print "" >> "$query"
  done
  # Local tweaks on top (e.g. captures the upstream query lacks).
  [[ -f "$root/Grammars/queries/$id/highlights.scm" ]] && cat "$root/Grammars/queries/$id/highlights.scm" >> "$query"
done
echo "Grammars ready in $out"
