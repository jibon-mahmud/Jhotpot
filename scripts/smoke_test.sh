#!/bin/bash
# UI smoke test without Xcode: renders the panel and every Settings tab with sample data
# (never real history) and checks the performance targets with an optimized benchmark build.
#
#   scripts/smoke_test.sh
#
# Writes PNGs to build/smoke/ so the layout can be looked at; fails if a view does not render
# or a performance target is missed.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="build/smoke"
rm -rf "$OUT" && mkdir -p "$OUT"
FAIL=0

echo "==> Rendering panel and Settings (debug build)"
swift build --product ClipFlow >/dev/null
"$(swift build --show-bin-path)/ClipFlow" --snapshot "$OUT" >/dev/null
EXPECTED=(panel-light panel-dark panel-search panel-empty panel-link panel-snippets panel-select panel-select-confirm panel-pinned bubble panel-narrow panel-compact
          settings-snippets settings-general settings-minimized settings-shortcuts settings-history settings-privacy settings-features settings-about)
for name in "${EXPECTED[@]}"; do
    file="$OUT/$name.png"
    # Full panels and tabs are large images; the 52x52 bubble is naturally small.
    minimum=10000; [[ "$name" == "bubble" ]] && minimum=1000
    if [[ -s "$file" && $(stat -f%z "$file") -gt $minimum ]]; then
        echo "  ok   $name.png"
    else
        echo "  FAIL $name.png missing or empty"; FAIL=1
    fi
done

echo "==> Performance (optimized build, synthetic data)"
swift build -c release --scratch-path .build/bench -Xswiftc -DCLIPFLOW_BENCHMARK --product ClipFlow >/dev/null 2>&1
RESULT="$(BENCH_COUNTS=200,1000 .build/bench/release/ClipFlow --benchmark)"
echo "$RESULT"
# Columns: items load index first reopen key store mem
while read -r items _ _ _ reopen key _ mem; do
    [[ "$items" =~ ^[0-9]+$ ]] || continue
    reopen_ms="${reopen%ms}"; key_ms="${key%ms}"
    awk -v r="$reopen_ms" 'BEGIN { exit !(r < 100) }' && echo "  ok   $items items: panel reopen ${reopen_ms} ms < 100 ms" \
        || { echo "  FAIL $items items: panel reopen ${reopen_ms} ms"; FAIL=1; }
    awk -v k="$key_ms" 'BEGIN { exit !(k < 50) }' && echo "  ok   $items items: ${key_ms} ms per keystroke < 50 ms" \
        || { echo "  FAIL $items items: ${key_ms} ms per keystroke"; FAIL=1; }
    if [[ "$items" == "200" ]]; then
        awk -v m="$mem" 'BEGIN { exit !(m < 80) }' && echo "  ok   200 items: ${mem} MB < 80 MB" \
            || { echo "  FAIL 200 items: ${mem} MB"; FAIL=1; }
    fi
done <<< "$RESULT"

echo
if [[ $FAIL -eq 0 ]]; then echo "Smoke test passed. Screenshots: $OUT/"; else echo "Smoke test FAILED."; fi
exit $FAIL
